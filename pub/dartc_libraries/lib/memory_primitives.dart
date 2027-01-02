part of 'primitives.dart';

/// Memory of C, which stays until [freeMemory]. C calls that at [freeFunction].
external int allocateMemory(int bytes);
external void freeMemory(int address);
external int freeFunction();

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

/// Moves [count] bytes between addresses, where they may overlap.
external void moveBytes(int to, int from, int count);

/// Writes the low byte of [byte] to each of [count] bytes.
external void fillBytes(int at, int byte, int count);

/// Stores [value] at the [address] of a word that eight divides if [expected]
/// is there. Gives what was there. Another thread that finds the value with
/// this also finds everything written before it.
external int compareExchange(int address, int expected, int value);

/// The word at [address], which eight divides. Who finds the value of a
/// [compareExchange] or a [storeShared] with this also finds everything written before it. No such
/// read comes before an earlier [compareExchange] of the same thread.
///
/// Both can also have only the low [bytes] of a word, a constant that divides the
/// address. The others are zero.
external int loadShared(int address, [int bytes = 8]);
external void storeShared(int address, int value, [int bytes = 8]);
