import 'dart:typed_data';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

void main() {
  test('ELF images select providers for function and data pointers', () {
    final text = TextSection(Uint8List(4), const {'entry': 0}, const []);
    for (final target in ElfMachine.values) {
      for (final (symbols, libc, libm) in [
        (['dlopen', 'dlsym', 'readlink', 'frexp'], true, false),
        (['dlsym', 'fmod'], true, true),
        (['sqrt', 'ceil', 'hypotf'], false, true),
        (['fmaximum', 'f32sqrtf64', 'sinpi'], false, true),
        (['signgam'], false, true),
      ]) {
        final code = NativeObject(
          text,
          externals: symbols,
          objects: {
            'table': DataFragment(Uint8List(8 * symbols.length), {
              for (final (i, symbol) in symbols.indexed) i * 8: symbol,
            }, writable: false),
          },
        );
        for (final bytes in [
          linkElfLibrary(code, target, .glibc, name: 'lookup.so'),
          linkElf(code, target, entry: 'entry').bytes,
        ]) {
          final image = String.fromCharCodes(bytes);
          expect(image.contains('libc.so.6\x00'), libc);
          expect(image.contains('libm.so.6\x00'), libm);
        }
      }
    }
  });

  test('only the file page already containing text can share its mapping', () {
    final text = TextSection(Uint8List(4), const {'entry': 0}, const []);
    for (final target in ElfMachine.values) {
      for (final alignment in [16, 4096]) {
        final code = NativeObject(
          text,
          externals: ['abort'],
          alignment: alignment,
          zeroFill: const {'owner': 8},
        );
        final elf = ByteData.sublistView(
          linkElf(code, target, entry: 'entry').bytes,
        );
        int word(int at) => elf.getUint64(at, .little);
        final count = elf.getUint16(56, .little);
        final fields = [
          for (var i = 0; i < count; i++)
            word(32) + i * ElfHeaders.segmentBytes,
        ];
        int field(int at) => elf.getUint32(at, .little);
        final loads = fields.where((at) => field(at) == 1);
        final flags = loads.map((at) => field(at + 4));
        expect(flags, [if (alignment == 4096) 4, 5, 6]);
        final relro = fields.singleWhere((at) => field(at) == 0x6474e552);
        int end(int at) => word(at + 16) + word(at + 40);
        expect(end(relro) % word(loads.last + 48), 0);
        expect(end(loads.last) - end(relro), 8);
      }
    }
  });
}
