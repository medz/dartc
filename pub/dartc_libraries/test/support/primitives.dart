/// The operations of lib/primitives.dart for the Dart VM.
library;

import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';

final class Storage<E>._(final List<Object?> _slots) {
  factory(int length) => Storage._(List.filled(length, null));
  factory empty() => Storage(0);
  factory of(Storage<E> source, int start, int count) =>
      Storage(count)..copy(0, source, start, count);

  int get length => _slots.length;
  E operator [](int index) => _slots[index] as E;
  void operator []=(int index, E value) => _slots[index] = value;

  void copy(int at, Storage<E> source, int start, int count) =>
      _slots.setRange(at, at + count, source._slots, start);

  Storage<E> grow(int length, int used, bool releases) =>
      Storage(length)..copy(0, this, 0, used);

  void clear(int start, int end) => _slots.fillRange(start, end, null);
  void release() => _slots.fillRange(0, length, null);
}

/// Only the compiler makes one.
abstract final class Suspended<A, R>() {
  R resume(A passed);
}

@Native<Pointer<Uint8> Function(Size, Size)>(symbol: 'calloc')
external Pointer<Uint8> _allocate(int count, int size);

@Native<Void Function(Pointer<Void>)>(symbol: 'free')
external void _free(Pointer<Void> bytes);

/// Lives outside the heap of the VM, so that system calls can have its
/// address.
final class Bytes._(final int _address, final Uint8List _bytes) {
  factory unset(int length) = Bytes;

  factory(int length) {
    final address = _allocate(length + 1, 1);
    return Bytes._(
      address.address,
      address.asTypedList(length, finalizer: Native.addressOf(_free)),
    );
  }

  factory at(int address, int length, [Object? owner]) =>
      Bytes._(address, Pointer<Uint8>.fromAddress(address).asTypedList(length));

  factory over(Uint8List list) => Bytes._(0, list);

  Bytes from(int offset) => Bytes._(
    _address + offset,
    Uint8List.sublistView(
      _bytes.buffer.asUint8List(),
      _bytes.offsetInBytes + offset,
      _bytes.offsetInBytes + length,
    ),
  );

  Uint8List list(int length) => Uint8List.sublistView(_bytes, 0, length);

  /// What the system can read of a list that the VM may move.
  late final Bytes _copy = Bytes(length)..copy(0, this, 0, length);

  late final _data = ByteData.sublistView(_bytes);

  int get length => _bytes.length;

  int getInt8(int offset) => _data.getInt8(offset);
  int getUint8(int offset) => _bytes[offset];
  int getInt16(int offset) => _data.getInt16(offset, Endian.host);
  int getUint16(int offset) => _data.getUint16(offset, Endian.host);
  int getInt32(int offset) => _data.getInt32(offset, Endian.host);
  int getUint32(int offset) => _data.getUint32(offset, Endian.host);
  int getInt64(int offset) => _data.getInt64(offset, Endian.host);
  double getFloat32(int offset) => _data.getFloat32(offset, Endian.host);
  double getFloat64(int offset) => _data.getFloat64(offset, Endian.host);
  Halves getLanes(int offset) => (getFloat64(offset), getFloat64(offset + 8));

  void set8(int offset, int value) => _bytes[offset] = value;
  void set16(int offset, int value) =>
      _data.setInt16(offset, value, Endian.host);
  void set32(int offset, int value) =>
      _data.setInt32(offset, value, Endian.host);
  void set64(int offset, int value) =>
      _data.setInt64(offset, value, Endian.host);
  void setFloat32(int offset, double value) =>
      _data.setFloat32(offset, value, Endian.host);
  void setFloat64(int offset, double value) =>
      _data.setFloat64(offset, value, Endian.host);
  void setLanes(int offset, Halves value) => this
    ..setFloat64(offset, value.$1)
    ..setFloat64(offset + 8, value.$2);

  void copy(int at, Bytes source, int start, int count) =>
      _bytes.setRange(at, at + count, source._bytes, start);

  void copyText(int at, String from, int start, int count) {
    final width = isNarrow(from) ? 1 : 2;
    for (var i = 0; i < count; i++) {
      final unit = from.codeUnitAt(start + i);
      width == 1 ? set8(at + i, unit) : set16(at + 2 * i, unit);
    }
  }

  void fill(int start, int end, int byte) => _bytes.fillRange(start, end, byte);
}

typedef Halves = (double, double);

