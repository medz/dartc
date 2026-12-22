// The declarations of `dart:ffi` say what each call gives. C gives the results
// of its own functions.
import 'dart:ffi';
import 'dart:typed_data';

final class Quotient extends Struct {
  @Long()
  external int quotient;
  @Long()
  external int remainder;
}

final class Point extends Struct {
  @Double()
  external double x;
  @Float()
  external double y;
}

final class Mixed extends Union {
  @Uint32()
  external int bits;
  @Float()
  external double number;
  @Bool()
  external bool isSet;
}

final class Shape extends Struct {
  @Int8()
  external int kind;
  external Point center;
  external Mixed mixed;
  @Array(2, 3)
  external Array<Array<Int16>> grid;
  external Pointer<Shape> next;
}

@Native<Quotient Function(Long, Long)>(symbol: 'ldiv')
external Quotient divide(int a, int b);

@Native<Size Function(Pointer<Uint8>)>(isLeaf: true)
external int strlen(Pointer<Uint8> text);

@Native<
  Int Function(Pointer<Uint8>, Size, Pointer<Uint8>, VarArgs<(Int, Double)>)
>(isLeaf: true)
external int snprintf(
  Pointer<Uint8> out,
  int size,
  Pointer<Uint8> format,
  int number,
  double fraction,
);

final process = DynamicLibrary.process();
final malloc = process
    .lookupFunction<Pointer<Void> Function(Size), Pointer<Void> Function(int)>(
      'malloc',
    );
final free = process.lookup<NativeFinalizerFunction>('free');

class Owner(final Pointer<Void> memory) implements Finalizable {
  static final _finalizer = NativeFinalizer(free);
  this {
    _finalizer.attach(this, memory, detach: this, externalSize: 64);
  }

  void close() {
    _finalizer.detach(this);
    free.asFunction<void Function(Pointer<Void>)>()(memory);
  }
}

int apply(int Function(int) f, int value) => f(value);

T first<T extends NativeType>(T Function() read) => read();

String text(Uint8List bytes) =>
    String.fromCharCodes(bytes.takeWhile((byte) => byte != 0));

void structs() {
  final result = divide(-17, 5);
  print('${result.quotient} ${result.remainder}');
  final read = first(() => divide(100, 7));
  print(read.quotient + read.remainder);

  final shape = malloc(2 * sizeOf<Shape>()).cast<Shape>();
  shape[1].kind = -3;
  shape.ref
    ..kind = 200
    ..center.x = 1.5
    ..center.y = 0.1
    ..mixed.number = 1
    ..next = shape + 1;
  print('${shape.ref.kind} ${shape.ref.center.x} ${shape.ref.center.y}');
  print(shape.ref.mixed.bits.toRadixString(16));
  print(shape.ref.mixed.isSet);
  print(shape.ref.next.ref.kind);
  shape.ref.grid[1][2] = 70000;
  print(shape.ref.grid[1][2]);
  try {
    shape.ref.grid[2];
  } on RangeError {
    print('no such row');
  }
  final point = Struct.create<Point>()..x = 8;
  shape.ref.center = point;
  point.x = 9;
  print(shape.ref.center.x);
  print(sizeOf<Shape>());
  free.asFunction<void Function(Pointer<Void>)>()(shape.cast());
}

void main() {
  final abs = process.lookupFunction<Int Function(Int), int Function(int)>(
    'abs',
    isLeaf: true,
  );
  print(apply(abs, -3));
  final negate = [abs, (int n) => -n];
  print([for (final f in negate) f(-7)]);
  print(abs is int Function(int));
  structs();

  final format = Uint8List.fromList('%d %.2f\u0000'.codeUnits);
  final out = Uint8List(32);
  print(snprintf(out.address, out.length, format.address, 42, 2.5));
  print(text(out));
  print(strlen(out.address));

  final memory = malloc(16).cast<Uint32>();
  memory[0] = 1;
  (memory + 1).value = 0xffffffff;
  print(memory.asTypedList(2));
  print(memory.cast<Int64>().value == 0xffffffff00000001 - (1 << 64));
  print(memory == Pointer<Uint32>.fromAddress(memory.address));
  print(nullptr == Pointer<Void>.fromAddress(0));
  final list = memory.asTypedList(4, finalizer: free);
  print(list.length);
  for (var i = 0; i < 1000; i++) {
    final owner = Owner(malloc(64));
    if (i.isEven) owner.close();
  }
  print(process.providesSymbol('surely_no_such_function'));
  print(process.providesSymbol('abs\u0000more'));
  try {
    process.lookup('surely_no_such_function');
  } on ArgumentError {
    print('not found');
  }

  final other = DynamicLibrary.process();
  final alias = other..close();
  try {
    alias.lookup('abs');
  } on StateError {
    print(process.providesSymbol('abs'));
  }
}
