/// Where the block of an isolate and what the isolates share have what the
/// functions in LIR and those in Dart read.
library;

/// The first words of a block: the mailbox, which is zero for the first isolate,
/// the memory that the block is in, the frame of the thread's first function,
/// what the thread runs, what an exhausted stack runs and the stack that the
/// system does not free.
const isolateMailbox = 0, isolateMapping = 8, isolateStackBase = 16;
const isolateBody = 24, isolateAbandon = 32, isolateStack = 40;

/// The record of the worker of a library, and the state of the heap.
const isolateRecord = 64, isolateHeap = 72;

/// The object that is caught, and the frames that wait for C to return.
const isolateCaught = 48, isolateSuspended = 56;

/// Among the words that all isolates share: one more than the key of the
/// threads, the block and the stack that the next isolate can have, and the
/// workers of a library that nobody has waited for.
const sharedKey = 8, spareBlock = 24, spareStack = 40, sharedWorkers = 80;

/// What follows in a library: how many of the workers have begun to end, the
/// isolates of the host, whether the library is gone, the functions for C that
/// isolates left, and one more than the key whose value holds the image.
const workersLeaving = 88, libraryHosts = 96, sharedGone = 104;
const sharedImageKey = 120;

/// What a thread of macOS says about the stack that it leaves.
const leftThread = 0, leftStack = 8;

/// A record of a worker has its thread, whether it has begun to end, the next
/// one, and the image that it holds. The library sets the second.
const workerLeaving = 8, workerNext = 16, workerImage = 24;
const workerRecordBytes = 32;

/// What each new isolate of a program needs: the bytes to map, half of which is
/// a power of two and its block, one less than that, the bytes that it clears of
/// a block that another left, from the stack base on, where its variables are, and what they take if some
/// do not start with zeros. What these start with comes after that.
const templateMapping = 0, templateLast = 8, templateCleared = 16;
const templatePlace = 24, templateCount = 32, templateStart = 40;

/// As much as the first thread has by default.
const isolateStackBytes = 8 << 20;

/// At the low end of each stack that the program maps for a thread.
const stackGuardBytes = 64 * 1024;

/// Enough for a kernel frame with every vector register on all targets.
const signalStackBytes = 64 * 1024;
