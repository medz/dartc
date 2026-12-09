import 'dart:io';

import 'package:dartc_compiler/native.dart' show Target;
import 'package:test/test.dart';

import 'hosts.dart';
import 'programs.dart';

const _fixtures = [
  'print/constants.dart',
  'closures/closures_survive_collections.dart',
  'core/maps_and_sets_have_their_members.dart',
];
const _options = [(false, false), (true, false), (true, true)];
const _target = Target.linuxX64;
const _command =
    'DARTC_NATIVE_TARGET=linuxX64 dart test test/support/native_language_modes.dart';

typedef NativeLanguagePass = ({String fixture, NativeLanguageMode mode});

final requiredNativeLanguagePasses = List<NativeLanguagePass>.unmodifiable([
  for (final fixture in _fixtures)
    for (final (optimizes, collectsAlways) in _options)
      (
        fixture: fixture,
        mode: (
          target: _target,
          optimizes: optimizes,
          collectsAlways: collectsAlways,
        ),
      ),
]);

/// Requires each case and mode exactly once, including the expected ABI.
void checkNativeLanguagePasses(List<NativeLanguagePass> actual) {
  expect(
    actual,
    unorderedEquals(requiredNativeLanguagePasses),
    reason: 'The receipt must contain all checked Linux x64 executions.',
  );
}

void main() {
  test(
    'each required Linux language mode runs and matches its output',
    () async {
      expect(
        Platform.environment['DARTC_NATIVE_TARGET'],
        _target.name,
        reason: _command,
      );
      expect(Host.all.map((host) => host.target), [_target], reason: _command);
      final actual = <NativeLanguagePass>[];
      for (final fixture in _fixtures) {
        await checkLanguageProgram(
          {'main.dart': File('test/programs/$fixture').readAsStringSync()},
          emitsOtherTargets: false,
          onNativePass: (mode) => actual.add((fixture: fixture, mode: mode)),
        );
      }
      checkNativeLanguagePasses(actual);
      for (final (:fixture, :mode) in actual) {
        print(
          'Ran $fixture on ${mode.target.label}: '
          'optimizes=${mode.optimizes}, collectsAlways=${mode.collectsAlways}',
        );
      }
    },
    timeout: const Timeout.factor(6),
  );
}
