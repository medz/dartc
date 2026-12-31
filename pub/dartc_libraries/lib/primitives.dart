/// What the libraries need from the machine and the compiler. The compiler
/// knows each operation here by its name and builds it in place. None checks
/// its arguments, so the caller proves that they are in range.
///
/// Dart code comes first: an operation belongs here only if a library cannot
/// express it. test/support/primitives.dart holds the same operations for the
/// Dart VM, so a library can run before the compiler builds it.
library;

/// An array of [length] values, each in the representation of [E]. A slot
/// starts as null if [E] has null. Another slot must be written before it is
/// read.
final class Storage<E> {
  external factory(int length);

  /// The storage of no values, which takes no memory.
  external factory empty();

  /// The [count] values from [start] of [source], as [copy] gives them.
  external factory of(Storage<E> source, int start, int count);

  external int get length;
  external E operator [](int index);
  external void operator []=(int index, E value);

  /// Moves [count] values from [start] of [source] to [at]. The ranges may
  /// overlap. If [source] was created for a subtype of [E], its values may be
  /// in another representation, and then they are converted.
  external void copy(int at, Storage<E> source, int start, int count);

  /// Returns the slots from [start] to [end] to their first state, so they
  /// keep no object alive.
  external void clear(int start, int end);

  /// Storage of [length] slots, more than here, that starts with the first
  /// [used] of these. It is this one if that can grow where it is. Otherwise
  /// [releases] gives the memory of this one back, as [release] does.
  external Storage<E> grow(int length, int used, bool releases);

  /// Gives the memory back. Nobody reads or writes it after that.
  external void release();
}

/// A block of [length] zero bytes. Offsets count bytes and need no alignment.
/// Words are read and written in the byte order of the machine.
final class Bytes {
  external factory(int length);

  /// Bytes that are anything until each is written. Nobody may see one before.
  external factory unset(int length);

  /// The [length] bytes at [address], which nobody else moves or frees as long
  /// as [owner] is alive.
  external factory at(int address, int length, [Object? owner]);

  external int get length;

  /// The bytes from [offset] on, which can be before the first of these.
  external Bytes from(int offset);

  external int getInt8(int offset);
  external int getUint8(int offset);
  external int getInt16(int offset);
  external int getUint16(int offset);
  external int getInt32(int offset);
  external int getUint32(int offset);
  external int getInt64(int offset);
  external double getFloat32(int offset);
  external double getFloat64(int offset);
  external Halves getLanes(int offset);

  external void set8(int offset, int value);
  external void set16(int offset, int value);
  external void set32(int offset, int value);
  external void set64(int offset, int value);
  external void setFloat32(int offset, double value);
  external void setFloat64(int offset, double value);
  external void setLanes(int offset, Halves value);

  /// Moves [count] bytes. The ranges may overlap.
  external void copy(int at, Bytes source, int start, int count);

  /// Copies [count] units of [from] in its own width to the byte at [at].
  external void copyText(int at, String from, int start, int count);

  external void fill(int start, int end, int byte);
}

/// Sixteen bytes, as the bits of the doubles that the lower and the upper eight
/// encode. The functions on them see lanes there, the first in the lowest
/// bytes: doubles, singles of 32 bits or signed ints of 32 bits.
typedef Halves = (double, double);

/// Computes each lane from the same lane of [a] and [b], rounded to its width or
/// wrapped. A comparison gives a lane of ones or, also for a NaN, of zeros.
external Halves addSingles(Halves a, Halves b);
external Halves subtractSingles(Halves a, Halves b);
external Halves multiplySingles(Halves a, Halves b);
external Halves divideSingles(Halves a, Halves b);
external Halves equalSingles(Halves a, Halves b);
external Halves lessSingles(Halves a, Halves b);
external Halves atMostSingles(Halves a, Halves b);
external Halves addDoubles(Halves a, Halves b);
external Halves subtractDoubles(Halves a, Halves b);
external Halves multiplyDoubles(Halves a, Halves b);
external Halves divideDoubles(Halves a, Halves b);
external Halves lessDoubles(Halves a, Halves b);
external Halves addInts(Halves a, Halves b);
external Halves subtractInts(Halves a, Halves b);
external Halves equalInts(Halves a, Halves b);
external Halves greaterInts(Halves a, Halves b);
external Halves andLanes(Halves a, Halves b);
external Halves orLanes(Halves a, Halves b);
external Halves xorLanes(Halves a, Halves b);
external Halves rootSingles(Halves value);
external Halves rootDoubles(Halves value);

