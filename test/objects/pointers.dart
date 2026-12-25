// The declarations of `dart:ffi` say how each kind of pointer and array reads
// and writes memory, and what has an address.
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

@AbiSpecificIntegerMapping({
  Abi.linuxArm64: Int64(),
  Abi.linuxX64: Int64(),
  Abi.macosArm64: Int64(),
  Abi.macosX64: Int64(),
  Abi.windowsArm64: Int32(),
  Abi.windowsX64: Int32(),
})
final class const Word() extends AbiSpecificInteger;

final class Pair extends Struct {
  @Int32()
  external int x;
  @Float()
  external double y;
}

final class Either extends Union {
  @Uint32()
  external int whole;
  @Uint8()
  external int part;
}

@Packed(2)
final class Tight extends Struct {
  @Uint8()
  external int a;
  @Uint64()
  external int b;
}

final class Arrays extends Struct {
  @Array(2)
  external Array<Int64> longs;
  @Array(2)
  external Array<Uint64> words;
  @Array(2)
  external Array<Float> floats;
  @Array(2)
  external Array<Double> doubles;
  @Array(2)
  external Array<Bool> flags;
  @Array(2)
  external Array<Word> sizes;
  @Array(2)
  external Array<Pointer<Pair>> pointers;
  @Array(2)
  external Array<Pair> pairs;
  @Array(2)
  external Array<Either> eithers;
  @Array(2, 2)
  external Array<Array<Uint8>> rows;
}

final class Message extends Struct {
  @Uint32()
  external int length;
  @Array.variableWithVariableDimension(1)
  external Array<Uint16> units;
}

final process = DynamicLibrary.process();

/// Memory of C, which counts what it still has to free.
final class Memory() implements Allocator {
  static final _allocate = process
      .lookup<NativeFunction<Pointer<Void> Function(Size, Size)>>('calloc')
      .asFunction<Pointer<Void> Function(int, int)>();
  static final finalizer = process.lookup<NativeFinalizerFunction>('free');
  static final _free = finalizer.asFunction<void Function(Pointer<Void>)>();

  int held = 0;

  @override
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment}) {
    held++;
    return _allocate(1, byteCount).cast();
  }

  @override
  void free(Pointer pointer) {
    held--;
    _free(pointer.cast());
  }
}

final memory = Memory();

@Native<Int Function(Pointer<Void>, Pointer<Void>, Size)>(isLeaf: true)
external int memcmp(Pointer<Void> a, Pointer<Void> b, int length);

/// Each kind keeps the low bits of what it is given.
void integers() {
  final all = memory<Uint64>(2);
  final Pointer<Int8> int8 = all.cast();
  int8.value = -2;
  int8.elementAt(1).value = 3;
  final Int8List int8s = int8.asTypedList(2);
  print('${int8.value} ${int8[1]} $int8s ${(int8 + 1 - 1) == int8}');
  final Pointer<Int16> int16 = all.cast();
  int16.value = -2;
  int16.elementAt(1).value = 3;
  final Int16List int16s = int16.asTypedList(2);
  print('${int16.value} ${int16[1]} $int16s ${(int16 + 1 - 1) == int16}');
  final Pointer<Int32> int32 = all.cast();
  int32.value = -2;
  int32.elementAt(1).value = 3;
  final Int32List int32s = int32.asTypedList(2);
  print('${int32.value} ${int32[1]} $int32s ${(int32 + 1 - 1) == int32}');
  final Pointer<Int64> int64 = all.cast();
  int64.value = -2;
  int64.elementAt(1).value = 3;
  final Int64List int64s = int64.asTypedList(2);
  print('${int64.value} ${int64[1]} $int64s ${(int64 + 1 - 1) == int64}');
  final Pointer<Uint8> uint8 = all.cast();
  uint8.value = -2;
  uint8.elementAt(1).value = 3;
  final Uint8List uint8s = uint8.asTypedList(2);
  print('${uint8.value} ${uint8[1]} $uint8s ${(uint8 + 1 - 1) == uint8}');
  final Pointer<Uint16> uint16 = all.cast();
  uint16.value = -2;
  uint16.elementAt(1).value = 3;
  final Uint16List uint16s = uint16.asTypedList(2);
  print('${uint16.value} ${uint16[1]} $uint16s ${(uint16 + 1 - 1) == uint16}');
  final Pointer<Uint32> uint32 = all.cast();
  uint32.value = -2;
  uint32.elementAt(1).value = 3;
  final Uint32List uint32s = uint32.asTypedList(2);
  print('${uint32.value} ${uint32[1]} $uint32s ${(uint32 + 1 - 1) == uint32}');
  final Pointer<Uint64> uint64 = all.cast();
  uint64.value = -2;
  uint64.elementAt(1).value = 3;
  final Uint64List uint64s = uint64.asTypedList(2);
  print('${uint64.value} ${uint64[1]} $uint64s ${(uint64 + 1 - 1) == uint64}');
  final Pointer<Word> word = all.cast();
  word.value = -2;
  word.elementAt(1).value = 3;
  print('${word.value} ${word[1]}');
  memory.free(all);
}

void others() {
  final all = memory<Uint64>(2);
  final Pointer<Float> float = all.cast();
  float.value = 0.1;
  float.elementAt(1).value = 2;
  final Float32List floats = float.asTypedList(2);
  print('${float.value} ${float[1]} $floats');
  final Pointer<Double> double = all.cast();
  double.value = 0.1;
  double.elementAt(1).value = 2;
  final Float64List doubles = double.asTypedList(2);
  print('${double.value} ${double[1]} $doubles');
  final Pointer<Bool> flag = all.cast();
  flag.value = true;
  flag.elementAt(1).value = false;
  print('${flag.value} ${flag[1]} ${flag.cast<Uint8>().value}');
  final Pointer<Pointer<Double>> pointer = all.cast();
  pointer.value = double;
  pointer.elementAt(1).value = nullptr;
  print('${pointer.value == double} ${pointer[1] == nullptr}');
  memory.free(all);
}

