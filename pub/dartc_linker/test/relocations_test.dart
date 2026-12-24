import 'dart:typed_data';

import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

ByteData _link(NativeObject code, Map<String, int> symbols, {int address = 0}) {
  return ByteData.sublistView(code.linkedText(symbols, address));
}

void main() {
  test('x64 displacement crossing a chunk boundary', _splitDisplacement);

  test('each low uses the page of the ADRP feeding its register', () {
    final text = ByteData(16)
      ..setUint32(0, 0x90000001, .little) // adrp x1, data+9
      ..setUint32(4, 0x90000002, .little) // adrp x2, data
      ..setUint32(8, 0x91000020, .little) // add x0, x1, :lo12:data+9
      ..setUint32(12, 0xf9400043, .little); // ldr x3, [x2, :lo12:data+8]
    final code = NativeObject(
      TextSection(text.buffer.asUint8List(), const {}, [
        Relocation(0, .page21, 'data', 9),
        Relocation(4, .page21, 'data'),
        Relocation(8, .pageOffset12, 'data', 9),
        Relocation(12, .pageOffset12, 'data', 8),
      ]),
    );
    final words = _link(code, {'data': 0xff8}, address: 0x2000);
    expect(words.getUint32(0, .little), 0xf0ffffe1);
    expect(words.getUint32(4, .little), 0xd0ffffe2);
    expect(words.getUint32(8, .little), 0x91000420);
    expect(words.getUint32(12, .little), 0xf9480043);
  });

  test('a scaled unsigned offset must fit in twelve bits', () {
    NativeObject load(int word) {
      final bytes = ByteData(8)
        ..setUint32(0, 0x90000001, .little)
        ..setUint32(4, word, .little);
      return NativeObject(
        TextSection.assemble([
          Fragment(
            'f',
            bytes.buffer.asUint8List(),
            const [],
            addresses: [AddressSite(0, 'data')],
          ),
        ]),
      );
    }

    final byte = load(0x39400420);
    final last = _link(byte, {'data': 0xffe});
    expect(last.getUint32(4, .little), 0x397ffc20);
    expect(() => _link(byte, {'data': 0xfff}), throwsA(isA<ImageError>()));
    final word = load(0xf9400420);
    expect(() => _link(word, {'data': 1}), throwsA(isA<ImageError>()));
  });

  test('a difference reports an unresolved base by name', () {
    final code = NativeObject(
      TextSection(Uint8List(0), const {}, const []),
      tables: const {
        'table': {0: 'f'},
      },
    );
    expect(
      () => code.linkedConstants({'f': 8}),
      throwsA(
        isA<ImageError>().having(
          (e) => e.message,
          'message',
          contains('table'),
        ),
      ),
    );
  });
}

void _splitDisplacement() {
  const boundary = 64 * 1024;
  final code = NativeObject(
    TextSection(Uint8List(boundary + 8), const {}, [
      Relocation(boundary + 3, .call32, 'later'),
      Relocation(boundary - 2, .relative32, 'here'),
    ]),
  );
  final symbols = {'here': boundary + 8};
  final chunks = code.textChunks(symbols, 0).iterator;
  expect(chunks.moveNext(), isTrue);
  expect(
    ByteData.sublistView(chunks.current).getInt32(boundary - 2, .little),
    6,
  );
  symbols['later'] = boundary;
  expect(chunks.moveNext(), isTrue);
  expect(ByteData.sublistView(chunks.current).getInt32(1, .little), -7);
  expect(chunks.moveNext(), isFalse);
  expect(code.text.bytes[boundary - 2], 0);
}
