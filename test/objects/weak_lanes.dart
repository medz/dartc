import 'dart:typed_data';

/// Lanes in fields, which hold only their bits.
final class Holder {
  Float32x4 place = Float32x4(1, 2, 3, 4);
  Int32x4 marks = Int32x4(1, 2, 3, 4);
  Float64x2 wide = Float64x2(1, double.nan);

  List<Object> get all => [place, marks, wide];
}

@pragma('vm:never-inline')
void collect() {
  for (var i = 0; i < 200; i++) {
    List<Object?>.filled(1 << 16, null);
  }
}

void properties(Holder h) {
  final names = Expando<String>('names'), other = Expando<int>();
  names[h.place] = 'place';
  names[h.marks] = 'marks';
  names[h.wide] = 'wide';
  names[h] = 'holder';
  collect();
  print([for (final v in h.all) names[v], names[h]]);
  print([for (final v in h.all) other[v]]);
  names[h.marks] = 'other marks';
  names[h.wide] = null;
  other[h.wide] = null;
  print([for (final v in h.all) names[v]]);
  h.place += h.place;
  print([names[h.place], names[Float32x4(1, 2, 3, 4)]]);
}

/// Keys in a table that grows and drops what was removed.
void many() {
  final squares = Expando<int>();
  var sum = 0;
  for (var round = 0; round < 3; round++) {
    for (var i = 0; i < 1000; i++) {
      squares[Int32x4(i, round, 0, 0)] = i * i;
      squares[Float64x2(i / 1, 0)] = i.isEven ? null : i;
      if (i % 250 == 0) collect();
    }
  }
  for (var i = 0; i < 1000; i++) {
    for (var round = 0; round < 3; round++) {
      if (squares[Int32x4(i, round, 0, 0)] == i * i) sum++;
    }
    if (squares[Float64x2(i / 1, 0)] == (i.isEven ? null : i)) sum++;
  }
  print(sum);
}

void references(Holder h) {
  final place = WeakReference(h.place);
  final marks = WeakReference<Object>(h.marks);
  final wide = WeakReference(h.wide);
  final WeakReference<Object> wider = place;
  collect();
  print([place.target, marks.target, wide.target]);
  print([marks.target == h.marks, wider.target == h.place]);
  print(wider is WeakReference<Float32x4>);
}

Future<void> finalizers(Holder h) async {
  final called = <String>[];
  final finalizer = Finalizer(called.add);
  finalizer.attach(h.place, 'place', detach: h.marks);
  finalizer.attach(h.wide, 'wide');
  // Lanes as the key of what does die.
  finalizer.attach(Holder(), 'detached', detach: h.marks);
  finalizer.attach(Holder(), 'also detached', detach: h.marks);
  finalizer.detach(h.marks);
  finalizer.detach(h.place);
  collect();
  await Future<void>.delayed(const Duration(milliseconds: 10));
  print(called);
  // The key has to be one whatever the value is.
  for (final value in [h, h.place]) {
    try {
      finalizer.attach(value, 'value', detach: 1);
    } on ArgumentError catch (e) {
      print(e.message);
    }
  }
}

Future<void> main() async {
  final h = Holder();
  properties(h);
  many();
  references(h);
  await finalizers(h);
}
