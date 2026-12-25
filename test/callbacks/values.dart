// What C passes to a function of the program and gets from it has the types
// that the declarations of `dart:ffi` name. A function that throws gives C the
// exceptional value, or zero where none can be given.
import 'dart:ffi';

final class Reading extends Struct {
  @Double()
  external double value;
  @Float()
  external double weight;
  @Int8()
  external int kind;
}

final class Wide extends Struct {
  @Array(5)
  external Array<Int64> parts;
}

typedef Step = Double Function(Double, Float);
typedef Test = Bool Function(Uint8);
typedef Change = Reading Function(Reading, Int16);
typedef Make = Wide Function(Wide);
typedef Order = Int Function(Pointer<Int32>, Pointer<Int32>);
typedef Report = Void Function(Reading, Bool, Wide, Float);

final host = DynamicLibrary.open('./host');

final fold = host
    .lookupFunction<
      Double Function(Pointer<NativeFunction<Step>>, Int),
      double Function(Pointer<NativeFunction<Step>>, int)
    >('fold');
final count = host
    .lookupFunction<
      Int Function(Pointer<NativeFunction<Test>>, Int, Int),
      int Function(Pointer<NativeFunction<Test>>, int, int)
    >('count');
final adjust = host
    .lookupFunction<
      Reading Function(Pointer<NativeFunction<Change>>),
      Reading Function(Pointer<NativeFunction<Change>>)
    >('adjust');
final total = host
    .lookupFunction<
      Int64 Function(Pointer<NativeFunction<Make>>),
      int Function(Pointer<NativeFunction<Make>>)
    >('total');

@Native<
  Void Function(Pointer<Int32>, Size, Size, Pointer<NativeFunction<Order>>)
>(symbol: 'qsort')
external void sort(
  Pointer<Int32> base,
  int length,
  int size,
  Pointer<NativeFunction<Order>> order,
);

@Native<Pointer<Void> Function(Size)>()
external Pointer<Void> malloc(int size);

int descending(Pointer<Int32> a, Pointer<Int32> b) => b.value - a.value;

abstract final class Tests {
  static bool isOdd(int n) => n.isOdd;
}

/// Uses [test] and ends it before the next.
int tested(NativeCallable<Test> test, int from, int to) {
  final n = count(test.nativeFunction, from, to);
  test.close();
  return n;
}

String text(Reading r) => '${r.value} ${r.weight} ${r.kind}';

void direct() {
  final numbers = malloc(20).cast<Int32>();
  final list = numbers.asTypedList(5)..setAll(0, [3, -1, 4, 1, 5]);
  sort(numbers, 5, 4, Pointer.fromFunction<Order>(descending, 0));
  print(list);
  print(count(Pointer.fromFunction<Test>(Tests.isOdd, false), 250, 260));
  // C calls one function as three types, with 400 for each.
  print([
    for (final entry in [
      Pointer.fromFunction<Int64 Function(Int8)>(same, 0),
      Pointer.fromFunction<Int64 Function(Uint8)>(same, 0),
      Pointer.fromFunction<Int64 Function(Int64)>(same, 0),
    ])
      entry
          .cast<NativeFunction<Int64 Function(Int64)>>()
          .asFunction<int Function(int)>()(numbers[0] * 80),
  ]);
}

int same(int n) => n;

void closures() {
  final scale = [0.5, 2.0];
  final step = NativeCallable<Step>.isolateLocal((double sum, double next) {
    if (next == 3) throw 'three';
    return sum * scale[0] + next * scale[1];
  }, exceptionalReturn: -8.5);
  print(fold(step.nativeFunction, 3));
  print(fold(step.nativeFunction, 5));
  step.close();
  // Each has a function of its own, more than one page of them.
  final open = [
    for (var i = 0; i < 200; i++)
      NativeCallable<Test>.isolateLocal(
        (int n) => n == i ? throw i : n < i,
        exceptionalReturn: true,
      ),
  ];
  var sum = 0;
  for (final test in open.reversed) {
    sum += tested(test, 0, 256);
  }
  print(sum);
}

void compounds() {
  final change = NativeCallable<Change>.isolateLocal((Reading r, int by) {
    print(text(r));
    if (r.kind == 0) throw r;
    r
      ..value *= by
      ..weight += by
      ..kind = 0;
    return r;
  });
  print(text(adjust(change.nativeFunction)));
  change.close();
  final make = NativeCallable<Make>.isolateLocal((Wide w) {
    for (var i = 0; i < 5; i++) {
      w.parts[i] *= 10;
    }
    return w;
  });
  print(total(make.nativeFunction));
  make.close();
  final fails = NativeCallable<Make>.isolateLocal(
    (Wide w) => w.parts[0] == 1 ? throw w : w,
  );
  print(total(fails.nativeFunction));
  fails.close();
}

void sent() {
  var values = 0.0, kinds = 0, thirds = 0, parts = 0, last = -1;
  late final NativeCallable<Report> listener;
  listener = NativeCallable<Report>.listener((
    Reading r,
    bool third,
    Wide w,
    double rate,
  ) {
    if (r.value != last + 1) print('${r.value} after $last');
    last = r.value.toInt();
    values += r.value * r.weight * rate;
    kinds += r.kind;
    if (third) thirds++;
    for (var i = 0; i < 5; i++) {
      parts += w.parts[i];
    }
    if (last < 2999) return;
    listener.close();
    print('$values $kinds $thirds $parts');
  });
  host.lookupFunction<
    Void Function(Pointer<NativeFunction<Report>>),
    void Function(Pointer<NativeFunction<Report>>)
  >('reports')(listener.nativeFunction);
}

void main() {
  direct();
  closures();
  compounds();
  sent();
}
