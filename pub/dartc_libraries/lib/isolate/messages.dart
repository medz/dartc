part of 'internal.dart';

// A message to a port has the size and the receiver, as every message, then the
// word for its root, the address of the copies and their length. Few copies
// follow at once, and more have memory of their own.
const _rootStart = 16;
const _addressStart = 24;
const _lengthStart = 32;
const _copiesStart = 40;
const _mostInside = 1 << 14;

/// The receiver of the commands for an isolate.
const _controlId = -1;

/// A copy of a value that is ready to be sent.
final class _Parcel(Object? value) {
  final _Copier _copier = _Copier(value);
  late final int _word;

  this {
    _word = _copier.run();
  }

  /// Sends it to the receiver [id] of [mailbox], unless its isolate has ended.
  void send(int mailbox, int id) =>
      _post(mailbox, id, _word, _copier.copies, _copier.length);

  /// Leaves it to [_LastWord.sendAll]. Gives where it is.
  int keep(_SendPort port, int next) {
    final length = _copier.length;
    final memory = allocateMemory(_LastWord._start + length);
    if (memory == 0) throw const OutOfMemoryError();
    store64(memory, next);
    store64(memory + 8, port._mailbox);
    store64(memory + 16, port._id);
    store64(memory + 24, _word);
    store64(memory + 32, length);
    Bytes.at(
      memory + _LastWord._start,
      length,
    ).copy(0, _copier.copies, 0, length);
    return memory;
  }
}

// These also run when nothing of the heap can be used any more. They must not
// make an object.

void _post(int mailbox, int id, int root, Bytes copies, int length) {
  final queue = id == _controlId ? controlsOf(mailbox) : mailbox;
  final isInside = length <= _mostInside;
  final size = _copiesStart + (isInside ? length : 0);
  final message = reserveMessage(queue, size);
  if (message == 0) return _Transferable.refuse(addressOf(copies), length);
  final address = isInside ? message + _copiesStart : mapMemory(length);
  Bytes.at(address, length).copy(0, copies, 0, length);
  store64(message + 8, id);
  store64(message + _rootStart, root);
  store64(message + _addressStart, address);
  store64(message + _lengthStart, length);
  postMessage(mailbox, message, size);
}

/// What the isolate says when it ends, in memory that belongs to nobody: the
/// next of these, a mailbox, a receiver, the word for the root and the length of
/// the copies, which follow.
abstract final class _LastWord() {
  static const _start = 40;

  static int next(int word) => loadInt64(word);

  static _SendPort portOf(int word) =>
      _SendPort(loadInt64(word + 8), loadInt64(word + 16));

  /// Sends all from [first] on. Their memory stays, since the stack may have
  /// ended inside the allocator.
  static void sendAll(int first) {
    for (var word = first; word != 0; word = next(word)) {
      final length = loadInt64(word + 32);
      _post(
        loadInt64(word + 8),
        loadInt64(word + 16),
        loadInt64(word + 24),
        Bytes.at(word + _start, length),
        length,
      );
    }
  }

  /// Gives back the memory of all from [first] on.
  static void free(int first) {
    for (var word = first; word != 0;) {
      final after = next(word);
      freeMemory(word);
      word = after;
    }
  }

  /// Those from [first] on that are not for [port].
  static int without(int first, _SendPort port) {
    for (var before = 0, word = first; word != 0; word = next(word)) {
      if (port == portOf(word)) {
        final after = next(word);
        _Transferable.refuse(word + _start, loadInt64(word + 32));
        freeMemory(word);
        if (before == 0) return after;
        store64(before, after);
        return first;
      }
      before = word;
    }
    return first;
  }
}

Object? _open(int message) {
  final address = loadInt64(message + _addressStart);
  final root = loadInt64(message + _rootStart);
  final value = receivesFromC() && root == _isFromC
      ? _CReader(address, isDelivered: true).read()
      : _restore(address, loadInt64(message + _lengthStart), root);
  _discard(message);
  return value;
}

/// Frees what a [message] took that nobody takes from it, or gives it back to C.
void _refuse(int message) {
  final address = loadInt64(message + _addressStart);
  receivesFromC() && loadInt64(message + _rootStart) == _isFromC
      ? _CReader(address, isDelivered: false).read()
      : _Transferable.refuse(address, loadInt64(message + _lengthStart));
  _discard(message);
}

/// Frees what [message] has besides its own memory.
void _discard(int message) {
  final address = loadInt64(message + _addressStart);
  if (address != message + _copiesStart) {
    unmapMemory(address, loadInt64(message + _lengthStart));
  }
}