/// The highest bit of each single or double, that of the first one lowest.
external int signsOfSingles(Halves value);
external int signsOfDoubles(Halves value);

/// The first two singles as doubles, and the last two.
external Halves lowDoubles(Halves singles);
external Halves highDoubles(Halves singles);

/// Two doubles rounded to singles, before two zeros.
external Halves singlesOf(Halves doubles);

/// Shifts each int by [count] below 32. Copies of the sign come in from the
/// left, or zeros.
external Halves shiftInts(Halves value, int count);
external Halves shiftIntsRight(Halves value, int count);
external Halves shiftBitsRight(Halves value, int count);

/// The bits of [yes] where [mask] has ones, and else those of [no].
external Halves chooseBits(Halves mask, Halves yes, Halves no);

/// Two lanes of 32 bits from [a] and then two from [b]. Two bits of [order] for
/// each tell which, the lowest for the first.
external Halves shuffleLanes(Halves a, Halves b, int order);

/// Values in memory that no object owns, at [address] in the byte order of the
/// machine.
external int loadInt8(int address);
external int loadUint8(int address);
external int loadInt16(int address);
external int loadUint16(int address);
external int loadInt32(int address);
external int loadUint32(int address);
external int loadInt64(int address);
external double loadFloat32(int address);
external double loadFloat64(int address);

external void store8(int address, int value);
external void store16(int address, int value);
external void store32(int address, int value);
external void store64(int address, int value);
external void storeFloat32(int address, double value);
external void storeFloat64(int address, double value);

/// Text under construction, with one byte for each unit. Its
/// units are undefined until they are written. [finish] makes it a String
/// without a copy, and nothing writes it after that.
final class NarrowText {
  external factory(int length);

  /// As [Storage.grow]. Nobody finishes a text that grew.
  external NarrowText grow(int length, int used, bool releases);

  external int operator [](int index);
  external void operator []=(int index, int unit);
  external void fill(int start, int end, int unit);

  /// Writes eight units, the first of them from the low byte of [word]. Those
  /// after the end are zero, and [index] is a multiple of eight if there are any.
  external void setWord(int index, int word);

  /// Moves [count] units. The ranges may overlap.
  external void copy(int at, NarrowText from, int start, int count);

  /// Copies [count] units of [from], which is narrow.
  external void copyText(int at, String from, int start, int count);
  external void copyBytes(int at, Bytes from, int start, int count);

  external String finish();
}

/// As [NarrowText] with two bytes for each unit, at least one of which is
/// above 0xff at the end.
final class WideText {
  external factory(int length);

  /// As [Storage.grow]. Nobody finishes a text that grew.
  external WideText grow(int length, int used, bool releases);

  external int operator [](int index);
  external void operator []=(int index, int unit);
  external void fill(int start, int end, int unit);

  /// Moves [count] units. The ranges may overlap.
  external void copy(int at, WideText from, int start, int count);

  /// Copies [count] units of [from], whether it is narrow or wide.
  external void copyText(int at, String from, int start, int count);

  /// Copies [count] units from the byte at [start].
  external void copyBytes(int at, Bytes from, int start, int count);

  external String finish();
}

/// Whether [text] keeps one byte for each unit. It does exactly if none is
/// above 0xff, so texts of different widths are not equal.
external bool isNarrow(String text);

/// The bytes that the units of [text] take.
external int textBytes(String text);
external int narrowUnitAt(String text, int index);
external int wideUnitAt(String text, int index);

/// Eight bytes of the units of [text] from the byte at [offset] on, which is a
/// multiple of eight if some of them are after the text. Those are zero.
external int textWordAt(String text, int offset);

