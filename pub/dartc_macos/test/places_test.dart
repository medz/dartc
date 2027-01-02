import 'dart:typed_data';

import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

const _bytes = 5 * 16384;

/// A program whose object `room` has the address of `entry` at [places], with
/// others before and after it.
NativeObject _program(Iterable<int> places) {
  DataFragment pointing(int bytes, Iterable<int> places) => DataFragment(
    Uint8List(bytes),
    {for (final at in places) at: 'entry'},
    writable: false,
  );
  return NativeObject(
    TextSection(Uint8List(4), const {'entry': 0}, const []),
    externals: const ['malloc'],
    objects: {
      'first': pointing(24, [8]),
      'room': pointing(_bytes, places),
      'last': pointing(24, [16]),
    },
  );
}

void main() {
  for (final machine in MachoMachine.values) {
    test('an image with only code has places on ${machine.name}', () {
      LinkedImage? linked;
      linkMacho(
        NativeObject(TextSection(Uint8List(4), const {'entry': 0}, const [])),
        machine,
        entry: 'entry',
        identifier: 'app',
        onLinked: (image) => linked = image,
      );
      final LinkedImage(:addresses, :places) = linked!;
      expect(addresses['entry'], places.text.address);
    });

    test('other words of an image can hold addresses on ${machine.name}', () {
      late LinkedImage linked;
      Uint8List link(NativeObject code) => linkMacho(
        code,
        machine,
        entry: 'entry',
        identifier: 'app',
        onLinked: (image) => linked = image,
      ).bytes;

      final all = link(_program([for (var at = 0; at < _bytes; at += 8) at]));
      final LinkedImage(:addresses, :places) = linked;
      final room = addresses['room']!, entry = addresses['entry']!;
      // Some pages have none, and some of the others start with none.
      for (final chosen in [
        const <int>[],
        const [0, 8, 40, 16384 - 8, 2 * 16384 + 800, _bytes - 8],
        const [_bytes - 16384],
      ]) {
        final image = Uint8List.fromList(all);
        final words = ByteData.sublistView(image);
        image.fillRange(
          places.offsetOf(room),
          places.offsetOf(room) + _bytes,
          0,
        );
        for (final at in chosen) {
          places.setAddress(words, room + at, entry);
        }
        places
          ..markAddresses(words, room, _bytes, {
            for (final at in chosen) room + at,
          })
          ..sign(image, all);

        // The first page has what tells one program from another.
        final wanted = link(_program(chosen));
        final own = places.text.offset;
        var directory = image.length - 8;
        while (words.getUint32(directory) != 0xfade0c02) {
          directory -= 4;
        }
        final hash = directory + words.getUint32(directory + 16);
        expect(image.length, wanted.length);
        for (final (start, end) in [(own, hash), (hash + 32, image.length)]) {
          expect(
            Uint8List.sublistView(image, start, end),
            Uint8List.sublistView(wanted, start, end),
          );
        }
      }
    });
  }
}
