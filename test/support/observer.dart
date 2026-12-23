import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'c.dart';
import 'compile.dart';

/// Runs programs and sees the threads that they start.
final class Observer._(
  /// The library that tells of each thread that is joined, except on Windows.
  final String? _probe,

  /// On Linux and Windows, the program that traces another.
  final String? _trace,
) {
  static Future<Observer> start(String directory) async {
    if (Platform.isWindows) {
      final trace = '$directory/trace.exe';
      await compileC(['test/parallel/windows.c', '-o', trace]);
      return ._(null, trace);
    }
    final probe = '$directory/observe.${Platform.isMacOS ? 'dylib' : 'so'}';
    final cc = await Process.run('cc', [
      '-Wall',
      '-Werror',
      if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
      'test/parallel/observe.c',
      if (Platform.isLinux) ...['-ldl', '-pthread'],
      '-o',
      probe,
    ]);
    expect(cc.exitCode, 0, reason: '${cc.stderr}');
    return ._(probe, Platform.isLinux ? await buildTrace(directory) : null);
  }

  /// Expects that [program] prints [output] and shares its work with a helper,
  /// unless it is [serial].
  Future<void> call(
    String program,
    String output, {
    List<String> args = const [],
    bool fail = false,
    bool serial = false,
    int cpus = 2,
    String? online,
    int? joins,
    int? failsAt,
    Object? load,
    bool lag = false,
    bool foreign = false,
    Map<String, String> environment = const {},
  }) async {
    final result = await runTestProgram(
      _trace ?? program,
      arguments: [if (_trace != null) program, ...args],
      environment: {
        ...environment,
        if (Platform.isMacOS)
          'DYLD_INSERT_LIBRARIES': _probe!
        // Only the explicit process lookup needs the fixture's C symbols.
        else if (foreign)
          'TEST_LIBRARY': _probe!,
        'TEST_CPUS': '$cpus',
        'TEST_ONLINE': ?online,
        if (load != null) 'TEST_LOAD': '$load',
        if (lag) 'TEST_LAG': '1',
        if (fail) 'FAIL_CREATE': '1',
        if (failsAt != null) 'FAIL_CREATE': '$failsAt',
      },
    );
    if (result == null) return;
    expect(
      (result.exitCode, result.stdout),
      (0, output),
      reason: result.stderr,
    );
    if (serial || fail) {
      expect(result.stderr, fail ? 'create failed\n' : '');
    } else {
      // Distinct OS threads each did work. Timing the overlap belongs in bench.
      final lines = LineSplitter.split(result.stderr).toList();
      if (failsAt != null) expect(lines.remove('create failed'), isTrue);
      expect(lines, hasLength(joins ?? 1));
      expect(
        lines,
        everyElement(matches(r'^joined [1-9]\d* [1-9]\d* [1-9]\d*$')),
      );
    }
  }
}
