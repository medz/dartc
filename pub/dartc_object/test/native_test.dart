import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

TextSection _accesses(ByteData words, [List<int>? lows]) =>
    TextSection.assemble([
      Fragment(
        'f',
        words.buffer.asUint8List(),
        const [],
        addresses: [AddressSite(0, 'data', lows)],
      ),
    ]);

void main() {
  test('a shared ADRP keeps both accesses on the same page in an object', () {
    final words = ByteData(12)
      ..setUint32(0, 0x90000001, .little)
      ..setUint32(4, 0xf9400020, .little)
      ..setUint32(8, 0xf9400422, .little);
    final code = NativeObject(
      _accesses(words, [4, 8]),
      objects: {
        for (final (name, bytes) in [('prefix', 4088), ('data', 16)])
          name: DataFragment(
            Uint8List(bytes),
            const {},
            writable: true,
            alignment: 8,
          ),
      },
    );
    expect(code.text.relocations.map((r) => r.addend), [0, 0, 8]);
    final prefix = NativeObject(code.text, zeroFill: const {'prefix': 4088});
    final extended = prefix.including([], zeroFill: const {'data': 16});
    for (final object in [code, extended]) {
      expect(object.data.alignment, 16);
      expect(object.data.offsets['data'], 4096);
      writeElfObject(object, .arm64);
    }
  });

  test('a host linker cannot carry a scaled offset into a shared page', () {
    final words = ByteData(8)
      ..setUint32(0, 0x90000001, .little)
      ..setUint32(4, 0xf9480020, .little); // ldr x0, [x1, #4096]
    final code = NativeObject(_accesses(words), zeroFill: const {'data': 4104});
    final fails = throwsA(isA<ImageError>());
    expect(() => writeMachoObject(code, .arm64, .macos), fails);
    expect(() => writeElfObject(code, .arm64), fails);
  });

  test('a gap before zero-filled data needs no file bytes', () {
    final text = TextSection(Uint8List(0), const {}, const []);
    final objects = {
      'x': DataFragment(
        Uint8List.fromList([1]),
        const {},
        writable: true,
        spacing: 16,
      ),
    };
    const tail = {'y': 8};
    final prefix = NativeObject(text, objects: objects);
    expect(prefix.data.memoryBytes, 1);
    for (final code in [
      NativeObject(text, objects: objects, zeroFill: tail),
      prefix.including([], zeroFill: tail),
    ]) {
      expect(code.data.bytes, [1]);
      expect(code.data.offsets['y'], 16);
      expect(code.data.memoryBytes, 24);
    }
  });

  test('local definitions satisfy imports and the object owns its bytes', () {
    final bytes = Uint8List(8);
    final code = NativeObject(
      TextSection(bytes, const {'f': 0}, const []),
      externals: const ['f', 'x', 'g'],
      objects: {
        'x': DataFragment(bytes, const {0: 'f'}, writable: true),
      },
    );
    expect(code.externals, ['g']);
    expect(code.importNumbers, {'g': 0});
    bytes[0] = 1;
    expect(code.text.bytes.first, 0);
    expect(code.data.bytes.first, 0);
    expect(() => code.data.bytes[0] = 1, throwsUnsupportedError);
    expect(() => code.data.pointers.clear(), throwsUnsupportedError);
    expect(() => code.data.offsets.clear(), throwsUnsupportedError);
  });
}