Halves addSingles(Halves a, Halves b) => _singles(a.singles + b.singles);
Halves subtractSingles(Halves a, Halves b) => _singles(a.singles - b.singles);
Halves multiplySingles(Halves a, Halves b) => _singles(a.singles * b.singles);
Halves divideSingles(Halves a, Halves b) => _singles(a.singles / b.singles);
Halves equalSingles(Halves a, Halves b) => _ints(a.singles.equal(b.singles));
Halves lessSingles(Halves a, Halves b) => _ints(a.singles.lessThan(b.singles));
Halves atMostSingles(Halves a, Halves b) =>
    _ints(a.singles.lessThanOrEqual(b.singles));
Halves addDoubles(Halves a, Halves b) => _doubles(a.doubles + b.doubles);
Halves subtractDoubles(Halves a, Halves b) => _doubles(a.doubles - b.doubles);
Halves multiplyDoubles(Halves a, Halves b) => _doubles(a.doubles * b.doubles);
Halves divideDoubles(Halves a, Halves b) => _doubles(a.doubles / b.doubles);
Halves lessDoubles(Halves a, Halves b) =>
    _flags(a.$1 < b.$1 ? -1 : 0, a.$2 < b.$2 ? -1 : 0);
Halves addInts(Halves a, Halves b) => _ints(a.ints + b.ints);
Halves subtractInts(Halves a, Halves b) => _ints(a.ints - b.ints);
Halves equalInts(Halves a, Halves b) =>
    _eachInt((i) => a.int32s[i] == b.int32s[i] ? -1 : 0);
Halves greaterInts(Halves a, Halves b) =>
    _eachInt((i) => a.int32s[i] > b.int32s[i] ? -1 : 0);
Halves andLanes(Halves a, Halves b) => _ints(a.ints & b.ints);
Halves orLanes(Halves a, Halves b) => _ints(a.ints | b.ints);
Halves xorLanes(Halves a, Halves b) => _ints(a.ints ^ b.ints);
Halves rootSingles(Halves value) => _singles(value.singles.sqrt());
Halves rootDoubles(Halves value) => _doubles(value.doubles.sqrt());
int signsOfSingles(Halves value) => value.singles.signMask;
int signsOfDoubles(Halves value) => value.doubles.signMask;
Halves lowDoubles(Halves singles) => (singles.float32s[0], singles.float32s[1]);
Halves highDoubles(Halves singles) =>
    (singles.float32s[2], singles.float32s[3]);
Halves singlesOf(Halves doubles) =>
    _singles(Float32x4(doubles.$1, doubles.$2, 0, 0));
Halves shiftInts(Halves value, int count) =>
    _eachInt((i) => value.int32s[i] << count);
Halves shiftIntsRight(Halves value, int count) =>
    _eachInt((i) => value.int32s[i] >> count);
Halves shiftBitsRight(Halves value, int count) =>
    _eachInt((i) => value.int32s[i].toUnsigned(32) >> count);
Halves chooseBits(Halves mask, Halves yes, Halves no) =>
    orLanes(andLanes(mask, yes), _ints(_flipped(mask) & no.ints));
Int32x4 _flipped(Halves mask) => mask.ints ^ Int32x4(-1, -1, -1, -1);
Halves shuffleLanes(Halves a, Halves b, int order) =>
    _eachInt((i) => (i < 2 ? a : b).int32s[order >> 2 * i & 3]);
Halves _ints(Int32x4 value) => _halves(Int32x4List(1)..[0] = value);
Halves _singles(Float32x4 value) => _halves(Float32x4List(1)..[0] = value);
Halves _doubles(Float64x2 value) => (value.x, value.y);
Halves _flags(int low, int high) => _halves(Int64List.fromList([low, high]));
Halves _eachInt(int Function(int) lane) =>
    _halves(Int32List.fromList(List.generate(4, lane)));

Halves _halves(TypedData sixteen) {
  final halves = Float64List.sublistView(sixteen);
  return (halves[0], halves[1]);
}

extension on Halves {
  Float64List get _list => Float64List.fromList([$1, $2]);
  Int32List get int32s => Int32List.sublistView(_list);
  Float32List get float32s => Float32List.sublistView(_list);
  Int32x4 get ints => Int32x4List.sublistView(_list)[0];
  Float32x4 get singles => Float32x4List.sublistView(_list)[0];
  Float64x2 get doubles => Float64x2($1, $2);
}

final class NarrowText._(final Uint8List _units) {
  factory(int length) => NarrowText._(Uint8List(length));

  NarrowText grow(int length, int used, bool releases) =>
      NarrowText(length)..copy(0, this, 0, used);

