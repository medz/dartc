// What the standard libraries need of objects. Calls of these functions become
// single operations in compiled programs.

/// An array of the class [T] with [length] elements.
external T newArray<T>(int length);

/// The number of elements of [array].
external int lengthOf(Object array);

/// Use the element at [index] of an array, or those bytes of it that start
/// there.
external Object? loadReference(Object array, int index);
external void storeReference(Object array, int index, Object? value);
external int loadInt8(Object array, int index);
external void storeInt8(Object array, int index, int value);
external int loadUint8(Object array, int index);
external void storeUint8(Object array, int index, int value);
external int loadInt16(Object array, int index);
external void storeInt16(Object array, int index, int value);
external int loadUint16(Object array, int index);
external void storeUint16(Object array, int index, int value);
external int loadInt32(Object array, int index);
external void storeInt32(Object array, int index, int value);
external int loadUint32(Object array, int index);
external void storeUint32(Object array, int index, int value);
external int loadInt64(Object array, int index);
external void storeInt64(Object array, int index, int value);
external double loadFloat32(Object array, int index);
external void storeFloat32(Object array, int index, double value);
external double loadFloat64(Object array, int index);
external void storeFloat64(Object array, int index, double value);

/// A packed operation on two SIMD objects, returned as an object of class [T].
external T simd<T>(String operation, Object left, Object right);

/// [value], which is a [T].
T unsafeCast<T>(Object? value) => value as T;

/// The number of a class of `dart:core`, and an array of one.
external int coreClassNumber(String name);
external T newCoreArray<T>(String name, int length);

external double intToFloat(int value);

/// [value], which is finite, as the nearest integer there is towards 0.
external int floatToInt(double value);
external int floatBits(double value);
external double bitsFloat(int bits);
external double squareRoot(double value);
external double sine(double value);
external double cosine(double value);
external double tangent(double value);
external double arcSine(double value);
external double arcCosine(double value);
external double arcTangent(double value);
external double exponential(double value);
external double logarithm(double value);
external double arcTangent2(double y, double x);
external double power(double base, double exponent);

/// Reads and writes memory at [address].
external int load16(int address);
external void store16(int address, int value);
external double loadSingle(int address);
external void storeSingle(int address, double value);
external double loadDouble(int address);
external void storeDouble(int address, double value);

/// Where the functions of C that the program can make are, and the words that
/// tell about them.
external int callbacks();
external int registerCallback(int info);
external void releaseCallback(int slot);

/// The first call from C to be done later, or 0.
external int takePosted();

/// Waits for such a call, for some microseconds at most unless that is negative.
external void waitPosted(int microseconds);

/// Where the ports that C can post to are kept, and the functions of C for
/// those ports.
external int nativePorts();

/// Whether the program gives C an entry for sending messages.
external bool canReceiveNativeMessages();

/// Whether this program polls for immediate isolate control.
external bool pollsImmediateKill();

/// The isolate-owned word shared with senders admitted by its inbox.
external int immediateKillAddress();

/// Reads the current isolate's interrupt word afresh.
external bool immediateKillPending();

external int postCObject();
external int postInteger();
external int newNativePort();
external int closeNativePort();

/// Where the functions of the Dart API are, as a table of 32-bit distances from
/// it, and their names, each ending with a 0, with a 0 after the last.
external int apiTable();
external int apiNames();

/// A copy of the data that each isolate has, as it is at the start, in memory
/// that `malloc` gave, or 0.
external int newIsolate();

/// The function of C that runs an isolate on a thread, given the address of a
/// word that has where the data of the isolate is.
external int isolateEntry();

/// The native worker that resolves a host and sends its socket addresses.
external int lookupEntry();

/// Runs what is left to do of the isolate, until there is nothing to wait for.
external void runEvents();

/// Ends what the isolate waits for, as when nothing is left, also after an
/// error.
external void endEvents();

/// Has functions of C called after collections.
external void usesNativeFinalizers();

/// Lets the program wait for what [source], an `EventSource`, tells.
external void registerEvents(Object source);

/// Rebuilds a copied Expando for its new key identities.
external void rehashExpando(Expando<dynamic> expando);

/// Where the bytes of [typedData] are.
external int dataAddress(Object typedData);

/// The object at [address], which has to be one.
external Object objectAt(int address);

/// Typed data of [length] elements at [address].
external T listAt<T>(int address, int length);

/// Nanoseconds since 1970, or since some time that never changes.
external int realTime();
external int steadyTime();

/// Finds out about the seconds since 1970 that are stored at [address], in the
/// place where the program runs. Then there is, after them, what the C function
/// `localtime_r` writes.
external void localTime(int address);

/// 32 random bits.
external int randomBits();

/// Where what the process has once is, which all its isolates share: the
/// number of its arguments, the address of those, which are addresses of bytes
/// that a 0 ends, and the code that it ends with.
external int processData();

/// Waits for [microseconds].
external void pause(int microseconds);

/// Whether [object] is of a class that extends `Error`, rather than implements
/// it.
external bool isSubclassOfError(Object object);

/// Whether [object] is of a class that is not sent to other isolates, as it or
/// one of its supertypes is marked `@pragma('vm:isolate-unsendable')`.
external bool isUnsendable(Object object);

/// Whether [object] is a closure that keeps what waits for what it gives, in a
/// variable marked `@pragma('vm:awaiter-link')`.
external bool isAwaiterLinked(Object object);

/// Where the code is that made [closure], of those that [isAwaiterLinked].
external int awaiterPlaceOf(Object closure);

/// What waits for what [closure] gives, of those that [isAwaiterLinked].
external Object? awaiterLinkOf(Object closure);

/// Calls [function] with [arguments], of which the first is itself and the last
/// have [names].
external Object? applyFunction(
  Object function,
  List arguments,
  List names,
  Object? types,
);

/// The `Uri` of the directory that paths start at.
external Object currentUri();

/// Ends the program with [code].
external Never exit(int code);

/// Throws [exception] with [trace].
external Never throwWith(Object exception, Object trace);
