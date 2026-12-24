import 'dart:isolate';
import 'dart:typed_data';

final class const Tagged(final Object value);

/// Constants that lead to keys with hash codes, which each isolate makes.
const tags = [
  Tagged({1, 2}),
  Tagged({
    'a': [1.5],
    'b': {'c'},
  }),
];

int answer(List<Object?> message) {
  final [again, first, map, bytes, moved] = message;
  if (!identical(again, message[1]) || !identical(first, tags)) return -1;
  final held = moved as TransferableTypedData;
  final data = held.materialize().asInt32List();
  final keys = (map as Map).keys;
  if (!keys.every((k) => map.containsKey('$k'))) return -2;
  return data.last + map['k${data.length}'] as int == 44 &&
          (bytes as Uint8List).last == 3
      ? 1
      : 0;
}

Future<void> main() async {
  var sum = 0;
  for (var i = 0; i < 4; i++) {
    // The copies get memory that held something else.
    for (var k = 0; k < 400; k++) {
      Uint8List(4000).fillRange(0, 4000, 255);
    }
    final held = Int32List(20)..last = 2;
    TransferableTypedData.fromList([held]);
    final message = [
      tags,
      tags,
      {for (var k = 0; k < 40; k++) 'k$k': k + 22},
      Uint8List.sublistView(Uint8List.fromList([1, 2, 3, 4]), 1, 3),
      TransferableTypedData.fromList([held]),
    ];
    sum += await Isolate.run(() => answer(message));
    final port = ReceivePort();
    port.sendPort.send([tags.last, for (var k = 0; k < 9; k++) '$k']);
    final [tag, ...rest] = await port.first as List;
    sum += identical(tag, tags.last) && rest.join() == '012345678' ? 10 : 0;
  }
  print(sum);
}
