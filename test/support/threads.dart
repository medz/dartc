import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'compile.dart';

final class ThreadProbe() {
  late Directory work;
  late String probe;
  Future<void> start() async {
    work = Directory('.dart_tool').absolute.createTempSync('dartc-parallel-');
    addTearDown(() => work.deleteSync(recursive: true));
    probe = '${work.path}/observe.${Platform.isMacOS ? 'dylib' : 'so'}';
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
  }

  Future<void> observe(
    String program,
    String output, {
    List<String> args = const [],
    bool fail = false,
    bool serial = false,
    int cpus = 2,
    int? joins,
    bool partial = false,
    Object? load,
    bool lag = false,
  }) async {
    final result = await runTestProgram(
      program,
      arguments: args,
      environment: {
        Platform.isMacOS ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD': probe,
        'TEST_CPUS': '$cpus',
        if (load != null) 'TEST_LOAD': '$load',
        if (lag) 'TEST_LAG': '1',
        if (fail) 'FAIL_CREATE': '1',
        if (partial) 'FAIL_CREATE': '3',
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
      if (partial) expect(lines.remove('create failed'), isTrue);
      expect(lines, hasLength(joins ?? 1));
      expect(
        lines,
        everyElement(matches(r'^joined [1-9]\d* [1-9]\d* [1-9]\d*$')),
      );
    }
  }
}
