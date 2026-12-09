import 'dart:io';

import 'package:dartc_compiler/driver.dart' show hostTarget;
import 'package:dartc_compiler/native.dart' show Target;
import 'package:test/test.dart';

import 'hosts.dart';

void main() {
  Matcher stateError(String detail) => throwsA(
    isA<StateError>().having((e) => e.message, 'message', contains(detail)),
  );

  test('the default leaves non-macOS execution opt-in', () {
    final hosts = Host.fromEnvironment({});
    expect(hosts.map((h) => h.target), [
      if (Platform.isMacOS) Target.macosArm64,
    ]);
  });

  test('a requested native target must match this machine', () {
    final wrong = hostTarget == Target.linuxX64
        ? Target.linuxArm64
        : Target.linuxX64;
    expect(
      () => Host.fromEnvironment({'DARTC_NATIVE_TARGET': wrong.name}),
      stateError('Native execution requires ${wrong.name}'),
    );
    expect(
      () => Host.fromEnvironment({'DARTC_NATIVE_TARGET': ''}),
      stateError('Unknown DARTC_NATIVE_TARGET'),
    );
  });

  test('an explicitly selected container must be configured', () {
    for (final variable in ['DARTC_LINUX_X64_IMAGE', 'DARTC_LINUX_X64']) {
      final hosts = Host.fromEnvironment({
        'DARTC_TARGETS': 'linuxX64',
        variable: 'selected-for-test',
      });
      expect(hosts.single.target, Target.linuxX64);
    }
    expect(
      () => Host.fromEnvironment({'DARTC_TARGETS': 'linuxX64'}),
      stateError('Set DARTC_LINUX_X64_IMAGE or DARTC_LINUX_X64'),
    );
    expect(
      () => Host.fromEnvironment({
        'DARTC_NATIVE_TARGET': 'linuxX64',
        'DARTC_TARGETS': 'linuxX64',
      }),
      stateError('not both'),
    );
  });

  final target = hostTarget;
  if (target != null) {
    final environment = {
      'DARTC_NATIVE_TARGET': target.name,
      'DARTC_${target.label.toUpperCase()}_IMAGE': 'not-used-locally',
    };
    final expected = switch (target) {
      .macosArm64 => 'Darwin arm64',
      .linuxArm64 => 'Linux aarch64',
      .linuxX64 => 'Linux x86_64',
    };
    final kernel = Process.runSync('uname', ['-sm']);
    final reported = '${kernel.stdout}'.trim();
    if (kernel.exitCode != 0 || reported != expected) {
      test('required native execution rejects an unverified kernel', () {
        expect(
          () => Host.fromEnvironment(environment),
          stateError(
            'Native execution requires $expected; uname reported "$reported".',
          ),
        );
      });
      return;
    }

    test('required native execution uses the local supervisor', () async {
      final host = Host.fromEnvironment(environment).single;
      expect(host.target, target);
      expect(await host.run('/bin/sh', arguments: ['-c', 'printf host']), (
        code: 0,
        output: 'host',
        errors: '',
      ));
    });
  }
}