/// The hash that [text] keeps, or zero if it has none yet. A constant always
/// has one.
external int knownHash(String text);
external void keepHash(String text, int hash);

/// A call of a function with `sync*`, `async` or `async*` whose body has not
/// begun or has stopped.
final class Suspended<A, R>() {
  /// Goes on until the body stops again or ends. The body gets [passed] where
  /// it stopped, and this gives what the body has for it.
  external R resume(A passed);
}

/// The IEEE 754 encoding of a number.
external int doubleBits(double value);
external double doubleFromBits(int bits);
external int singleBits(double value);
external double singleFromBits(int bits);

/// The whole number that `truncateToDouble`, `floorToDouble`, `ceilToDouble` or
/// `roundToDouble` gives. One out of range is the nearest int, and a NaN is any.
external int truncated(double value);
external int floored(double value);
external int ceiled(double value);
external int rounded(double value);

/// Whether [index] is at least zero and below [length], which is not negative.
external bool isIndex(int index, int length);

/// Whether each value of [E] is held as an object, so that all code for lists of
/// these is shared. An int can be one.
external bool holdsObjects<E>();

/// A number for the class of [object].
external int classOf(Object? object);

/// Whether all objects of the class that has the [number] have the equality of
/// Object, so that [areSame] compares one with another object. A program with
/// so many classes that this is no fast question gets false.
external bool comparesByIdentity(int number);

/// Whether [a] and [b] are one object, which identical numbers need not be.
external bool areSame(Object? a, Object? b);

/// [object], which is a [T] that is not null, without a test.
external T known<T extends Object>(Object object);

/// [value], which is null only if that is a [T], without a test.
external T held<T>(T? value);

/// [object], whose class has the very type arguments of [T], or others that its
/// code treats in the same way. Then it holds values as [T] does.
external T own<T extends Object>(Object object);

/// Whether [object] is one that [own] can give.
external bool isOwn<T extends Object>(Object object);

/// The element of a constant list at [index], which is in range.
external E entryOf<E>(List<E> table, int index);

/// What a loop over [elements] goes through, and -1, or the length of a list.
external (Iterator<E>, int) startWalk<E>(Iterable<E> elements);

/// The next element after the first [index] ones of the list that [startWalk]
/// gave with its [length], and how many there are with it, or zero where
/// [restOf] tells what is next.
external (int, E?) nextIn<E>(Iterator<E> walked, int length, int index);

/// The last of the first [left] elements of the list that [startWalk] gave with
/// its [length], and [left], or zero where that is no list, has another length
/// or [left] is zero.
external (int, E?) priorIn<E>(Iterator<E> walked, int length, int left);

/// The next element of an iterator that [startWalk] gave, and 1, or null and
/// zero at the end. At the end of a list it only checks the [length].
external (int, E?) restOf<E>(Iterator<E> walked, int length);

/// The low bytes of [value] in the other order, below zero bits.
external int swapped16(int value);
external int swapped32(int value);
external int swapped64(int value);

/// Any object, for the runtime, which cannot know its class.
final class HeapObject._();

/// The number of zero bits before and after the ones of [value], or 64.
external int leadingZeros(int value);
external int trailingZeros(int value);
external int oneBits(int value);

external double squareRoot(double value);

/// [term] + [x] * [y], where the product may be rounded or not, as is faster.
external double productSum(double term, double x, double y);

/// The exact [x] * [y] - [product], where [product] is the rounded one, or the
/// nearly exact one for another number. The numbers are far enough from the
/// ends of the range to split them.
external double productError(double x, double y, double product);

/// A number that stays the same for as long as [object] lives. [object] is
/// neither a number, a String, a bool nor a record.
external int identityHash(Object object);

/// A number for the class of [object], equal for objects of one class. The
/// texts of either width count as a class.
external int classTag(Object object);

/// The word that stands for [value] where a reference can be: the address of an
/// object, or another number for null, a bool or a small int.
external int wordOf(Object? value);
external Object? valueOf(int word);

