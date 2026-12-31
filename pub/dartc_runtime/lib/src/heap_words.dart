/// Where the heap has what both the functions in LIR and those in Dart read.
library;

/// Words of the state of a heap: where its arena begins and ends, the grant in
/// use, the bytes of the objects that a collection found, those of them in which
/// there are no references, and the largest arena so far.
const heapStart = 8, heapEnd = 16, heapCursor = 24, heapLimit = 40;
const heapOld = 72, heapUntraced = 128, heapLargest = 152;

/// How often the grant changed, and what is spent of those before it.
const heapGrant = 0, heapSpent = 48;

/// Holds [inChunks] while the grant in use is in a chunk, and else zero. That
/// is more than any budget.
const heapMode = 136, inChunks = 1 << 40;

/// In a program whose new objects go into chunks: the four words of the grant
/// that is not in use, and how many chunks there are, and were at first.
const heapAside = 232, heapChunks = 264;

/// Not zero while a new object may never move.
const heapFixed = 288;

/// Not zero if much has died among what lives on. Then the free part of the gap
/// that the moved objects fill, and the first of the other gaps. They are too
/// narrow for the index.
const heapSparse = 328, heapGap = 336, heapGapEnd = 344, heapGaps = 352;

/// The addresses of the chunks.
const heapNooks = 376;

/// A larger object does not go into a gap, and one larger than the other is not
/// worth a copy.
const mostInGap = 1 << 8, mostMoved = 1 << 13;

/// The shortest span that is worth a search. An object in a shorter one than a
/// line of the cache shares it with others anyway.
const shortestSpan = 64;

/// In the header of an object, whether its hash was taken. If it moved after
/// that, the byte before has the place of its former address in words.
const hashPlace = 6, hashedPlace = 7;

/// What memory without an object holds in a program that tests the collector.
/// No object has such an address.
const spoiled = 0x0bad0bad0bad0ba8;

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

/// How far from its start a heap for objects of up to 1 << [bits] bytes has a
/// word for each chunk, which is zero unless new objects go there, and else one
/// more than the objects that stay.
int nooksPlace(int bits) => (1 << bits) + (1 << 14);

/// How far from its start the marks of a heap for objects of up to
/// 1 << [bits] bytes end, which run backwards.
int marksEnd(int bits) =>
    (1 << bits) +
    (1 << bits - granuleBits - 3) +
    chunkBytes +
    (1 << bits - nookBits + 2) +
    (1 << 16);
