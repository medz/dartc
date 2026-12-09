@Tags(['ssa-verification'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/ssa_verification.dart';

void main() {
  const diagnostic = SsaVerificationCase.diagnostic;
  test(diagnostic.testName, () {
    final result = readSsaVerificationReceipt(diagnostic);
    final source = File(result['source']! as String);
    final output = result['output']! as String;
    final rerun = diagnostic.command;
    expect(
      (result['code'], result['stdout']),
      (1, ''),
      reason: '${result['stderr']}\n$rerun',
    );
    final command = brokenLoweringArguments(
      source.path,
      output,
    ).map((arg) => "'$arg'").join(' ');
    expect(
      result['stderr'],
      matches(
        RegExp(
          '^Invalid SSA after lowering in ${RegExp.escape('${source.uri}')}::choose, '
          r'block \d+, value \d+: edge to \d+ passes 0 arguments, expected 1'
          '\nRerun: DARTC_VERIFY_SSA=1 dartc ${RegExp.escape(command)}\n\$',
        ),
      ),
      reason: rerun,
    );
    expect(result['created'], isEmpty, reason: rerun);
  });

  const bytes = SsaVerificationCase.bytes;
  test(bytes.testName, () {
    final builds = readSsaVerificationReceipt(bytes);
    final rerun = bytes.command;
    for (final (name, backend) in [('pure', 'ssa'), ('mixed', 'mixed')]) {
      expect(
        (builds['$name-false'], builds['$name-true']),
        (backend, backend),
        reason: '$name: $rerun',
      );
      final baseline = ssaVerificationArtifact(name, false).readAsBytesSync();
      final checked = ssaVerificationArtifact(name, true).readAsBytesSync();
      expect(baseline, isNotEmpty, reason: '$name: $rerun');
      expect(checked, baseline, reason: '$name: $rerun');
    }
  });
}
