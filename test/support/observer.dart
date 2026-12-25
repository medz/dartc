import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'c.dart';
import 'compile.dart';

/// Runs programs and sees the threads that they start.
final class Observer._(
  /// The library that tells of each thread that is joined, on macOS.
  final String? _probe,

  /// On Linux and Windows, the program that traces another.
  final String? _trace,
) {
  static Future<Observer> start(String directory) async {
    if (Platform.isLinux) return ._(null, await buildTrace(directory));
    if (Platform.isWindows) {
      final trace = '$directory/trace.exe';
      await compileC(['test/parallel/windows.c', '-o', trace]);
      return ._(null, trace);
    }
    final probe = '$directory/observe.dylib';
    await compileC(['-dynamiclib', 'test/parallel/observe.c', '-o', probe]);
    return ._(probe, null);
  }

  /// Expects that [program] prints [output] and shares its work with a helper,
  /// unless it is [serial]. It joins [joins] helpers in all, or [least] or more.
  Future<void> call(
    String program,
    String output, {
    List<String> args = const [],
    bool fail = false,
    bool serial = false,
    int cpus = 2,
    String? online,
    int? joins,
    int? least,
    int? failsAt,
    Object? load,
    bool lag = false,
    Map<String, String> environment = const {},
  }) async {
    final result = await runTestProgram(
      _trace ?? program,
      arguments: [if (_trace != null) program, ...args],
      environment: {
        ...environment,
        'DYLD_INSERT_LIBRARIES': ?_probe,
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
      expect(
        lines,
        hasLength(least == null ? joins ?? 1 : greaterThanOrEqualTo(least)),
      );
      expect(
        lines,
        everyElement(matches(r'^joined [1-9]\d* [1-9]\d* [1-9]\d*$')),
      );
    }
  }
}
