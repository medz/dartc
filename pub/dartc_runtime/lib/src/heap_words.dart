/// Where the heap has what both the functions in LIR and those in Dart read.
library;

/// Words of the state of a heap: where its arena begins and ends, the grant in
/// use, the bytes of the objects that a collection found, those of them in which
/// there are no references, and the largest arena so far.
const heapStart = 8, heapEnd = 16, heapCursor = 24, heapLimit = 40;
const heapOld = 72, heapUntraced = 128, heapLargest = 152;

/// In an object, the byte that is not zero once a collection found it. In an
/// array, its count and its first element.
const markPlace = 5, countPlace = 16, elementsPlace = 24;

/// Marks tell granules apart. A free span this wide covers a word of them.
const granuleBits = 3, wideBits = 10;

/// The tables of frames divide the code into slices of 1 << [frameSliceBits]
/// bytes.
const frameSliceBits = 11;

/// The bytes before the ends in the table of how a throw leaves functions.
const unwindHeader = 16;

/// The arena grows by chunks. New objects go into smaller ones.
const chunkBytes = 1 << 16, nookBits = 15;

/// How far from its start the marks of a heap for objects of up to
/// 1 << [bits] bytes end, which run backwards.
int marksEnd(int bits) =>
    (1 << bits) +
    (1 << bits - granuleBits - 3) +
    chunkBytes +
    (1 << bits - nookBits + 2) +
    (1 << 16);
