import 'dart:io';

import 'package:test/test.dart';

import '../support/hosts.dart';
import '../support/ssa_verification.dart';

void main() {
  test('the compiler reports the broken lowering edge and how to rerun', () {
    final result = readSsaVerificationReceipt('diagnostic');
    final source = File(result['source']! as String);
    final output = result['output']! as String;
    final rerun = '$ssaVerificationPrep diagnostic';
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

  if (Host.all.any((host) => host.target == .macosArm64)) {
    test('verifying SSA preserves pure and mixed executable bytes', () {
      final builds = readSsaVerificationReceipt('bytes');
      final rerun = '$ssaVerificationPrep bytes';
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
}
