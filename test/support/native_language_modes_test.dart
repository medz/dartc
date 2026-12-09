import 'package:dartc_compiler/native.dart' show Target;
import 'package:test/test.dart';

import 'native_language_modes.dart';

void main() {
  final required = requiredNativeLanguagePasses;
  final rejected = throwsA(isA<TestFailure>());

  test('one checked execution per fixture and mode is accepted', () {
    expect(required, hasLength(9));
    checkNativeLanguagePasses(required.reversed.toList());
  });

  test('a green suite with no native executions is rejected', () {
    expect(() => checkNativeLanguagePasses([]), rejected);
  });

  test('one missing mode is rejected even if other modes ran', () {
    final missing = required.sublist(0, required.length - 1);
    expect(() => checkNativeLanguagePasses(missing), rejected);
    final duplicate = [...missing, missing.first];
    expect(() => checkNativeLanguagePasses(duplicate), rejected);
  });

  test('an execution on a different ABI is rejected', () {
    final (:fixture, :mode) = required.last;
    final wrongTarget = [
      ...required.take(required.length - 1),
      (
        fixture: fixture,
        mode: (
          target: Target.linuxArm64,
          optimizes: mode.optimizes,
          collectsAlways: mode.collectsAlways,
        ),
      ),
    ];
    expect(() => checkNativeLanguagePasses(wrongTarget), rejected);
  });
}