  int operator [](int index) => _units[index];
  void operator []=(int index, int unit) {
    assert(unit >>> 8 == 0);
    _units[index] = unit;
  }

  void fill(int start, int end, int unit) => _units.fillRange(start, end, unit);

  void setWord(int index, int word) {
    final units = Uint8List.sublistView(Int64List(1)..[0] = word);
    for (final (i, unit) in units.indexed) {
      if (index + i < _units.length) {
        _units[index + i] = unit;
      } else {
        assert(index & 7 == 0 && unit == 0);
      }
    }
  }

  void copy(int at, NarrowText from, int start, int count) =>
      _units.setRange(at, at + count, from._units, start);

  void copyText(int at, String from, int start, int count) {
    for (var i = 0; i < count; i++) {
      this[at + i] = from.codeUnitAt(start + i);
    }
  }

  void copyBytes(int at, Bytes from, int start, int count) =>
      _units.setRange(at, at + count, from._bytes, start);

  String finish() => String.fromCharCodes(_units);
}

final class WideText._(final Uint16List _units) {
  factory(int length) => WideText._(Uint16List(length));

  WideText grow(int length, int used, bool releases) =>
      WideText(length)..copy(0, this, 0, used);

  int operator [](int index) => _units[index];
  void operator []=(int index, int unit) {
    assert(unit >>> 16 == 0);
    _units[index] = unit;
  }

  void fill(int start, int end, int unit) => _units.fillRange(start, end, unit);

  void copy(int at, WideText from, int start, int count) =>
      _units.setRange(at, at + count, from._units, start);

  void copyText(int at, String from, int start, int count) {
    for (var i = 0; i < count; i++) {
      _units[at + i] = from.codeUnitAt(start + i);
    }
  }

  void copyBytes(int at, Bytes from, int start, int count) {
    for (var i = 0; i < count; i++) {
      _units[at + i] = from.getUint16(start + 2 * i);
    }
  }

  String finish() {
    assert(_units.any((unit) => unit > 0xff));
    return String.fromCharCodes(_units);
  }
}

bool isNarrow(String text) => text.codeUnits.every((unit) => unit < 0x100);

int textBytes(String text) => isNarrow(text) ? text.length : 2 * text.length;

int narrowUnitAt(String text, int index) => text.codeUnitAt(index);
int wideUnitAt(String text, int index) => text.codeUnitAt(index);

int textWordAt(String text, int offset) {
  final width = isNarrow(text) ? 1 : 2, word = Bytes(8);
  for (var i = 0; i < 8; i += width) {
    final at = (offset + i) ~/ width;
    if (at == text.length) break;
    final unit = text.codeUnitAt(at);
    width == 1 ? word.set8(i, unit) : word.set16(i, unit);
  }
  return word.getInt64(0);
}

void rare() {}

int knownHash(String text) => 0;
void keepHash(String text, int hash) {}

final _number = Bytes(8);

int doubleBits(double value) => (_number..setFloat64(0, value)).getInt64(0);
double doubleFromBits(int bits) => (_number..set64(0, bits)).getFloat64(0);
int singleBits(double value) => (_number..setFloat32(0, value)).getUint32(0);
double singleFromBits(int bits) => (_number..set32(0, bits)).getFloat32(0);

int truncated(double value) => _finite(value).truncate();
int floored(double value) => _finite(value).floor();
int ceiled(double value) => _finite(value).ceil();
int rounded(double value) => _finite(value).round();

double _finite(double value) =>
    value.isNaN ? 0 : value.clamp(-double.maxFinite, double.maxFinite);

bool isIndex(int index, int length) => index >= 0 && index < length;

bool holdsObjects<E>() => true;
int classOf(Object? object) => 0;
bool comparesByIdentity(int number) => false;
bool areSame(Object? a, Object? b) => identical(a, b);

int swapped16(int value) => (value & 0xff) << 8 | value >> 8 & 0xff;
int swapped32(int value) => swapped16(value) << 16 | swapped16(value >> 16);
int swapped64(int value) => swapped32(value) << 32 | swapped32(value >> 32);

int leadingZeros(int value) => value < 0 ? 0 : 64 - value.bitLength;
int trailingZeros(int value) => oneBits((value & -value) - 1);
int oneBits(int value) {
  var count = 0;
  for (var rest = value; rest != 0; rest &= rest - 1) {
    count++;
  }
  return count;
}

T known<T extends Object>(Object object) => object as T;
T held<T>(T? value) => value as T;
T own<T extends Object>(Object object) => object as T;
bool isOwn<T extends Object>(Object object) => object is T;

