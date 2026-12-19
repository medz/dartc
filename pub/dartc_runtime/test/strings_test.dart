import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  const tags = (
    none: 0,
    integer: 1,
    boolean: 2,
    floating: 3,
    narrow: 4,
    wide: 5,
  );

  test('String data preserves code units until UTF-8 output', () {
    const text = '𝄞\udc00|\ud800';
    final data = ByteData.sublistView(stringConstant(text, tags.wide));
    expect(data.getUint32(heapFormat.tag, .little), tags.wide);
    expect(data.getUint64(heapFormat.count, .little), 10);
    expect(
      [
        for (var i = heapFormat.payload; i < data.lengthInBytes; i += 2)
          data.getUint16(i, .little),
      ],
      [0xd834, 0xdd1e, 0xdc00, 0x7c, 0xd800, 0, 0, 0],
    );
    const replacement = [0xef, 0xbf, 0xbd];
    expect(textConstant(text).skip(8), [
      0xf0,
      0x9d,
      0x84,
      0x9e,
      ...replacement,
      0x7c,
      ...replacement,
    ]);
    final encoder = stringUtf8Service(tags);
    expect(encoder.signature.references, {0});
    expect(encoder.signature.returnsReference, isTrue);
    final calls = encoder.indexDefinitions().values.whereType<CallDirect>();
    expect(calls.single.target, allocateBytes);
    expect(calls.single.collects, isTrue);
  });

  test('binary64 conversion finishes before allocating the String', () {
    final digits = floatingDigitsService();
    final calls = digits.indexDefinitions().values.whereType<CallDirect>();
    expect(calls.any((call) => call.collects), isFalse);
    final render = floatingStringService(tags);
    final ops = render.indexDefinitions();
    final [format, allocate, copy] = ops.values
        .whereType<CallDirect>()
        .toList();
    expect(format.target, digits.declaration);
    expect(format.arguments.first, render.parameters.single);
    expect(allocate.target, allocateBytes);
    expect(allocate.collects, isTrue);
    expect(ops[allocate.arguments.last], format);
    expect(copy.arguments.skip(1), [
      format.arguments.last,
      allocate.arguments.last,
    ]);
  });
}
