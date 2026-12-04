// Layouts in memory that compiled code, the runtime and the standard libraries
// share. Each is written once, here.

/// Objects: their class number and flags, then fields. Arrays have their number
/// of elements after their only field, then those.
abstract final class Objects {
  static const classOffset = 0, flagsOffset = 4, headerBytes = 8;
  static const lengthOffset = 16, elementsOffset = 24;

  /// Marks objects that exist from the start of the program, which the
  /// collector leaves alone.
  static const fixedFlag = 4;
}

/// The record of a class: how many references in its fields the collector
/// follows, the word of its kind, then the offsets of those fields, followed
/// by those of the others if it is weak.
abstract final class ClassRecord {
  static const kept = 0, kind = 4, offsets = 8;
}

/// The word of the kind of a class in its record: the kind, whether it is an
/// array of bytes, and the size of its fields above [sizeShift].
abstract final class ClassKinds {
  static const plain = 0, arrays = 1;

  /// Weak kinds, in the order of the compiler's weaknesses.
  static const references = 2, properties = 3, entries = 4, queues = 5;
  static const kindBits = 127, bytesFlag = 128, sizeShift = 8;
}

/// Where a call of a C function leaves what is in registers and on the stack.
///
/// Calls are made from such a block, and what C calls finds one.
abstract final class CallBlock {
  /// The registers for words, for doubles, and for where results go.
  static const words = 0, floats = 64, resultAddress = 128;

  /// The address of the function, and how many bytes of the stack there are,
  /// which are a multiple of 16.
  static const target = 136, stackBytes = 144;

  /// The results in registers for words and for doubles.
  static const resultWords = 160, resultFloats = 176;

  /// What is passed on the stack.
  static const stack = 208;

  /// What can be passed there.
  static const largestStack = 2048;
  static const size = stack + largestStack;
}

/// The functions of C that programs can make.
///
/// As many as there can be at once exist from the start, one after the other.
abstract final class Callbacks {
  static const count = 2048, entryBytes = 8;

  /// A listener receives a copy of the native arguments in its event queue.
  static const listenerBit = 32;

  /// Set for a function that is called later and takes handles, which have
  /// to be kept before the call returns.
  static const handlesBit = 31;

  /// The next call, slot, and call block followed by its stack arguments.
  static const postedNext = 0, postedSlot = 8, postedBlock = 16;
}

/// The ports that C can post to: a lock, the first of them, how many native
/// ports were made, the function of C that frees what C gave with a finalizer,
/// and the last ordinary port number, which all isolates share.
abstract final class NativePorts {
  static const first = 64, made = 72, handleFinalizer = 80, lastIsolate = 88;
  static const bytes = 96;
}

/// One of [NativePorts]: the next one, its number and its inbox, which is
/// tagged with [NativeInbox.tag] for a native port.
abstract final class PortEntry {
  static const next = 0, number = 8, inbox = 16, bytes = 24;
}

/// The inbox of an isolate: a lock, its first and last message, the ends of
/// the pipe that wakes the isolate, its state and a copy of its name.
abstract final class Inbox {
  static const first = 64, last = 72, reading = 80, writing = 88, state = 96;
  static const name = 104, nameBytes = 112, bytes = 120;

  /// Whether it takes messages, and whether there is a byte in the pipe.
  static const isOpen = 1, isWoken = 2;
}

/// A message in an inbox: the next one, the number of its port and its data.
abstract final class InboxMessage {
  static const next = 0, port = 8, data = 16, bytes = 24;

  /// Tells data of messages from C apart from copies of objects.
  static const fromC = 1;
}

/// The inbox of a native port: a lock, what its threads wait on, its first and
/// last message, its handler, its number, whether it is closed, a place for a
/// new thread, how many threads it has, how many of those wait, how many it
/// may have (any number if not above 0) and the function of its threads.
abstract final class NativeInbox {
  static const condition = 64, first = 128, last = 136;
  static const handler = 144, number = 152, closed = 160;
  static const thread = 168, workers = 176, idle = 184;
  static const maxWorkers = 192, workerFunction = 200;
  static const bytes = 208;

  /// What tells these inboxes apart from those of isolates.
  static const tag = 1;
}

/// A copy of a `Dart_CObject`: its bytes, the copy of what it points to, where
/// it was and the copy made before.
abstract final class CObjectCopy {
  static const copied = 48, source = 56, before = 64, bytes = 72;
}

/// The copies of a message: the last one made, and that of the object posted.
abstract final class MessageCopies {
  static const last = 0, root = 8, bytes = 16;
}

/// The bytes where output waits before it is written, which are there even
/// when no memory is left.
const outputBufferBytes = 4096;
