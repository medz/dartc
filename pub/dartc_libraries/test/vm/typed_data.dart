import 'dart:math';

import 'package:dartc_libraries/typed_data/typed_data.dart';
import 'package:test/test.dart';

/// One list type: its name, a new list and whether it holds what it is given.
typedef _Integers = (
  String name,
  TypedDataList<int> Function(List<int> elements),
  int Function(int value) stored,
);

final _integers = <_Integers>[
  ('Int8List', Int8List.fromList, (v) => v.toSigned(8)),
  ('Uint8List', Uint8List.fromList, (v) => v.toUnsigned(8)),
  ('Uint8ClampedList', Uint8ClampedList.fromList, (v) => v.clamp(0, 255)),
  ('Int16List', Int16List.fromList, (v) => v.toSigned(16)),
  ('Uint16List', Uint16List.fromList, (v) => v.toUnsigned(16)),
  ('Int32List', Int32List.fromList, (v) => v.toSigned(32)),
  ('Uint32List', Uint32List.fromList, (v) => v.toUnsigned(32)),
  ('Int64List', Int64List.fromList, (v) => v),
  ('Uint64List', Uint64List.fromList, (v) => v),
];

const _samples = [0, 1, -1, 127, 128, 255, 256, 0x8000, -0x8001, 1 << 40, -7];

void main() {
  for (final (name, make, stored) in _integers) {
    group(name, () {
      test('stores the low bits of each value, or the nearest value', () {
        expect(make(_samples), _samples.map(stored));
      });

      test('copies between ranges that overlap in either direction', () {
        final values = List.generate(100, (i) => i);
        for (final (at, from) in [(3, 0), (0, 3), (17, 1), (1, 17)]) {
          final list = make(values)..setRange(at, at + 80, make(values), from);
          final same = make(values);
          same.setRange(at, at + 80, same, from);
          expect(same, list);
        }
      });

      test('sorts any order of values', () {
        final random = Random(1);
        for (final length in [0, 1, 2, 25, 300, 5000]) {
          for (final limit in [3, 1 << 31]) {
            final values = List.generate(
              length,
              (_) => stored(random.nextInt(limit) - limit ~/ 2),
            );
            expect(make(values)..sort(), [...values]..sort());
            expect(make([...values]..sort())..sort(), [...values]..sort());
          }
        }
      });

      test('fills a range and nothing else', () {
        for (final length in [0, 5, 100, 9000]) {
          final list = make(List.filled(length + 2, 1))
            ..fillRange(1, length + 1, 7);
          expect(list, [1, ...List.filled(length, 7), 1]);
        }
      });
    });
  }

  _lists();
  _views();
  _bytes();
  _builders();
  _lanes();
}

void _lanes() {
  test('32-bit lanes round every result', () {
    final a = Float32x4(.1, 1, -2, double.nan);
    expect(a.x, Float32List.fromList([.1]).single);
    expect((a + a).x, Float32List.fromList([a.x + a.x]).single);
    final compared = a.lessThan(Float32x4.splat(1));
    expect((compared.x, compared.y, compared.w), (-1, 0, 0));
    expect(a.notEqual(a).flagW, isTrue);
    expect((-a).signMask & 7, 3);
    expect(a.shuffle(Float32x4.zyxw).x, -2);
    expect(a.shuffleMix(Float32x4.splat(7), Float32x4.yyzz).z, 7);
    expect(a.withZ(4).sqrt().z, 2);
    expect(a.clamp(Float32x4.zero(), Float32x4.splat(.5)).y, .5);
  });

  test('32-bit integers wrap around and shift by the low bits', () {
    final a = Int32x4(0x7fffffff, -1, 1 << 40, 5);
    expect(a.z, 0);
    expect((a + Int32x4.splat(1)).x, -0x80000000);
    expect((a >>> 28).y, 15);
    expect((a << 33).w, 10);
    expect((a >> -1).y, -1);
    expect(Int32x4.splat(-0x80000000).abs().x, -0x80000000);
    expect((a.signMask, a.anyTrue, a.allTrue), (2, true, false));
    final chosen = Int32x4.bool(
      true,
      false,
      true,
      false,
    ).select(Float32x4.splat(1), Float32x4.splat(2));
    expect((chosen.x, chosen.y), (1, 2));
  });

  test('lists of lanes share memory with lists of numbers', () {
    final lanes = Float32x4List(2)..[1] = Float32x4(1, 2, 3, 4);
    expect(Float32List.sublistView(lanes), [0, 0, 0, 0, 1, 2, 3, 4]);
    expect(Float64x2List.fromList([Float64x2(1, 2)]).single.y, 2);
    expect(Int32x4List(3).sublist(1), hasLength(2));
    expect((lanes + lanes)[3].w, 4);
  });
}

void _builders() {
  for (final copy in [true, false]) {
    test('BytesBuilder(copy: $copy) joins what it is given', () {
      final given = Uint8List.fromList([1, 2]);
      final builder = BytesBuilder(copy: copy)..add(given);
      given[0] = 9;
      builder
        ..addByte(0x103)
        ..add(List.filled(1000, 5));
      expect(builder.length, 1003);
      expect(builder.toBytes().take(4), [copy ? 1 : 9, 2, 3, 5]);
      expect(builder.takeBytes(), hasLength(1003));
      expect(builder.isEmpty, isTrue);
      expect(builder.takeBytes(), isEmpty);
    });
  }
}

