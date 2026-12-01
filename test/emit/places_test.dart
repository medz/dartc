import 'dart:convert';
import 'dart:math';

import 'package:dartc_compiler/heap.dart' show machine;
import 'package:dartc_compiler/lir.dart' show LirPlace;
import 'package:dartc_compiler/src/emit/places.dart';
import 'package:dartc_compiler/src/heap/places.dart';
import 'package:test/test.dart';

import '../heap/simulated.dart';

void main() {
  test('return addresses recover all inlined source frames', () {
    final random = Random(109),
        calls = <(int, LirPlace)>[],
        sites = <LirPlace>[];
    var offset = 0;
    for (var i = 0; i < 300; i++) {
      final place = LirPlace(
        'f${i % 23}λ',
        'file:///a${i % 5}.dart',
        i % 7 == 0 ? 0xfffff : random.nextInt(2000),
        i % 4 == 0 ? null : sites[random.nextInt(sites.length)],
      );
      sites.add(place);
      offset += i % 31 == 0 ? 4096 : 2;
      calls.add((offset, i % 11 == 0 ? sites.first : place));
    }
    final (firstOffset, firstPlace) = calls.first;
    final copy = LirPlace(firstPlace.function, firstPlace.uri, firstPlace.line);
    calls.add((offset + 2, copy));
    calls.shuffle(random);
    final data = encodePlaces(calls), memory = SimulatedMachine();
    machine = memory;
    final base = memory.mapMemory(data.length);
    for (final (i, byte) in data.indexed) {
      memory.store8(base + i, byte);
    }
    final table = SourcePlaces(base);
    expect(table.find(offset + 2), table.find(firstOffset));
    String text(int at) => utf8.decode([
      for (var i = 0; i < memory.load32(at); i++) memory.load8(at + 4 + i),
    ]);
    for (final (offset, first) in calls) {
      expect(table.find(offset - 1), 0);
      var number = table.find(offset);
      for (LirPlace? place = first; place != null; place = place.outer) {
        expect(number, isPositive);
        final frame = table.frame(number);
        expect(text(table.function(frame)), place.function);
        expect(text(table.file(frame)), place.uri);
        expect((frame >> 20) & 0xfffff, place.line);
        number = frame >> 40;
      }
      expect(number, 0);
    }
    expect(table.find(-1), 0);
    expect(table.find(offset + 4096), 0);
  });
}
