import 'dart:async';
import 'dart:io';

import 'package:dartc/compiler.dart' show CompileOptions;
import 'package:dartc_driver/dartc_driver.dart'
    show AssetDemands, HookAssets, LibraryFile;
import 'package:dartc_sources/dartc_sources.dart' show StandardLibraries;

import 'build.dart';
import 'build_isolate.dart';
import 'files.dart';
import 'options.dart';
import 'state_place.dart';

/// Runs a program, and runs it again each time that a file changes that it was
/// made of. The last one goes on until the next is there, or for as long as
/// there are errors.
///
/// It looks at the files again and again. What systems tell of changes differs
/// on each, does not reach everywhere, and can get lost.
final class Watch(
  final CommandOptions _options,
  final StandardLibraries _libraries, {

  /// Runs the build hooks, and adds to the files what they depend on, even if
  /// they fail.
  required final Future<HookAssets?> Function(Set<String> files) _runHooks,

  /// Writes what is wrong with the program.
  required final void Function(Exception) _report,

  /// Where it says what it does.
  required final StringSink _tells,
}) {
  late final _builds = BuildIsolate(
    (place) => Rebuilds(
      _options.source,
      _libraries,
      _options.compile,
      packages: _options.entry.configuration,
      place: place,
    ),
    StatePlace.take([
      Directory.current.path,
      _options.source,
      _options.entry.configuration,
      compile.target.label,
      compile.enableAsserts,
      compile.symbols,
      compile.libc,
      compile.threads,
      for (final MapEntry(:key, :value) in compile.define.entries) ...[
        key,
        value,
      ],
    ]),
  );
  CompileOptions get compile => _options.compile;

  /// Where the programs are. Until there is one, a signal ends dartc, as nothing
  /// has to be deleted.
  Directory? _directory;
  final _signals = <StreamSubscription<ProcessSignal>>[];

  /// The signal that ended it, and what to do at once when one comes.
  ProcessSignal? _stop;
  void Function()? _wake;

  /// The program that runs, and where it is.
  ({Process process, Directory place})? _running;
  var _count = 0;

  /// The files that the last program was made of, and how each was then.
  final _files = <String, String>{};
  var _hookFiles = const <String>{};

  /// How far the clock of a file system can be behind.
  static const _margin = Duration(milliseconds: 20);

  /// Runs the program until a signal ends that, and gives the exit code.
  Future<int> run() async {
    try {
      // What was saved just before would seem to have changed since.
      await _pause(_margin);
      while (_stop == null) {
        await _update();
        await _change();
      }
      final code = await _running?.process.exitCode;
      if (code != null && (code >= 0 || Platform.isWindows)) return code;
      // As shells tell of a signal that ended a program.
      return 128 + (code?.abs() ?? _stop!.signalNumber);
    } finally {
      _running?.process.kill();
      await _builds.close();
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
    _stop ??= signal;
    _wake?.call();
  }

  /// Compiles the program and puts it in the place of the one that runs, or
  /// says what is wrong with it.
  Future<void> _update() async {
    final watch = Stopwatch()..start(), begin = DateTime.now();
    final Directory place;
    final String program;
    final hookFiles = <String>{};
    try {
      final hooks = await _runHooks(hookFiles);
      _hookFiles = hookFiles;
      final (image, demands) = await _builds.build(
        AssetDemands(hooks?.supplies ?? _options.supplies),
      );
      place = Directory('${(_directory ??= _begin()).path}/${_count++}')
        ..createSync();
      final end = Platform.isWindows ? '.exe' : '';
      program = '${place.path}/${_options.entry.name}$end';
      await demands
          .assemble(_options.compile.target.label)
          .placeBeside(program, () => writeExecutable(image.stream, program));
    } on Exception catch (problem) {
      // A hook that fails does not tell what it depends on.
      _hookFiles = {..._hookFiles, ...hookFiles};
      _report(problem);
      _tells.writeln('Waiting for a change.');
      return _note(begin);
    }
    _note(begin);
    final isFirst = _running == null;
    await _end();
    if (_stop != null) return;
    if (!isFirst) {
      _tells.writeln('Compiled again in ${watch.elapsedMilliseconds} ms.');
    }
    final Process process;
    try {
      process = await Process.start(
        program,
        _options.arguments,
        environment: _options.environment,
        mode: .inheritStdio,
      );
    } on ProcessException catch (problem) {
      _report(problem);
      _tells.writeln('Waiting for a change.');
      return await deleteSoon(place);
    }
    _running = (process: process, place: place);
    // It came before the program was there.
    if (_stop case final signal?) process.kill(signal);
    unawaited(
      process.exitCode.then((code) {
        if (_running?.process != process || _stop != null) return;
        _tells.writeln('The program ended with $code. Waiting for a change.');
      }),
    );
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
      ?_options.configuration,
      for (final supply in _options.supplies.values)
        if (supply case LibraryFile(:final path)) path,
      ..._builds.files,
      // What dartc and the hooks write there follows from the others.
      for (final file in _hookFiles)
        if (!Uri.file(file).path.contains('/.dart_tool/dartc/')) file,
    };
    _files.removeWhere((file, _) => !files.contains(file));
    final start = begin.subtract(_margin);
    for (final file in files) {
      // What is known already is as it was before. One that changed since then
      // can have been read before that or after.
      if (_files.containsKey(file)) continue;
      final state = stateOf(file);
      final isOlder = FileStat.statSync(file).modified.isBefore(start);
      _files[file] = isOlder ? state : '';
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
    for (var round = 0; _stop == null; round++) {
      // All that only the build needed is dead now, and nobody waits.
      if (round == 5) _builds.rest();
      // Those of other packages seldom change, and there can be many.
      final looksAtAll = hasChanged || round % 10 == 0;
      final now = _look(own) | (looksAtAll && _look(others));
      if (hasChanged && !now) return;
      hasChanged |= now;
      await _pause(hasChanged ? _margin : const Duration(milliseconds: 100));
    }
  }

  /// Waits for so long, or until a signal comes.
  Future<void> _pause(Duration time) {
    final done = Completer<void>();
    final timer = Timer(time, done.complete);
    _wake = () {
      timer.cancel();
      if (!done.isCompleted) done.complete();
    };
    return done.future;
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
