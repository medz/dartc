import 'dart:typed_data';

import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_windows/dartc_windows.dart';
import 'package:test/test.dart';

void main() {
  for (final machine in CoffMachine.values) {
    test('an image with only code has places on ${machine.name}', () {
      LinkedImage? linked;
      linkPe(
        NativeObject(TextSection(Uint8List(4), const {'entry': 0}, const [])),
        machine,
        entry: 'entry',
        onLinked: (image) => linked = image,
      );
      final LinkedImage(:addresses, :places) = linked!;
      expect(addresses['entry'], places.text.address);
    });
  }
}
