/// What the runtime needs of the machine it runs on.
///
/// Calls of the functions below become single operations in compiled programs.
external int load64(int address);
external void store64(int address, int value);
external int load32(int address);
external int load32Signed(int address);
external void store32(int address, int value);

/// Zeroed memory, or 0 if there is none.
external int mapMemory(int bytes);
external void unmapMemory(int address, int bytes);

/// Sets [bytes] from [address] to zero.
external void zeroMemory(int address, int bytes);
external Never trap();

external int load8(int address);
external void store8(int address, int value);

/// [dividend] ~/ [divisor], where [divisor] is not 0, which cannot throw.
external int divide(int dividend, int divisor);

/// How many low bits of [word], which is not 0, are zero.
external int trailingZeros(int word);

/// 4096 bytes that are there even when no memory is left.
external int outputBuffer();

/// Writes [count] bytes at [address] to a file.
external void write(int file, int address, int count);

/// Writes [value], which is finite, with [digits] significant digits, at
/// [address], followed by a byte 0. It looks like `1.25`, `12.5` or
/// `1.25e+30`.
external void formatDouble(double value, int digits, int address);

/// Reads a number like [formatDouble] writes it.
external double parseDouble(int address);

/// Continues at [code] in the function whose frame is at [frame], which then
/// finds the exception and its trace.
external Never resume(int frame, int code, Object exception, Object trace);

/// The frame of the function calling.
external int frameAddress();

/// Where the program's code starts.
external int codeStart();

/// The encoded stack maps of the program's calls.
external int stackMaps();

/// The encoded places in the source of the program's calls, or 0 where
/// there are no frames.
external int sourcePlaces();

/// Where the 16 bytes that identify the program are, or 0 where there is
/// none, as when it is not compiled.
external int buildIdentity();

/// The encoded places where calls that throw continue.
external int handlers();

/// A 32-bit word for each class, giving where its record is in the table.
/// A record is the number of its references, what kind it is, and the offsets
/// of the former. Kinds that are weak have others after these.
external int classTable();

/// The global variables that hold references.
external int globalRoots();
external int globalRootCount();

/// Where calls of C functions are prepared, and the call of one from there.
external int callBlock();
external void callNative(int block);

/// Where the frame of the innermost call of a C function is, or 0. The frame
/// of the one before is 8 bytes below it.
external int nativeFrame();

/// Whether to collect before every allocation, to find mistakes.
external bool collectsAlways();

/// The number of the class of [object], and where it is.
external int classNumber(Object object);
external int addressOf(Object object);

/// Whether [a] and [b] are at the same place.
external bool isSame(Object? a, Object? b);