void compounds() {
  final pairs = memory<Pair>(2);
  pairs.elementAt(1).ref
    ..x = 1
    ..y = 1.5;
  pairs.ref = pairs[1];
  print('${pairs.ref.x} ${pairs.ref.y}');
  // The finalizer frees the memory with the last use of the struct.
  memory.held--;
  final Pair kept = pairs.refWithFinalizer(Memory.finalizer);
  kept.x++;
  print('${kept.x} ${kept.y}');

  final eithers = memory<Either>(2);
  eithers.elementAt(1).ref.whole = 0x01020304;
  eithers.ref = eithers[1];
  print(eithers.ref.whole);
  memory.held--;
  final Either whole = eithers.refWithFinalizer(
    Memory.finalizer,
    token: eithers.cast(),
  );
  whole.part = 0xff;
  print(whole.whole.toRadixString(16));

  print('${sizeOf<Tight>()} ${const Packed(2).memberAlignment}');
  final tight = memory<Tight>();
  tight.ref.b = -1;
  print('${tight.ref.a} ${(tight.cast<Uint8>() + 2).value}');
  memory.free(tight);

  // One element counts for the size, and the rest is up to the program.
  final message = memory.allocate<Message>(sizeOf<Message>() + 2 * 3);
  message.ref.length = 4;
  message.ref.units[3] = 0x10001;
  print('${sizeOf<Message>()} ${message.ref.units[3]}');
  memory.free(message);
}

/// The elements are the memory of the struct.
void arrays() {
  final whole = memory<Arrays>();
  final arrays = whole.ref;
  arrays.longs[1] = -1;
  arrays.words.elements[0] = 7;
  arrays.floats[1] = 0.5;
  arrays.doubles.elements[0] = 0.1;
  arrays.sizes[1] = -5;
  arrays.pairs[1].x = 9;
  arrays.eithers[0].part = 8;
  arrays.rows[1][0] = 6;
  final Int64List longs = arrays.longs.elements;
  final Uint64List words = arrays.words.elements;
  final Float32List floats = arrays.floats.elements;
  final Float64List doubles = arrays.doubles.elements;
  print('$longs $words $floats $doubles');
  arrays.flags[1] = true;
  final Iterable<bool> flags = arrays.flags.elements;
  final Iterable<int> sizes = arrays.sizes.elements;
  print('${flags.toList()} ${sizes.toList()}');
  final Iterable<Pair> pairs = arrays.pairs.elements;
  final Iterable<Either> eithers = arrays.eithers.elements;
  final Iterable<Array<Uint8>> rows = arrays.rows.elements;
  print('${pairs.map((e) => e.x).toList()} ${eithers.first.whole}');
  print(rows.map((e) => e.elements).toList());
  final Iterable<Pointer<Pair>> pointers = arrays.pointers.elements;
  print(pointers.every((e) => e == nullptr));
  memory.free(whole);
}

/// A call that cannot collect takes the address of an object that has one.
void addresses() {
  final ones = Uint8List(8)..fillRange(0, 8, 0xff);
  final int8 = Int8List(8)..fillRange(0, 8, -1);
  final int16 = Int16List(4)..fillRange(0, 4, -1);
  final int32 = Int32List(2)..fillRange(0, 2, -1);
  final int64 = Int64List(1)..fillRange(0, 1, -1);
  final uint8 = Uint8List(8)..fillRange(0, 8, -1);
  final uint16 = Uint16List(4)..fillRange(0, 4, -1);
  final uint32 = Uint32List(2)..fillRange(0, 2, -1);
  final uint64 = Uint64List(1)..fillRange(0, 1, -1);
  final float = Float32List.sublistView(ones);
  final double = Float64List.sublistView(ones);
  final results = [
    memcmp(int8.address.cast(), ones.address.cast(), 8),
    memcmp(int16.address.cast(), ones.address.cast(), 8),
    memcmp(int32.address.cast(), ones.address.cast(), 8),
    memcmp(int64.address.cast(), ones.address.cast(), 8),
    memcmp(uint8.address.cast(), ones.address.cast(), 8),
    memcmp(uint16.address.cast(), ones.address.cast(), 8),
    memcmp(uint32.address.cast(), ones.address.cast(), 8),
    memcmp(uint64.address.cast(), ones.address.cast(), 8),
    memcmp(float.address.cast(), ones.address.cast(), 8),
    memcmp(double.address.cast(), ones.address.cast(), 8),
  ];
  final pair = Struct.create<Pair>()..x = -1;
  final either = Union.create<Either>()..whole = 0xffffffff;
  final arrays = Struct.create<Arrays>()..longs[0] = -1;
  results
    ..add(memcmp(pair.address.cast(), ones.address.cast(), 4))
    ..add(memcmp(either.address.cast(), ones.address.cast(), 4))
    ..add(memcmp(arrays.longs.address.cast(), ones.address.cast(), 8));
  print(results);
}

void names() {
  print([Abi.androidRiscv64, Abi.fuchsiaRiscv64, Abi.iosArm64e]);
  print(Abi.macosArm64e);
  print(NativeApi.majorVersion == 2 && NativeApi.minorVersion >= 0);
  final a = ReceivePort(), b = ReceivePort();
  print(a.sendPort.nativePort == a.sendPort.nativePort);
  print(a.sendPort.nativePort == b.sendPort.nativePort);
  a.close();
  b.close();
}

void main() {
  integers();
  others();
  compounds();
  arrays();
  print(memory.held);
  addresses();
  names();
}
