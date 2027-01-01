/// Where the heap has what both the functions in LIR and those in Dart read.
library;

/// Words of the state of a heap: where its arena begins and ends, the grant in
/// use, the bytes of the objects that a collection found, those of them in which
/// there are no references, and the largest arena so far.
const heapStart = 8, heapEnd = 16, heapCursor = 24, heapLimit = 40;
const heapOld = 72, heapUntraced = 128, heapLargest = 152;

/// How much the program may be granted between two collections, and how much of
/// the arena it does without. A collection comes before it uses that too.
const heapBudget = 88, heapIdle = 112;

/// How many live bytes make the next collection a full one, and how many bytes
/// the last one read apart from the objects it marked.
const heapThreshold = 80, heapScanned = 96;

/// All that was granted before the last collection, and how much of that came
/// before the program last needed all that it may use, or less than zero in a
/// frugal program.
const heapGranted = 160, heapNeeded = 168;

/// How many bytes the objects hold elsewhere, and how many make a full
/// collection due.
const heapExternal = 208, heapExternalLimit = 224;

/// Where the arena began to grow for the array being made. What it adds is
/// still zero.
const heapAdded = 120;

/// Where the search for narrow spans goes on. While the grant in use is in a
/// chunk this is the first free span after it instead.
const heapScan = 32;

/// Which rows of the index have a span. Lower rows have higher bits.
const heapRows = 104;

/// Where the work stack of a collection ends, the color of what it finds, and how
/// much it marks before other threads help. The objects with weak references
/// wait from [heapWaiting] on at the other end.
const heapWorkTop = 56, heapEpoch = 64, heapAlone = 176, heapWaiting = 184;

/// How many places the work stack of a thread that helps uses before it gives
/// some back.
const ownPlaces = 256;

/// How often the grant changed, and what is spent of those before it.
const heapGrant = 0, heapSpent = 48;

/// Holds [inChunks] while the grant in use is in a chunk, and else zero. That
/// is more than any budget.
const heapMode = 136, inChunks = 1 << 40;

/// In a program whose new objects go into chunks: the four words of the grant
/// that is not in use, and how many chunks there are, and were at first.
const heapAside = 232, heapChunks = 264, heapArmed = 272;

/// Not zero while no object may move, while a new object may never move, and
/// while new objects stay where they are.
const heapStill = 280, heapFixed = 288, heapRests = 304;

/// What lived after the last full collection, and had been granted before it.
const heapLived = 312, heapGrantedThen = 320;

/// Where the last mark of a collection ends. What follows was granted at once.
const heapLastMark = 296;

/// Not zero if much has died among what lives on. Then the free part of the gap
/// that the moved objects fill, and the first of the other gaps. They are too
/// narrow for the index.
const heapSparse = 328, heapGap = 336, heapGapEnd = 344, heapGaps = 352;

/// What the last collection of chunks read again of objects that had their marks,
/// and by how much the arena grew for chunks although it had enough free space.
const heapReread = 360, heapGrown = 368;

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
/// The one before it is not zero until the program stores a reference there.
const armedPlace = 4, markPlace = 5, countPlace = 16, elementsPlace = 24;

/// Marks tell granules apart. A free span this wide covers a word of them.
const granuleBits = 3, wideBits = 10;

/// A word of marks that starts free, busy, free would name an object of one
/// granule. It tells instead for how many words of marks its object goes on.
const wideMark = 1 << 62;

/// The tables of frames divide the code into slices of 1 << [frameSliceBits]
/// bytes.
const frameSliceBits = 11;

/// The bytes before the ends in the table of how a throw leaves functions.
const unwindHeader = 16;

/// The arena grows by chunks. New objects go into smaller ones.
const chunkBytes = 1 << 16, nookBits = 15;

/// Those take half of what may be allocated between two collections, and at most
/// what the cache next to a processor holds, but more if each collection reads a
/// good part of that again.
const mostNooks = 1 << 9, nearNooks = 1 << 7;

/// Where the index of the wide free spans is in a heap for objects of up to
/// 1 << [bits] bytes. Each power of two has a row of 64 bins. A row is numbered
/// by how many zero bits a size has in front, less than zero, so that a size
/// tells its bin at once. The heads of the bins follow the objects, and a mask
/// for each row follows those. This is where the head of bin 0 would be, and
/// [indexMasks] bytes after it the mask of row 0.
int indexPlace(int bits) => (1 << bits) + (62 - wideBits) * 64 * 8;
int indexMasks(int bits) =>
    (bits - wideBits + 1) * 64 * 8 - (62 - wideBits) * 63 * 8;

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
