@TestOn('windows')
library;

import 'dart:ffi';

import 'package:dartc_windows/dartc_windows.dart';
import 'package:test/test.dart';

/// Code for ARM64 calls another function for it.
final _onX64 = Abi.current() == .windowsArm64 ? '__intrinsic_setjmp' : '';

/// A program with a function that is not where dartc says does not start.
void main() {
  test('the system has every function that code of C can use', () {
    final missing = [
      for (final place in placesInWindows)
        if (place.split('@') case [final name, final library]
            when name != _onX64 &&
                !DynamicLibrary.open(library).providesSymbol(name))
          place,
    ];
    expect(missing, isEmpty);
  });
}
