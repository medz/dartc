import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';
import 'package:test/test.dart';

import 'compiler.dart';
import 'expectations.dart';
import 'hosts.dart';

/// The target and options of a program that ran and matched its output.
typedef NativeLanguageMode = ({
  Target target,
  bool optimizes,
  bool collectsAlways,
});

/// Runs the programs in `test/programs` under [area], which do what their
/// comments tell, optimized and not, and when collecting always.
///
/// They are files, or directories with a `main.dart` and others.
void programs(String area) {
  final entities = Directory('test/programs/$area').listSync()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final entity in entities) {
    final name = entity.path.substring(entity.parent.path.length + 1);
    final sources = switch (entity) {
      Directory() => {
        for (final file in entity.listSync().whereType<File>())
          file.uri.pathSegments.last: file.readAsStringSync(),
      },
      _ => {'main.dart': File(entity.path).readAsStringSync()},
    };
    test(
      name,
      () => checkLanguageProgram(sources),
      timeout: const Timeout.factor(6),
    );
  }
}

/// Runs one fixture with its normal output, exit and diagnostic checks.
/// Reports a mode only after the native run matches those checks.
Future<void> checkLanguageProgram(
  Map<String, String> sources, {
  bool emitsOtherTargets = true,
  void Function(NativeLanguageMode)? onNativePass,
}) {
  final expected = Expectations.of(sources['main.dart']!);
  expect(expected.isTold, isTrue, reason: 'nothing is expected');
  // Outside the package, as users have them.
  return _check(
    '${writeSources(sources).path}/main.dart',
    expected,
    emitsOtherTargets: emitsOtherTargets,
    onNativePass: onNativePass,
  );
}

/// Checks that [source], which is generated, does what the official Dart says,
/// optimized and not, and when collecting always.
Future<void> compareGenerated(String source) async {
  final path = '${writeSources({'main.dart': source}).path}/main.dart';
  final official = await Process.run('$hostSdk/bin/dart', ['run', path]);
  expect(official.exitCode, 0, reason: '${official.stderr}');
  expect(official.stdout, isNotEmpty);
  final output = Expectations.linesOf('${official.stdout}');
  await _check(path, Expectations(output: output));
}

/// Runs a generated program against an independent oracle for its output.
Future<void> checkGenerated(String source, List<String> output) => _check(
  '${writeSources({'main.dart': source}).path}/main.dart',
  Expectations(output: output),
);

Future<void> _check(
  String path,
  Expectations expected, {
  bool emitsOtherTargets = true,
  void Function(NativeLanguageMode)? onNativePass,
}) async {
  if (expected.isRefused) {
    final elsewhere = expected.elsewhere;
    final fails = elsewhere == null
        ? failsWith(expected.problems)
        : throwsA(
            isA<CompileFailure>().having(
              (failure) => '$failure',
              'problems',
              contains(elsewhere),
            ),
          );
    await expectLater(_translate(path), fails);
    return;
  }
  final module = await _translate(path);
  void agrees(String level, int code, String output, String errors) {
    expect(Expectations.linesOf(output), expected.output, reason: level);
    // Stack traces, which follow, are not compared, as in tool/expect.dart.
    final told = Expectations.linesOf(errors)
        .takeWhile((line) => !line.startsWith('#0 '));
    expect(told, expected.errors, reason: level);
    expect(code, expected.exitCode, reason: level);
  }

  final optimized = optimizeProgram(module);
  for (final host in Host.all) {
    for (final (program, optimizes, collectsAlways) in [
      (module, false, false),
      (optimized, true, false),
      if (!expected.isLong) (optimized, true, true),
    ]) {
      final file = '$path-$optimizes-$collectsAlways';
      final lowered = lowerProgram(
        program,
        system: host.target.system,
        collectsAlways: collectsAlways,
        foldsLir: optimizes,
      );
      host.write(lowered, file, entry: entrySymbol);
      final (:code, :output, :errors) = await host.run(file);
      final level = [
        '${host.target}',
        if (!optimizes) 'not optimized',
        if (collectsAlways) 'collecting always',
      ].join(', ');
      agrees(level, code, output, errors);
      onNativePass?.call((
        target: host.target,
        optimizes: optimizes,
        collectsAlways: collectsAlways,
      ));
    }
  }
  if (!emitsOtherTargets) return;
  // Code for the targets that no host runs is still made.
  final run = {for (final host in Host.all) host.target};
  for (final target in Target.values.where((t) => !run.contains(t))) {
    final lowered = lowerProgram(
      optimized,
      system: target.system,
      foldsLir: true,
    );
    emitCode(lowered, target: target, entry: entrySymbol);
  }
}

Future<HirModule> _translate(String path) async =>
    translateProgram(await loadProgram(path, sdk: await packagedSdk()));
