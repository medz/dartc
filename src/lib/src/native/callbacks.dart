/// The functions of C that programs can make.
///
/// As many as there can be at once exist from the start, one after the other.
abstract final class Callbacks() {
  static const count = 2048, entryBytes = 8;

  /// A listener receives a copy of the native arguments in its event queue.
  static const listenerBit = 32;

  /// Set for a function that is called later and takes handles, which have
  /// to be kept before the call returns.
  static const handlesBit = 31;

  /// The next call, slot, and register block followed by its stack arguments.
  static const postedNext = 0, postedSlot = 8, postedBlock = 16;
}
