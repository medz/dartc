/// Where the heap has what both the functions in LIR and those in Dart read.
library;

/// Words of the state of a heap: where its arena begins, the grant in use, the
/// bytes of the objects that a collection found, and those of them in which
/// there are no references.
const heapStart = 8, heapCursor = 24, heapLimit = 40, heapOld = 72;
const heapUntraced = 128;

/// In an object, the byte that is not zero once a collection found it. In an
/// array, its count and its first element.
const markPlace = 5, countPlace = 16, elementsPlace = 24;

/// Marks tell granules apart. A free span this wide covers a word of them.
const granuleBits = 3, wideBits = 10;

/// The tables of frames divide the code into slices of 1 << [frameSliceBits]
/// bytes.
const frameSliceBits = 11;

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