E entryOf<E>(List<E> table, int index) => table[index];
(Iterator<E>, int) startWalk<E>(Iterable<E> elements) =>
    (elements.iterator, -1);
(int, E?) nextIn<E>(Iterator<E> walked, int length, int index) => (0, null);
(int, E?) priorIn<E>(Iterator<E> walked, int length, int left) => (0, null);
(int, E?) restOf<E>(Iterator<E> walked, int length) =>
    walked.moveNext() ? (1, walked.current) : (0, null);

double squareRoot(double value) => math.sqrt(value);
double productSum(double term, double x, double y) => term + x * y;

double productError(double x, double y, double product) {
  (double, double) split(double value) {
    final shifted = 134217729.0 * value, high = shifted - (shifted - value);
    return (high, value - high);
  }

  final (a, b) = split(x);
  final (c, d) = split(y);
  return a * c - product + a * d + b * c + b * d;
}

/// A number for each object in place of its address.
final _words = Expando<int>();
var _known = 0;
int wordOf(Object? value) => value == null ? 0 : _words[value] ??= ++_known;

// No test sends a message on the VM.
Object? valueOf(int word) => throw UnsupportedError('valueOf');
bool isAllocated(int word) => throw UnsupportedError('isAllocated');
int holdObjects(int count) => throw UnsupportedError('holdObjects');
int objectSize(int address) => throw UnsupportedError('objectSize');
int objectLayouts() => throw UnsupportedError('objectLayouts');
int messageShape(int tag) => throw UnsupportedError('messageShape');
int constantNumber(Object object) => throw UnsupportedError('constantNumber');
Object constantAt(int number) => throw UnsupportedError('constantAt');
bool startIsolate(int mailbox) => throw UnsupportedError('startIsolate');
Never endIsolate() => throw UnsupportedError('endIsolate');

int identityHash(Object object) => identityHashCode(object);
int classTag(Object object) =>
    object is String ? (isNarrow(object) ? 0 : 1) : object.runtimeType.hashCode;
String instanceText(Object object) => "Instance of '${object.runtimeType}'";
Object recordForm(Object record) => throw UnsupportedError('$record');
int recordKinds(Object record) => throw UnsupportedError('$record');
Object typeOf(Object? object, bool isShown) => object.runtimeType;
bool isOfType(Object? object, Object type) => throw UnsupportedError('$type');
String typeText(Object type) => throw UnsupportedError('typeText');

/// The VM records its own traces.
int frameRecord() => 0;
int functionNames() => 0;
int namesBase() => 0;
bool keepsTraces() => true;
bool tracesLines() => false;
int resumeAddress<A, R>(Suspended<A, R> body) => 0;
int stateWord<A, R>(Suspended<A, R> body) => 0;

Never throwAgain(Object error, Object trace) =>
    Error.throwWithStackTrace(error, trace as StackTrace);

final class WeakSlot<T extends Object>._(final WeakReference<T> _reference) {
  factory(T target) => WeakSlot._(WeakReference(target));

  T? get target => _reference.target;
}

final class Ephemeron<K extends Object, V extends Object>._(
  final WeakReference<K> _key,
) {
  final _value = Expando<V>();

  factory(K key, V value) =>
      Ephemeron._(WeakReference(key)).._value[key] = value;

  K? get key => _key.target;
  V? get value => switch (key) {
    final key? => _value[key],
    null => null,
  };
  set value(V? value) => _value[key!] = value;
}

/// The VM does not tell, so every question may follow a collection.
/// The target keeps its release, so the bytes can go with that.
final class Release(Object target, int callback, int token, int size)
    implements Finalizable {
  final NativeFinalizer _finalizer;
  bool isDue = true;

  this : _finalizer = NativeFinalizer(Pointer.fromAddress(callback)) {
    final bytes = Pointer<Void>.fromAddress(token);
    _finalizer.attach(this, bytes, detach: this, externalSize: size);
  }

  void cancel() {
    _finalizer.detach(this);
    isDue = false;
  }
}

/// Only the collector of the compiler counts bytes outside its heap.
void addExternalBytes(int count) {}

var _collections = 0;
int collections() => ++_collections;

final _clock = Stopwatch()..start();
int monotonicNanoseconds() =>
    _clock.elapsedTicks * 1000000000 ~/ _clock.frequency;
int wallMicroseconds() => DateTime.now().microsecondsSinceEpoch;