void _lists() {
  test('a list converts elements of another list type', () {
    final wide = Int32List.fromList(_samples);
    expect(Uint8List.fromList(wide), Uint8List.fromList(_samples));
    expect(
      Uint8ClampedList.fromList(Int8List.fromList([-1, 5])),
      orderedEquals([0, 5]),
    );
  });

  test('+ keeps the type of equal lists and widens for others', () {
    expect(Uint8List.fromList([1]) + Uint8List.fromList([2]), isA<Uint8List>());
    final wide = Int8List.fromList([-1]) + Uint32List.fromList([1 << 31]);
    expect(wide, [-1, 1 << 31]);
    expect(wide, isA<TypedDataList<int>>());
    expect(Uint8List.fromList([1]) + [300], [1, 300]);
    expect(Float32List.fromList([1]) + Float64List.fromList([.1]), [1, .1]);
  });

  test('an index out of range is refused before any effect', () {
    final list = Uint8List(3);
    expect(() => list[3], throwsRangeError);
    expect(() => list[-1], throwsRangeError);
    expect(() => list[3] = 0, throwsRangeError);
    expect(() => list.setRange(1, 4, [1, 2, 3]), throwsRangeError);
    expect(() => list.setRange(0, 3, [1, 2]), throwsStateError);
    expect(() => list.setRange(0, 1, [1, 2], -1), throwsRangeError);
    expect(() => list.sublist(2, 1), throwsRangeError);
    expect(() => Uint8List(-1), throwsRangeError);
    expect(list, [0, 0, 0]);
  });

  test('the length is fixed', () {
    final list = Uint8List(1);
    expect(() => list.add(1), throwsUnsupportedError);
    expect(() => list.length = 0, throwsUnsupportedError);
    expect(list.removeLast, throwsUnsupportedError);
    expect(list.clear, throwsUnsupportedError);
  });
}

void _views() {
  test('sublist copies and views share', () {
    final list = Uint16List.fromList([1, 2, 3, 4]);
    final copy = list.sublist(1, 3);
    final view = Uint16List.sublistView(list, 1, 3);
    list[1] = 9;
    expect(copy, [2, 3]);
    expect(view, [9, 3]);
    expect(view.offsetInBytes, 2);
    expect(view.buffer, list.buffer);
    expect(Uint8List.sublistView(view, 1), [3, 0]);
    expect(Uint8List.view(list.buffer, 6), [4, 0]);
  });

  test('a view is aligned and inside its buffer', () {
    final buffer = Uint8List(7).buffer;
    expect(buffer.asUint16List(), hasLength(3));
    expect(buffer.asUint32List(4), isEmpty);
    expect(() => buffer.asUint16List(1), throwsArgumentError);
    expect(() => buffer.asUint16List(0, 4), throwsRangeError);
    expect(() => buffer.asByteData(8), throwsRangeError);
    expect(
      () => Uint16List.sublistView(Uint8List(4), 0, 3),
      throwsArgumentError,
    );
  });

  test('nothing writes through an unmodifiable view or its buffer', () {
    final list = Uint8List.fromList([1, 2]);
    final view = list.asUnmodifiableView();
    list[0] = 5;
    expect(view, [5, 2]);
    expect(() => view[0] = 1, throwsUnsupportedError);
    expect(() => view.setRange(0, 0, []), throwsUnsupportedError);
    expect(() => view.fillRange(0, 1, 3), throwsUnsupportedError);
    expect(view.sort, throwsUnsupportedError);
    expect(() => view.buffer.asInt8List()[0] = 1, throwsUnsupportedError);
    expect(
      () => ByteData.sublistView(view).setInt8(0, 1),
      throwsUnsupportedError,
    );
    expect((view.sublist(0)..[0] = 1).first, 1);
  });
}

void _bytes() {
  test('ByteData reads and writes every size in both orders', () {
    final data = ByteData(12);
    data.setUint32(1, 0x01020304);
    expect(Uint8List.sublistView(data, 1, 5), [1, 2, 3, 4]);
    expect(data.getUint32(1), 0x01020304);
    expect(data.getUint32(1, Endian.little), 0x04030201);
    expect((data..setInt16(0, -2)).getInt16(0), -2);
    expect(data.getUint16(0), 0xfffe);
    expect(
      (data..setInt32(3, -3, Endian.little)).getInt32(3),
      0xfdffffff - (1 << 32),
    );
    data.setInt64(2, 0x0102030405060708);
    expect(data.getUint8(2), 1);
    expect(data.getUint64(2, Endian.little), 0x0807060504030201);
    for (final endian in [Endian.big, Endian.little]) {
      data.setFloat32(3, 1.5, endian);
      expect(data.getFloat32(3, endian), 1.5);
      data.setFloat64(3, -.1, endian);
      expect(data.getFloat64(3, endian), -.1);
    }
    expect(() => data.getInt64(5), throwsRangeError);
    expect(() => data.setInt8(12, 0), throwsRangeError);
  });

  test('rangeEquals compares every byte of a range', () {
    final a = Uint8List.fromList(List.generate(40, (i) => i));
    final b = Uint8List.fromList([9, ...a]);
    expect(a.rangeEquals(0, 40, b, 1), isTrue);
    expect(a.rangeEquals(3, 3, b), isTrue);
    for (var i = 0; i < 40; i++) {
      final changed = b.sublist(1)..[i] = 99;
      expect(a.rangeEquals(0, 40, changed), isFalse);
    }
    expect(() => a.rangeEquals(0, 40, b, 2), throwsRangeError);
  });
}
