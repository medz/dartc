import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_driver/dartc_driver.dart' show AssetDemands, CommandImage;

import 'build.dart';
import 'state_place.dart';
import 'other_snapshot.dart' if (dartc.library.snapshot) 'dartc:snapshot';

/// What a build gave, the files that decide about it, and whether the isolate
/// that made it leaves all that it keeps to another.
typedef _Answer = ({
  CommandImage? image,
  AssetDemands demands,
  Set<String> files,
  (Object, StackTrace)? problem,
  bool moves,
  bool lasts,
});

/// Has an isolate build a program again and again.
///
/// A build of the whole program needs far more memory than what it keeps, which
/// then lies all over the heap. So another isolate gets that and the one that
/// built it ends, which gives back all of its memory.
final class BuildIsolate(
  Rebuilds Function(String place) make,

  /// Where the isolates have their files.
  final StatePlace _place,
) {
  final _port = ReceivePort();
  late final _answers = StreamIterator<Object?>(_port);
  SendPort? _requests;

  /// Whether the place has all that a later process needs to go on from there,
  /// and whether an isolate still writes that.
  late bool _isKept = _place.isKept;
  var _isWriting = false;

  /// The files that decide what the last program is or which errors it has.
  var files = const <String>{};

  this {
    final builds = make(_place.path), isKept = _isKept, path = _place.path;
    unawaited(
      Isolate.spawn(_serve, (
        () => (isKept ? _read(path) : null) ?? builds,
        path,
        _port.sendPort,
      )),
    );
  }

  /// Compiles the program as it is now. What it needs of [demands] is in those
  /// that come back.
  Future<(CommandImage, AssetDemands)> build(AssetDemands demands) async {
    await _written();
    final requests = _requests ??= await _next() as SendPort;
    requests.send(demands);
    final answer = await _next() as _Answer;
    if (answer.moves) {
      _requests = null;
      _isWriting = true;
    }
    _isKept &= answer.lasts && !answer.moves;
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

  Future<void> _written() async {
    if (!_isWriting) return;
    _isKept = await _next() as bool;
    _isWriting = false;
  }

  /// Leaves what it has to the next process that builds the same program.
  Future<void> close() async {
    await _written().timeout(const Duration(seconds: 3), onTimeout: () {});
    _requests?.send(false);
    _port.close();
    await _place.leave(isKept: _isKept);
  }

  static Future<void> _serve(
    (Rebuilds Function(), String, SendPort) given,
  ) async {
    final (open, place, answers) = given;
    final builds = open(), requests = ReceivePort();
    answers.send(requests.sendPort);
    await for (final request in requests) {
      if (request == false) break;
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
        lasts: builds.lasts,
      );
      answers.send(answer);
      if (!moves) continue;
      // There is no more memory for both the copy and what the build needed.
      builds.rest();
      try {
        _write(builds, place);
      } on FileSystemException {
        // There is no room for it, so this one goes on.
        answers
          ..send(false)
          ..send(requests.sendPort);
        continue;
      }
      answers.send(true);
      await Isolate.spawn(_serve, (() => _read(place)!, place, answers));
      Isolate.exit();
    }
  }

  static const _hasSnapshots = bool.fromEnvironment('dartc.library.snapshot');

  /// Writes [builds] to a file in [place]. It does not fit into memory twice
  /// beside what the build needed.
  static void _write(Rebuilds builds, String place) {
    final file = File('$place/state').openSync(mode: .write);
    final check = Fingerprint();
    try {
      writeSnapshot(builds, (bytes) {
        file.writeFromSync(bytes);
        _check(check, bytes);
      });
      file.writeFromSync(check.close());
    } finally {
      file.closeSync();
    }
  }

  /// A digest as names have would take longer than all else.
  static void _check(Fingerprint check, Uint8List bytes) {
    final words = ByteData.sublistView(bytes);
    for (var i = 0; i < bytes.length; i += 8) {
      check.number(words.getUint64(i));
    }
  }

  /// What [_write] wrote in [place], wherever that was then, or null if it is
  /// not all there.
  static Rebuilds? _read(String place) {
    final RandomAccessFile file;
    try {
      file = File('$place/state').openSync();
    } on FileSystemException {
      return null;
    }
    try {
      final length = file.lengthSync() - Fingerprint.length;
      if (length <= 0 || length & 7 != 0) return null;
      final builds = readSnapshot(length, (bytes) {
        file.readIntoSync(bytes);
        final check = Fingerprint();
        _check(check, bytes);
        if (hexOf(check.close()) != hexOf(file.readSync(Fingerprint.length))) {
          throw const FormatException('Another snapshot');
        }
      });
      return (builds as Rebuilds)..moveTo(place);
    } on FormatException {
      return null;
    } finally {
      file.closeSync();
    }
  }
}
