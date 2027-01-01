@TestOn('windows')
library;

import 'dart:ffi';

import 'package:dartc_object/coff.dart';
import 'package:dartc_windows/dartc_windows.dart';
import 'package:test/test.dart';

/// A program with a function that is not where dartc says does not start.
void main() {
  test('the system has every function that code of C can use', () {
    final machine = Abi.current() == .windowsArm64
        ? CoffMachine.arm64
        : CoffMachine.x64;
    final missing = [
      for (final place in placesInWindows(machine))
        if (place.split('@') case [final name, final library]
            when !DynamicLibrary.open(library).providesSymbol(name))
          place,
    ];
    expect(missing, isEmpty);
  });
}