bool get isDarwin => Platform.isMacOS;
bool get isMobile => false;
bool get isWindows => Platform.isWindows;
bool get isLibrary => false;
bool get isArm64 =>
    const {Abi.macosArm64, Abi.linuxArm64}.contains(Abi.current());

void writeLine(String line) => print(line);

@Native<
  IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr)
>(symbol: 'syscall')
external int _syscall(int number, int a, int b, int c, int d, int e, int f);

@Native<Pointer<Int> Function()>(symbol: '__errno_location')
external Pointer<Int> _errno();

// Only one thread runs a test.
int compareExchange(int address, int expected, int value) {
  final old = loadInt64(address);
  if (old == expected) store64(address, value);
  return old;
}

int loadShared(int address) => loadInt64(address);
void storeShared(int address, int value) => store64(address, value);
void moveBytes(int to, int from, int count) =>
    throw UnsupportedError('Memory of C');
void fillBytes(int at, int byte, int count) =>
    throw UnsupportedError('Memory of C');

bool makesTypes() => true;
bool hasGenericFunctions() => true;
bool hasFutureOr() => true;
bool receivesFromC() => false;
bool servesHandles() => false;
int allocateMemory(int bytes) => _allocate(1, bytes).address;
void freeMemory(int address) => throw UnsupportedError('Memory of C');
int freeFunction() => throw UnsupportedError('Memory of C');
void makeThreadKey(int address) => throw UnsupportedError('Threads');
void setThreadValue(int key, int value) => throw UnsupportedError('Threads');
void claimThread() => throw UnsupportedError('Threads');
bool isReleasing() => false;
Never returnFromC() => throw UnsupportedError('Code of C');
int callFunction(
  int address,
  int first, [
  int second = 0,
  int third = 0,
  int fourth = 0,
  int fifth = 0,
]) => throw UnsupportedError('Code of C');
int codeForThreads<T extends Function>(Function function) =>
    throw UnsupportedError('Code of the compiler');
int codeForSignals<T extends Function>(Function function) =>
    throw UnsupportedError('Code of the compiler');
int signalReturn() => throw UnsupportedError('Code of the compiler');
int currentIsolate() => 0;
bool endsEarly() => false;
bool interrupts() => false;
int sharedWord() => _shared.address;
final _shared = _allocate(9, 8);
int waitPlaces() => throw UnsupportedError('Code of the compiler');
int trampolines() => throw UnsupportedError('Code of the compiler');
int featureSpace() => 0;
int featureTable() => 0;
int featureLock() => 0;
int programId() => 0;

int systemCall(
  int number, [
  int a = 0,
  int b = 0,
  int c = 0,
  int d = 0,
  int e = 0,
  int f = 0,
]) {
  final result = _syscall(number, a, b, c, d, e, f);
  return result < 0 ? -_errno().value : result;
}

/// A thread of the VM cannot take the steps in a process of its own, where it
/// waits for threads that are not there.
int startSteps(int steps) => throw UnsupportedError('Code of the compiler');

int openThread(int code, int argument) => throw UnsupportedError('Compiler');
void awaitThread(int thread) => throw UnsupportedError('Compiler');

int addressOf(Bytes bytes) =>
    bytes._address == 0 ? bytes._copy._address : bytes._address;

int loadInt8(int address) => Pointer<Int8>.fromAddress(address).value;
int loadUint8(int address) => Pointer<Uint8>.fromAddress(address).value;
int loadInt16(int address) => Pointer<Int16>.fromAddress(address).value;
int loadUint16(int address) => Pointer<Uint16>.fromAddress(address).value;
int loadInt32(int address) => Pointer<Int32>.fromAddress(address).value;
int loadUint32(int address) => Pointer<Uint32>.fromAddress(address).value;
int loadInt64(int address) => Pointer<Int64>.fromAddress(address).value;
double loadFloat32(int address) => Pointer<Float>.fromAddress(address).value;
double loadFloat64(int address) => Pointer<Double>.fromAddress(address).value;

void store8(int address, int value) =>
    Pointer<Uint8>.fromAddress(address).value = value;
void store16(int address, int value) =>
    Pointer<Uint16>.fromAddress(address).value = value;
void store32(int address, int value) =>
    Pointer<Uint32>.fromAddress(address).value = value;
void store64(int address, int value) =>
    Pointer<Int64>.fromAddress(address).value = value;
void storeFloat32(int address, double value) =>
    Pointer<Float>.fromAddress(address).value = value;
void storeFloat64(int address, double value) =>
    Pointer<Double>.fromAddress(address).value = value;

/// The operations have no object that stands for memory of C.
abstract interface class ForeignObject() {}
