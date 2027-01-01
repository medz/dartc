import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dartc_driver/dartc_driver.dart' show AssetDemands, CommandImage;

import 'build.dart';
import 'files.dart';
import 'other_snapshot.dart' if (dartc.library.snapshot) 'dartc:snapshot';

/// What a build gave, the files that decide about it, and whether the isolate
/// that made it leaves all that it keeps to another.
typedef _Answer = ({
  CommandImage? image,
  AssetDemands demands,
  Set<String> files,
  (Object, StackTrace)? problem,
  bool moves,
});

/// Has an isolate build a program again and again.
///
/// A build of the whole program needs far more memory than what it keeps, which
/// then lies all over the heap. So another isolate gets that and the one that
/// built it ends, which gives back all of its memory.
final class BuildIsolate(Rebuilds Function(String place) make) {
  /// Where the isolates have their files.
  final _place = Directory.systemTemp.createTempSync('dartc-state-');
  final _port = ReceivePort();
  late final _answers = StreamIterator<Object?>(_port);
  SendPort? _requests;

  /// The files that decide what the last program is or which errors it has.
  var files = const <String>{};

  this {
    final builds = make(_place.path);
    unawaited(
      Isolate.spawn(_serve, (() => builds, _place.path, _port.sendPort)),
    );
  }

  /// Compiles the program as it is now. What it needs of [demands] is in those
  /// that come back.
  Future<(CommandImage, AssetDemands)> build(AssetDemands demands) async {
    final requests = _requests ??= await _next() as SendPort;
    requests.send(demands);
    final answer = await _next() as _Answer;
    if (answer.moves) _requests = null;
    files = answer.files;
    if (answer.problem case (final problem, final trace)) {
      Error.throwWithStackTrace(problem, trace);
    }
    return (answer.image!, answer.demands);
  }

  Future<Object?> _next() async {
    await _answers.moveNext();
    return _answers.current;
  }

  /// Gives back the memory that the last build needed and the next does not.
  void rest() => _requests?.send(null);

  Future<void> close() async {
    _port.close();
    await deleteSoon(_place);
  }

  static Future<void> _serve(
    (Rebuilds Function(), String, SendPort) given,
  ) async {
    final (open, place, answers) = given;
    final builds = open(), state = '$place/state';
    final requests = ReceivePort();
    answers.send(requests.sendPort);
    await for (final request in requests) {
      if (request is! AssetDemands) {
        builds.rest();
        continue;
      }
      CommandImage? image;
      (Object, StackTrace)? problem;
      try {
        image = .ofBytes((await builds.build(assets: request)).bytes);
      } catch (error, trace) {
        problem = (error, trace);
      }
      final moves = _hasSnapshots && builds.isAnew;
      final _Answer answer = (
        image: image,
        demands: request,
        files: builds.files,
        problem: problem,
        moves: moves,
      );
      answers.send(answer);
      if (!moves) continue;
      // There is no more memory for both the copy and what the build needed.
      builds.rest();
      _write(builds, state);
      await Isolate.spawn(_serve, (() => _read(state), place, answers));
      Isolate.exit();
    }
  }

  static const _hasSnapshots = bool.fromEnvironment('dartc.library.snapshot');

  /// Writes [builds] to a file that is gone once it is read. It does not fit
  /// into memory twice beside what the build needed.
  static void _write(Rebuilds builds, String path) {
    final file = File(path).openSync(mode: .write);
    try {
      writeSnapshot(builds, file.writeFromSync);
    } finally {
      file.closeSync();
    }
  }

  static Rebuilds _read(String path) {
    final file = File(path).openSync();
    try {
      return readSnapshot(file.lengthSync(), file.readIntoSync) as Rebuilds;
    } finally {
      file.closeSync();
      File(path).deleteSync();
    }
  }
}