/// Whether [word] is the address of an object that the collector owns, and so
/// neither a constant nor another number.
external bool isAllocated(int word);

/// Lets no object move until the same [count] is taken away again.
external int holdObjects(int count);

/// The bytes of the object at [address].
external int objectSize(int address);

/// Where the collector knows from what objects look like. At four times the tag
/// of a class is the offset of its layout.
external int objectLayouts();

/// What a message needs to know of the objects of the class [tag]: -1 if they
/// cannot be sent, or a bit for each word of them that is the first of the three
/// of a [Bytes]. The lowest bit tells that a constant of the class was made.
external int messageShape(int tag);

/// The number of [object] among the constants that an isolate makes when it
/// first needs them, or -1.
external int constantNumber(Object object);

/// The constant of this isolate with [number].
external Object constantAt(int number);

/// Starts a thread with a heap and variables of its own, which runs the function
/// `_runIsolate` with [mailbox]. False if there is no thread.
external bool startIsolate(int mailbox);

/// Ends the thread that [startIsolate] started, with all that it has.
external Never endIsolate();

/// `Instance of 'C'` for an object of class C.
external String instanceText(Object object);

/// The form of the type of a [record], which tells its shape from others.
external Object recordForm(Object record);

/// Two bits for each field of a [record], from the lowest on: 1 where its word
/// is one for [valueOf], 2 where it is an int and 3 where it is a double.
external int recordKinds(Object record);

/// The type of [object], as its `runtimeType` if it [isShown]. Otherwise it can
/// be one that the libraries keep to themselves.
external Object typeOf(Object? object, bool isShown);

/// Whether [object] has the [type], an object as [typeOf] gives.
external bool isOfType(Object? object, Object type);

/// What `_describeType` tells of a type. A program that makes no types has the texts
/// of those that it names instead of the code for them.
external String typeText(Object type);

/// Whether this program constructs types at run time.
external bool makesTypes();

/// Whether the program names the type of a generic function.
external bool hasGenericFunctions();

/// Whether the program names a type with FutureOr.
external bool hasFutureOr();

/// A reference that does not keep [target] alive. The collector clears it.
final class WeakSlot<T extends Object> {
  external factory(T target);

  external T? get target;
}

/// A value that is alive only while its [key] and this entry both are. The
/// collector clears both together.
final class Ephemeron<K extends Object, V extends Object> {
  external factory(K key, V value);

  external K? get key;
  external V? get value;
  external set value(V? value);
}

/// A call of a function of C that is due when an object dies. The collector
/// reads the fields by their order and clears them all once the call is made.
@pragma('vm:isolate-unsendable')
final class Release._(
  // ignore: unused_field_from_primary_constructor
  var Object? _target,
  var int _callback,
  final int token,
  var int _size,
) {
  /// Calls the function at [callback] with [token] once: when [target] is not
  /// alive any more, or else when the program ends. [size] tells the collector
  /// how many bytes that frees.
  factory(Object target, int callback, int token, int size) {
    final release = Release._(target, callback, token, size);
    addRelease(release);
    addExternalBytes(size);
    return release;
  }

  /// Whether the call is still to come.
  bool get isDue => _callback != 0;

  void cancel() {
    addExternalBytes(-_size);
    _target = null;
    _callback = 0;
    _size = 0;
  }
}

/// Gives [release] to the collector, which keeps it until its call.
external void addRelease(Release release);

/// Tells the collector of [count] more bytes that die with objects.
external void addExternalBytes(int count);

/// How often the collector has run, so that a change tells to look for the
/// references that it cleared.
external int collections();

/// Nanoseconds of a clock that only goes on, and microseconds since 1970 UTC.
external int monotonicNanoseconds();
external int wallMicroseconds();

/// Stores [value] at the [address] of a word that eight divides if [expected]
/// is there. Gives what was there. Another thread that finds the value with
/// this also finds everything written before it.
external int compareExchange(int address, int expected, int value);

/// The word at [address], which eight divides. Who finds the value of a
/// [compareExchange] with this also finds everything written before it. No such
/// read comes before an earlier [compareExchange] of the same thread.
external int loadShared(int address);

