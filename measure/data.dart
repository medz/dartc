// Written by make.py.
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

final class Thing(final int number);
final class Other(super.number) extends Thing;

var sink = 0;
final only = <String>[];

/// Nanoseconds for each of [units], the best of several samples.
void measure(String name, int units, void Function() run) {
  if (only.isNotEmpty && !only.every(name.contains)) return;
  var rounds = 1;
  final watch = Stopwatch();
  for (;;) {
    watch..reset()..start();
    for (var i = 0; i < rounds; i++) run();
    if (watch.elapsedMicroseconds > 1500 || rounds > 1 << 24) break;
    rounds *= 2;
  }
  var best = watch.elapsedMicroseconds;
  for (var sample = 0; sample < 6; sample++) {
    watch..reset()..start();
    for (var i = 0; i < rounds; i++) run();
    if (watch.elapsedMicroseconds < best) best = watch.elapsedMicroseconds;
  }
  print('$name ${(best * 1000 / (rounds * units)).toStringAsFixed(3)}');
}

var seed = 12345;
int next() => seed = (seed * 1103515245 + 12345) & 0x7fffffff;

void uint8lists(int n) {
  final list = Uint8List(n), other = Uint8List(n), plain = <int>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113); plain.add(list[i]); }
  final List<int> plainly = n < 0 ? plain : list;
  final Iterable<int> iterable = n < 0 ? plain.toSet() : list;
  measure('Uint8List $n new', n, () { sink += Uint8List(n).length; });
  measure('Uint8List $n fromList', n, () { sink += Uint8List.fromList(plain).length; });
  measure('Uint8List $n fromList typed', n, () { sink += Uint8List.fromList(list).length; });
  measure('Uint8List $n read', n, () { var s = 0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Uint8List $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7; });
  measure('Uint8List $n for in', n, () { var s = 0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Uint8List $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Uint8List $n setRange', n, () { other.setRange(1, n, list); });
  measure('Uint8List $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Uint8List $n setAll', n, () { other.setAll(0, list); });
  measure('Uint8List $n fillRange', n, () { other.fillRange(0, n, 7); });
  measure('Uint8List $n view read', n, () { final v = Uint8List.sublistView(list, 1); var s = 0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Uint8List $n toList', n, () { sink += list.toList().length; });
  measure('Uint8List $n List.of', n, () { sink += List.of(list).length; });
  measure('Uint8List $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Uint8List $n indexOf', n, () { sink += list.indexOf(200); });
  measure('Uint8List $n contains', n, () { if (list.contains(200)) sink++; });
  measure('Uint8List $n fold', n, () { sink += list.fold(0, (a, b) => a + b).toInt() & 1; });
  measure('Uint8List $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Uint8List $n forEach', n, () { var s = 0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Uint8List $n any', n, () { if (list.any((x) => x == 200)) sink++; });
  measure('Uint8List $n reversed', n, () { var s = 0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Uint8List $n through List', n, () { var s = 0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Uint8List $n through Iterable', n, () { var s = 0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void uint16lists(int n) {
  final list = Uint16List(n), other = Uint16List(n), plain = <int>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113); plain.add(list[i]); }
  final List<int> plainly = n < 0 ? plain : list;
  final Iterable<int> iterable = n < 0 ? plain.toSet() : list;
  measure('Uint16List $n new', n, () { sink += Uint16List(n).length; });
  measure('Uint16List $n fromList', n, () { sink += Uint16List.fromList(plain).length; });
  measure('Uint16List $n fromList typed', n, () { sink += Uint16List.fromList(list).length; });
  measure('Uint16List $n read', n, () { var s = 0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Uint16List $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7; });
  measure('Uint16List $n for in', n, () { var s = 0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Uint16List $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Uint16List $n setRange', n, () { other.setRange(1, n, list); });
  measure('Uint16List $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Uint16List $n setAll', n, () { other.setAll(0, list); });
  measure('Uint16List $n fillRange', n, () { other.fillRange(0, n, 7); });
  measure('Uint16List $n view read', n, () { final v = Uint16List.sublistView(list, 1); var s = 0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Uint16List $n toList', n, () { sink += list.toList().length; });
  measure('Uint16List $n List.of', n, () { sink += List.of(list).length; });
  measure('Uint16List $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Uint16List $n indexOf', n, () { sink += list.indexOf(200); });
  measure('Uint16List $n contains', n, () { if (list.contains(200)) sink++; });
  measure('Uint16List $n fold', n, () { sink += list.fold(0, (a, b) => a + b).toInt() & 1; });
  measure('Uint16List $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Uint16List $n forEach', n, () { var s = 0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Uint16List $n any', n, () { if (list.any((x) => x == 200)) sink++; });
  measure('Uint16List $n reversed', n, () { var s = 0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Uint16List $n through List', n, () { var s = 0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Uint16List $n through Iterable', n, () { var s = 0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void int32lists(int n) {
  final list = Int32List(n), other = Int32List(n), plain = <int>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113); plain.add(list[i]); }
  final List<int> plainly = n < 0 ? plain : list;
  final Iterable<int> iterable = n < 0 ? plain.toSet() : list;
  measure('Int32List $n new', n, () { sink += Int32List(n).length; });
  measure('Int32List $n fromList', n, () { sink += Int32List.fromList(plain).length; });
  measure('Int32List $n fromList typed', n, () { sink += Int32List.fromList(list).length; });
  measure('Int32List $n read', n, () { var s = 0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Int32List $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7; });
  measure('Int32List $n for in', n, () { var s = 0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Int32List $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Int32List $n setRange', n, () { other.setRange(1, n, list); });
  measure('Int32List $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Int32List $n setAll', n, () { other.setAll(0, list); });
  measure('Int32List $n fillRange', n, () { other.fillRange(0, n, 7); });
  measure('Int32List $n view read', n, () { final v = Int32List.sublistView(list, 1); var s = 0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Int32List $n toList', n, () { sink += list.toList().length; });
  measure('Int32List $n List.of', n, () { sink += List.of(list).length; });
  measure('Int32List $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Int32List $n indexOf', n, () { sink += list.indexOf(200); });
  measure('Int32List $n contains', n, () { if (list.contains(200)) sink++; });
  measure('Int32List $n fold', n, () { sink += list.fold(0, (a, b) => a + b).toInt() & 1; });
  measure('Int32List $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Int32List $n forEach', n, () { var s = 0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Int32List $n any', n, () { if (list.any((x) => x == 200)) sink++; });
  measure('Int32List $n reversed', n, () { var s = 0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Int32List $n through List', n, () { var s = 0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Int32List $n through Iterable', n, () { var s = 0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void uint32lists(int n) {
  final list = Uint32List(n), other = Uint32List(n), plain = <int>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113); plain.add(list[i]); }
  final List<int> plainly = n < 0 ? plain : list;
  final Iterable<int> iterable = n < 0 ? plain.toSet() : list;
  measure('Uint32List $n new', n, () { sink += Uint32List(n).length; });
  measure('Uint32List $n fromList', n, () { sink += Uint32List.fromList(plain).length; });
  measure('Uint32List $n fromList typed', n, () { sink += Uint32List.fromList(list).length; });
  measure('Uint32List $n read', n, () { var s = 0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Uint32List $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7; });
  measure('Uint32List $n for in', n, () { var s = 0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Uint32List $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Uint32List $n setRange', n, () { other.setRange(1, n, list); });
  measure('Uint32List $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Uint32List $n setAll', n, () { other.setAll(0, list); });
  measure('Uint32List $n fillRange', n, () { other.fillRange(0, n, 7); });
  measure('Uint32List $n view read', n, () { final v = Uint32List.sublistView(list, 1); var s = 0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Uint32List $n toList', n, () { sink += list.toList().length; });
  measure('Uint32List $n List.of', n, () { sink += List.of(list).length; });
  measure('Uint32List $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Uint32List $n indexOf', n, () { sink += list.indexOf(200); });
  measure('Uint32List $n contains', n, () { if (list.contains(200)) sink++; });
  measure('Uint32List $n fold', n, () { sink += list.fold(0, (a, b) => a + b).toInt() & 1; });
  measure('Uint32List $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Uint32List $n forEach', n, () { var s = 0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Uint32List $n any', n, () { if (list.any((x) => x == 200)) sink++; });
  measure('Uint32List $n reversed', n, () { var s = 0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Uint32List $n through List', n, () { var s = 0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Uint32List $n through Iterable', n, () { var s = 0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void int64lists(int n) {
  final list = Int64List(n), other = Int64List(n), plain = <int>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113); plain.add(list[i]); }
  final List<int> plainly = n < 0 ? plain : list;
  final Iterable<int> iterable = n < 0 ? plain.toSet() : list;
  measure('Int64List $n new', n, () { sink += Int64List(n).length; });
  measure('Int64List $n fromList', n, () { sink += Int64List.fromList(plain).length; });
  measure('Int64List $n fromList typed', n, () { sink += Int64List.fromList(list).length; });
  measure('Int64List $n read', n, () { var s = 0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Int64List $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7; });
  measure('Int64List $n for in', n, () { var s = 0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Int64List $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Int64List $n setRange', n, () { other.setRange(1, n, list); });
  measure('Int64List $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Int64List $n setAll', n, () { other.setAll(0, list); });
  measure('Int64List $n fillRange', n, () { other.fillRange(0, n, 7); });
  measure('Int64List $n view read', n, () { final v = Int64List.sublistView(list, 1); var s = 0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Int64List $n toList', n, () { sink += list.toList().length; });
  measure('Int64List $n List.of', n, () { sink += List.of(list).length; });
  measure('Int64List $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Int64List $n indexOf', n, () { sink += list.indexOf(200); });
  measure('Int64List $n contains', n, () { if (list.contains(200)) sink++; });
  measure('Int64List $n fold', n, () { sink += list.fold(0, (a, b) => a + b).toInt() & 1; });
  measure('Int64List $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Int64List $n forEach', n, () { var s = 0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Int64List $n any', n, () { if (list.any((x) => x == 200)) sink++; });
  measure('Int64List $n reversed', n, () { var s = 0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Int64List $n through List', n, () { var s = 0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Int64List $n through Iterable', n, () { var s = 0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void float32lists(int n) {
  final list = Float32List(n), other = Float32List(n), plain = <double>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113) + 0.5; plain.add(list[i]); }
  final List<double> plainly = n < 0 ? plain : list;
  final Iterable<double> iterable = n < 0 ? plain.toSet() : list;
  measure('Float32List $n new', n, () { sink += Float32List(n).length; });
  measure('Float32List $n fromList', n, () { sink += Float32List.fromList(plain).length; });
  measure('Float32List $n fromList typed', n, () { sink += Float32List.fromList(list).length; });
  measure('Float32List $n read', n, () { var s = 0.0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Float32List $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7.5; });
  measure('Float32List $n for in', n, () { var s = 0.0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Float32List $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Float32List $n setRange', n, () { other.setRange(1, n, list); });
  measure('Float32List $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Float32List $n setAll', n, () { other.setAll(0, list); });
  measure('Float32List $n fillRange', n, () { other.fillRange(0, n, 7.5); });
  measure('Float32List $n view read', n, () { final v = Float32List.sublistView(list, 1); var s = 0.0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Float32List $n toList', n, () { sink += list.toList().length; });
  measure('Float32List $n List.of', n, () { sink += List.of(list).length; });
  measure('Float32List $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Float32List $n indexOf', n, () { sink += list.indexOf(200.5); });
  measure('Float32List $n contains', n, () { if (list.contains(200.5)) sink++; });
  measure('Float32List $n fold', n, () { sink += list.fold(0.0, (a, b) => a + b).toInt() & 1; });
  measure('Float32List $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Float32List $n forEach', n, () { var s = 0.0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Float32List $n any', n, () { if (list.any((x) => x == 200.5)) sink++; });
  measure('Float32List $n reversed', n, () { var s = 0.0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Float32List $n through List', n, () { var s = 0.0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Float32List $n through Iterable', n, () { var s = 0.0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void float64lists(int n) {
  final list = Float64List(n), other = Float64List(n), plain = <double>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113) + 0.5; plain.add(list[i]); }
  final List<double> plainly = n < 0 ? plain : list;
  final Iterable<double> iterable = n < 0 ? plain.toSet() : list;
  measure('Float64List $n new', n, () { sink += Float64List(n).length; });
  measure('Float64List $n fromList', n, () { sink += Float64List.fromList(plain).length; });
  measure('Float64List $n fromList typed', n, () { sink += Float64List.fromList(list).length; });
  measure('Float64List $n read', n, () { var s = 0.0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Float64List $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7.5; });
  measure('Float64List $n for in', n, () { var s = 0.0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Float64List $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Float64List $n setRange', n, () { other.setRange(1, n, list); });
  measure('Float64List $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Float64List $n setAll', n, () { other.setAll(0, list); });
  measure('Float64List $n fillRange', n, () { other.fillRange(0, n, 7.5); });
  measure('Float64List $n view read', n, () { final v = Float64List.sublistView(list, 1); var s = 0.0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Float64List $n toList', n, () { sink += list.toList().length; });
  measure('Float64List $n List.of', n, () { sink += List.of(list).length; });
  measure('Float64List $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Float64List $n indexOf', n, () { sink += list.indexOf(200.5); });
  measure('Float64List $n contains', n, () { if (list.contains(200.5)) sink++; });
  measure('Float64List $n fold', n, () { sink += list.fold(0.0, (a, b) => a + b).toInt() & 1; });
  measure('Float64List $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Float64List $n forEach', n, () { var s = 0.0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Float64List $n any', n, () { if (list.any((x) => x == 200.5)) sink++; });
  measure('Float64List $n reversed', n, () { var s = 0.0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Float64List $n through List', n, () { var s = 0.0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Float64List $n through Iterable', n, () { var s = 0.0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void uint8clampedlists(int n) {
  final list = Uint8ClampedList(n), other = Uint8ClampedList(n), plain = <int>[];
  for (var i = 0; i < n; i++) { list[i] = ((i * 7919) % 113); plain.add(list[i]); }
  final List<int> plainly = n < 0 ? plain : list;
  final Iterable<int> iterable = n < 0 ? plain.toSet() : list;
  measure('Uint8ClampedList $n new', n, () { sink += Uint8ClampedList(n).length; });
  measure('Uint8ClampedList $n fromList', n, () { sink += Uint8ClampedList.fromList(plain).length; });
  measure('Uint8ClampedList $n fromList typed', n, () { sink += Uint8ClampedList.fromList(list).length; });
  measure('Uint8ClampedList $n read', n, () { var s = 0; for (var i = 0; i < n; i++) s += list[i]; sink += s.toInt() & 1; });
  measure('Uint8ClampedList $n write', n, () { for (var i = 0; i < n; i++) other[i] = 7; });
  measure('Uint8ClampedList $n for in', n, () { var s = 0; for (final x in list) s += x; sink += s.toInt() & 1; });
  measure('Uint8ClampedList $n sublist', n, () { sink += list.sublist(1).length; });
  measure('Uint8ClampedList $n setRange', n, () { other.setRange(1, n, list); });
  measure('Uint8ClampedList $n setRange plain', n, () { other.setRange(0, n, plain); });
  measure('Uint8ClampedList $n setAll', n, () { other.setAll(0, list); });
  measure('Uint8ClampedList $n fillRange', n, () { other.fillRange(0, n, 7); });
  measure('Uint8ClampedList $n view read', n, () { final v = Uint8ClampedList.sublistView(list, 1); var s = 0; for (var i = 0; i < v.length; i++) s += v[i]; sink += s.toInt() & 1; });
  measure('Uint8ClampedList $n toList', n, () { sink += list.toList().length; });
  measure('Uint8ClampedList $n List.of', n, () { sink += List.of(list).length; });
  measure('Uint8ClampedList $n sort', n, () { other.setAll(0, list); other.sort(); });
  measure('Uint8ClampedList $n indexOf', n, () { sink += list.indexOf(200); });
  measure('Uint8ClampedList $n contains', n, () { if (list.contains(200)) sink++; });
  measure('Uint8ClampedList $n fold', n, () { sink += list.fold(0, (a, b) => a + b).toInt() & 1; });
  measure('Uint8ClampedList $n map toList', n, () { sink += list.map((x) => x + 1).toList().length; });
  measure('Uint8ClampedList $n forEach', n, () { var s = 0; list.forEach((x) => s += x); sink += s.toInt() & 1; });
  measure('Uint8ClampedList $n any', n, () { if (list.any((x) => x == 200)) sink++; });
  measure('Uint8ClampedList $n reversed', n, () { var s = 0; for (final x in list.reversed) s += x; sink += s.toInt() & 1; });
  measure('Uint8ClampedList $n through List', n, () { var s = 0; for (var i = 0; i < n; i++) s += plainly[i]; sink += s.toInt() & 1; });
  measure('Uint8ClampedList $n through Iterable', n, () { var s = 0; for (final x in iterable) s += x; sink += s.toInt() & 1; });
}

void converts(int n) {
  final ascii1 = ('name, other text value: ' * (n ~/ 24 + 1)).substring(0, n), wide1 = ('编译器 code, 性能 test ' * (n ~/ 17 + 1)).substring(0, n);
  final ascii8 = utf8.encode(ascii1), wide8 = utf8.encode(wide1), coded = base64.encode(ascii8);
  final lines = ('name, other text value\n' * (n ~/ 23 + 1)).substring(0, n), html = ('<a href="x">text & more</a>' * (n ~/ 27 + 1)).substring(0, n);
  final ints = [for (var i = 0; i < n; i++) next() % 100000], doubles = [for (var i = 0; i < n; i++) (next() % 100000) / 8];
  final maps = [for (var i = 0; i < n; i++) {'id': i, 'name': 'name$i', 'ok': i.isEven, 'part': [i, null, 1.5]}];
  final jText = jsonEncode(ascii1), jInts = jsonEncode(ints), jDoubles = jsonEncode(doubles), jMaps = jsonEncode(maps), jBytes = utf8.encode(jMaps);
  const indent = JsonEncoder.withIndent('  ');
  final toBytes = JsonUtf8Encoder(), fromBytes = utf8.decoder.fuse(json.decoder);
  final bytes = ByteData.sublistView(ascii8), bytes2 = ByteData(n);
  measure('$n utf8.encode ascii', n, () { sink += utf8.encode(ascii1).length; });
  measure('$n utf8.encode wide', n, () { sink += utf8.encode(wide1).length; });
  measure('$n utf8.decode ascii', n, () { sink += utf8.decode(ascii8).length; });
  measure('$n utf8.decode wide', n, () { sink += utf8.decode(wide8).length; });
  measure('$n utf8.decode malformed', n, () { sink += utf8.decode(ascii8, allowMalformed: true).length; });
  measure('$n utf8 chunked decode', n, () { final o = StringBuffer(); final c = utf8.decoder.startChunkedConversion(StringConversionSink.fromStringSink(o)); c.add(wide8); c.close(); sink += o.length; });
  measure('$n latin1.encode', n, () { sink += latin1.encode(ascii1).length; });
  measure('$n latin1.decode', n, () { sink += latin1.decode(ascii8).length; });
  measure('$n ascii.encode', n, () { sink += ascii.encode(ascii1).length; });
  measure('$n ascii.decode', n, () { sink += ascii.decode(ascii8).length; });
  measure('$n base64.encode', n, () { sink += base64.encode(ascii8).length; });
  measure('$n base64Url.encode', n, () { sink += base64Url.encode(ascii8).length; });
  measure('$n base64.decode', n, () { sink += base64.decode(coded).length; });
  measure('$n LineSplitter', n, () { sink += const LineSplitter().convert(lines).length; });
  measure('$n LineSplitter split', n, () { var s = 0; for (final l in LineSplitter.split(lines)) s += l.length; sink += s; });
  measure('$n htmlEscape', n, () { sink += htmlEscape.convert(html).length; });
  measure('$n htmlEscape none', n, () { sink += htmlEscape.convert(ascii1).length; });
  measure('$n jsonEncode text', n, () { sink += jsonEncode(ascii1).length; });
  measure('$n jsonEncode wide', n, () { sink += jsonEncode(wide1).length; });
  measure('$n jsonEncode ints', n, () { sink += jsonEncode(ints).length; });
  measure('$n jsonEncode doubles', n, () { sink += jsonEncode(doubles).length; });
  measure('$n jsonEncode maps', n, () { sink += jsonEncode(maps).length; });
  measure('$n jsonEncode indent', n, () { sink += indent.convert(maps).length; });
  measure('$n jsonEncode utf8', n, () { sink += toBytes.convert(maps).length; });
  measure('$n jsonDecode text', n, () { sink += (jsonDecode(jText) as String).length; });
  measure('$n jsonDecode ints', n, () { sink += (jsonDecode(jInts) as List).length; });
  measure('$n jsonDecode doubles', n, () { sink += (jsonDecode(jDoubles) as List).length; });
  measure('$n jsonDecode maps', n, () { sink += (jsonDecode(jMaps) as List).length; });
  measure('$n jsonDecode utf8', n, () { sink += (fromBytes.convert(jBytes) as List).length; });
  measure('$n ByteData getUint8', n, () { var s = 0; for (var i = 0; i < n; i++) s += bytes.getUint8(i); sink += s; });
  measure('$n ByteData getUint32', n, () { var s = 0; for (var i = 0; i + 4 <= n; i += 4) s += bytes.getUint32(i); sink += s; });
  measure('$n ByteData getInt64 little', n, () { var s = 0; for (var i = 0; i + 8 <= n; i += 8) s += bytes.getInt64(i, Endian.little); sink += s; });
  measure('$n ByteData getFloat64', n, () { var s = 0.0; for (var i = 0; i + 8 <= n; i += 8) s += bytes.getFloat64(i); sink += s > 1 ? 1 : 0; });
  measure('$n ByteData setUint16', n, () { for (var i = 0; i + 2 <= n; i += 2) bytes2.setUint16(i, i); });
  measure('$n ByteData setFloat32', n, () { for (var i = 0; i + 4 <= n; i += 4) bytes2.setFloat32(i, 1.5, Endian.little); });
  measure('$n BytesBuilder add', n, () { final o = BytesBuilder(); for (var i = 0; i < 8; i++) o.add(ascii8); sink += o.takeBytes().length; });
  measure('$n BytesBuilder addByte', n, () { final o = BytesBuilder(); for (var i = 0; i < n; i++) o.addByte(i); sink += o.takeBytes().length; });
  measure('$n asUint8List view', 1, () { sink += Uint8List.view(ascii8.buffer, 1, 4).length; });
}

void main(List<String> arguments) {
  only.addAll(arguments);
  for (final n in [16, 4096]) uint8lists(n);
  for (final n in [16, 4096]) uint16lists(n);
  for (final n in [16, 4096]) int32lists(n);
  for (final n in [16, 4096]) uint32lists(n);
  for (final n in [16, 4096]) int64lists(n);
  for (final n in [16, 4096]) float32lists(n);
  for (final n in [16, 4096]) float64lists(n);
  for (final n in [16, 4096]) uint8clampedlists(n);
  for (final n in [16, 4096]) converts(n);
  if (sink == 42) print(sink);
}
