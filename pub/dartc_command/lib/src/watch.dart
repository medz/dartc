import 'dart:async';
import 'dart:io';

import 'package:dartc_driver/dartc_driver.dart' show AssetDemands, HookAssets;
import 'package:dartc_sources/dartc_sources.dart' show StandardLibraries;

import 'build.dart';
import 'files.dart';
import 'options.dart';

/// Runs a program, and runs it again each time that a file changes that it was
/// made of. The last one goes on until the next is there, or for as long as
/// there are errors.
///
/// It looks at the files again and again. What systems tell of changes differs
/// on each, does not reach everywhere, and can get lost.
final class Watch(
  final CommandOptions _options,
  final StandardLibraries _libraries, {
  required final Future<HookAssets?> Function() _runHooks,

  /// Writes what is wrong with the program.
  required final void Function(Exception) _report,

  /// Where it says what it does.
  required final StringSink _tells,
}) {
  late final _builds = Rebuilds(
    _options.source,
    _libraries,
    _options.compile,
    packages: _options.entry.configuration,
  );

  /// Where the programs are. Until there is one, a signal ends dartc, as nothing
  /// has to be deleted.
  Directory? _directory;
  final _signals = <StreamSubscription<ProcessSignal>>[];
  final _stopped = Completer<ProcessSignal>();

  /// The program that runs, and where it is.
  ({Process process, Directory place})? _running;
  var _count = 0;

  /// The files that the last program was made of, and how each was then.
  final _files = <String, String>{};
  var _hookFiles = const <String>{};

  /// Runs the program until a signal ends that, and gives the exit code.
  Future<int> run() async {
    try {
      while (!_stopped.isCompleted) {
        await _update();
        await _change();
      }
      final code = await _running?.process.exitCode;
      if (code != null && (code >= 0 || Platform.isWindows)) return code;
      // As shells tell of a signal that ended a program.
      return 128 + (code?.abs() ?? (await _stopped.future).signalNumber);
    } finally {
      _running?.process.kill();
      if (_directory case final made?) await deleteSoon(made);
      for (final signal in _signals) {
        await signal.cancel();
      }
    }
  }

  Directory _begin() {
    for (final signal in [
      ProcessSignal.sigint,
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ]) {
      _signals.add(signal.watch().listen(_heed));
    }
    return Directory.systemTemp.createTempSync('dartc-run-');
  }

  /// A terminal interrupts the program too, which decides what to do.
  void _heed(ProcessSignal signal) {
    if (signal == .sigterm) _running?.process.kill();
    if (!_stopped.isCompleted) _stopped.complete(signal);
  }

  /// Compiles the program and puts it in the place of the one that runs, or
  /// says what is wrong with it.
  Future<void> _update() async {
    final watch = Stopwatch()..start(), begin = DateTime.now();
    final Directory place;
    final String program;
    try {
      final hooks = await _runHooks();
      _hookFiles = hooks?.files ?? const {};
      final demands = AssetDemands(hooks?.supplies ?? _options.supplies);
      final image = await _builds.build(assets: demands);
      place = Directory('${(_directory ??= _begin()).path}/${_count++}')
        ..createSync();
      final end = Platform.isWindows ? '.exe' : '';
      program = '${place.path}/${_options.entry.name}$end';
      await demands
          .assemble(_options.compile.target.label)
          .placeBeside(program, () => writeExecutable(image.stream, program));
    } on Exception catch (problem) {
      _report(problem);
      _tells.writeln('Waiting for a change.');
      _note(begin);
      return _builds.rest();
    }
    _note(begin);
    final isFirst = _running == null;
    await _end();
    if (_stopped.isCompleted) return;
    if (!isFirst) {
      _tells.writeln('Compiled again in ${watch.elapsedMilliseconds} ms.');
    }
    final process = await Process.start(
      program,
      _options.arguments,
      environment: _options.environment,
      mode: .inheritStdio,
    );
    _running = (process: process, place: place);
    unawaited(
      process.exitCode.then((code) {
        if (_running?.process != process || _stopped.isCompleted) return;
        _tells.writeln('The program ended with $code. Waiting for a change.');
      }),
    );
    _builds.rest();
  }

  /// Ends the program that runs. One that does not do what it is asked has a
  /// moment.
  Future<void> _end() async {
    final running = _running;
    if (running == null) return;
    final (:process, :place) = running;
    _running = null;
    process.kill();
    final late = Timer(
      const Duration(seconds: 5),
      () => process.kill(.sigkill),
    );
    await process.exitCode;
    late.cancel();
    await deleteSoon(place);
  }

  /// Notes the files that decide about the program that was made since [begin].
  void _note(DateTime begin) {
    final files = {
      _options.source,
      ?_options.configuration,
      ..._builds.files,
      ..._hookFiles,
    };
    _files.removeWhere((file, _) => !files.contains(file));
    // The clock of a file system can be behind.
    final start = begin.subtract(const Duration(milliseconds: 20));
    for (final file in files) {
      // What is known already is as it was before. One that changed since then
      // can have been read before that or after.
      _files[file] ??= FileStat.statSync(file).modified.isBefore(start)
          ? stateOf(file)
          : '';
    }
  }

  /// Waits until one of the files is another, and then until they stay as they
  /// are for a moment, or until a signal comes.
  Future<void> _change() async {
    final root = Uri.parse(_options.root).toFilePath();
    final own = <String>[], others = <String>[];
    for (final file in _files.keys) {
      (file.startsWith(root) ? own : others).add(file);
    }
    var hasChanged = false;
    for (var round = 0; !_stopped.isCompleted; round++) {
      // Those of other packages seldom change, and there can be many.
      final looksAtAll = hasChanged || round % 10 == 0;
      final now = _look(own) | (looksAtAll && _look(others));
      if (hasChanged && !now) return;
      hasChanged |= now;
      await Future.any([
        Future<void>.delayed(
          hasChanged
              ? const Duration(milliseconds: 20)
              : const Duration(milliseconds: 100),
        ),
        _stopped.future,
      ]);
    }
  }

  /// Notes how [files] are now, and gives whether one is another.
  bool _look(List<String> files) {
    var isOther = false;
    for (final file in files) {
      final now = stateOf(file);
      if (now == _files[file]) continue;
      _files[file] = now;
      isOther = true;
    }
    return isOther;
  }
}