/// Whether an isolate can end before the process, or another one can end it as
/// it runs, and whether some code lets C send objects or have handles.
external bool endsEarly();
external bool interrupts();
external bool receivesFromC();
external bool servesHandles();

/// Memory of C, which stays until [freeMemory]. C calls that at [freeFunction].
external int allocateMemory(int bytes);
external void freeMemory(int address);
external int freeFunction();

/// Stores the key of a new word for each thread at [address].
external void makeThreadKey(int address);
external void setThreadValue(int key, int value);

/// Lets C call this isolate back on the current thread, and on no other.
external void claimThread();

/// Whether the collector calls C right now.
external bool isReleasing();

/// Leaves this function and those of C that it is called from, up to where the
/// program has called C.
external Never returnFromC();

/// Calls the function of C at [address], which takes words and may give one. It
/// must not call the program back in this isolate.
external int callFunction(
  int address,
  int first, [
  int second = 0,
  int third = 0,
  int fourth = 0,
  int fifth = 0,
]);

/// The address of a function of C with the native type [T] that calls the
/// static [function] with the words that it gets. That must not touch an object
/// or a variable, since the thread can be one that no isolate knows. Of C it
/// must call only leaf functions, since the others note where the isolate left
/// the program.
external int codeForThreads<T extends Function>(Function function);

/// The addresses of the code that a handler of a signal of Linux returns to and
/// of what `Trampoline` copies.
external int signalReturn();
external int trampolines();

/// The address of what the isolate has for itself, in a program that starts any,
/// and that of the words that all isolates share. They start with zeros.
external int currentIsolate();
external int sharedWord();

/// In a split program, the places of its modules, what tells which of them each
/// feature needs, a word for who loads one, and what all of one build start
/// with. A program that is one whole has zero for each.
external int featureSpace();
external int featureTable();
external int featureLock();
external int programId();

/// Enters the kernel on Linux with the number and arguments of a system call.
/// The result is negative for an error, whose code it negates.
external int systemCall(
  int number, [
  int a = 0,
  int b = 0,
  int c = 0,
  int d = 0,
  int e = 0,
  int f = 0,
]);

/// Starts a process on Linux that shares the memory of this one and makes the
/// system calls in [steps]: after a word with a descriptor each has its number
/// and four arguments. The last runs another program. If a step fails, the
/// descriptor gets the word of its error and the process ends. Gives the number
/// of the process, or an error, as soon as it has its own memory or is over.
external int startSteps(int steps);

/// The record of the function that calls this: the address of its caller's
/// record, then the address where it returns to that caller.
external int frameRecord();

/// Where the program's functions start, counted from [namesBase], and their
/// names, as dartc_driver writes them.
external int functionNames();
external int namesBase();

/// Tells the compiler that the code from here to where another path joins it
/// runs rarely. It then takes no register and no place from the rest.
external void rare();

/// Tells the compiler that throws have to record traces. Always true.
external bool keepsTraces();

/// Throws [error] with [trace] as its trace.
external Never throwAgain(Object error, Object trace);

/// The address of the first byte of [bytes]. It is good until the next
/// operation that may allocate, while [bytes] is alive.
external int addressOf(Bytes bytes);

/// What this is compiled for, and whether it is a library that C enters. Darwin
/// is the system below macOS and iOS, as Linux is below Android.
external bool get isDarwin;
external bool get isMobile;
external bool get isWindows;
external bool get isArm64;
external bool get isLibrary;

/// Writes [line] and a line feed to standard output in UTF-8.
external void writeLine(String line);

/// Opens the library that the bytes at [path] name up to a zero, or the process
/// for the address 0. Gives its handle, or 0 if that fails.
external int openLibrary(int path);

/// As [openLibrary] for the code asset [id] of a build hook.
external int openAsset(String id);

/// The address of the symbol that the bytes at [name] name up to a zero, or 0.
external int findSymbol(int handle, int name);
external void closeLibrary(int handle);

/// What only stands for memory of C, as others can.
abstract interface class ForeignObject() {}
