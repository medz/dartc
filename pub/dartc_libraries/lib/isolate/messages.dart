part of 'internal.dart';

// A message to a port has the size and the receiver, as every message, then the
// word for its root, the address of the copies and their length, which is 0 if
// the root is no object. Few copies follow at once, and more have memory of their
// own.
const _rootStart = 16;
const _addressStart = 24;
const _lengthStart = 32;
const _copiesStart = 40;
const _mostInside = 1 << 14;

/// A copy of a value that is ready to be sent.
final class _Parcel(Object? value, {bool isLast = false}) {
  final _Copier _copier = _Copier(value, isLast);
  var _word = 0;

  this {
    _word = _copier.run();
  }

  /// Sends it to the receiver [id] of [mailbox], unless its isolate has ended.
  void send(int mailbox, int id) {
    final length = _copier.length, memory = _copier._memory;
    final message = _reserve(mailbox, id, _word, length, memory);
    if (message == 0) {
      _Transferable.refuse(addressOf(_copier.copies), length);
      freeMemory(memory);
    } else {
      if (memory == 0) {
        final address = loadInt64(message + _addressStart);
        Bytes.at(address, length).copy(0, _copier.copies, 0, length);
      }
      _send(mailbox, message, length);
    }
    _copier.leave();
  }

  /// Leaves it to [_LastWord.sendAll]. Gives where it is.
  int keep(_SendPort port, int next) {
    final length = _copier.length;
    final memory = needMemory(_LastWord._bytes), given = _copier._memory;
    final copies = given == 0 ? needMemory(length) : given;
    store64(memory, next);
    store64(memory + 8, port._mailbox);
    store64(memory + 16, port._id);
    store64(memory + 24, _word);
    store64(memory + 32, length);
    store64(memory + 40, copies);
    if (given == 0) {
      Bytes.at(copies, length).copy(0, _copier.copies, 0, length);
    }
    _copier.leave();
    return memory;
  }
}

// These also run when nothing of the heap can be used any more. They must not
// make an object.

void _fill(int address, int copies, int length) =>
    Bytes.at(address, length).copy(0, Bytes.at(copies, length), 0, length);

/// A message to the receiver [id] of [mailbox] with room for [length] bytes, or
/// 0 if nobody would get it. Only the number for commands is less than zero.
/// Many bytes are in [memory], if that is given.
int _reserve(int mailbox, int id, int root, int length, [int memory = 0]) {
  final queue = id < 0 ? controlsOf(mailbox) : mailbox;
  final isInside = length <= _mostInside;
  final message = reserveMessage(queue, _sizeWith(length));
  if (message == 0) return 0;
  store64(message + 8, id);
  store64(message + _rootStart, root);
  store64(
    message + _addressStart,
    isInside
        ? message + _copiesStart
        : memory != 0
        ? memory
        : needMemory(length),
  );
  store64(message + _lengthStart, length);
  return message;
}

int _sizeWith(int length) =>
    _copiesStart + (length <= _mostInside ? length : 0);

void _send(int mailbox, int message, int length) =>
    postMessage(mailbox, message, _sizeWith(length));

/// What the isolate says when it ends, in memory that belongs to nobody: the
/// next of these, a mailbox, a receiver, the word for the root, the length of
/// the copies and where they are.
abstract final class _LastWord() {
  static const _bytes = 48;

  static int next(int word) => loadInt64(word);

  static _SendPort portOf(int word) =>
      _SendPort(loadInt64(word + 8), loadInt64(word + 16));

  /// Sends all from [first] on. This neither takes nor frees memory, since the
  /// stack may have ended inside the allocator.
  static void sendAll(int first) {
    for (var word = first; word != 0; word = next(word)) {
      final mailbox = loadInt64(word + 8), length = loadInt64(word + 32);
      final copies = loadInt64(word + 40);
      final message = _reserve(
        mailbox,
        loadInt64(word + 16),
        loadInt64(word + 24),
        length,
        copies,
      );
      if (message == 0) continue;
      final address = loadInt64(message + _addressStart);
      // Else the message has the memory now.
      address == copies
          ? store64(word + 40, 0)
          : _fill(address, copies, length);
      store64(word + 32, 0);
      _send(mailbox, message, length);
    }
  }

  /// Gives back the memory of all from [first] on.
  static void free(int first) {
    for (var word = first; word != 0;) {
      final after = next(word);
      _free(word);
      word = after;
    }
  }

  static void _free(int word) {
    final copies = loadInt64(word + 40);
    _Transferable.refuse(copies, loadInt64(word + 32));
    freeMemory(copies);
    freeMemory(word);
  }

  /// Those from [first] on that are not for [port].
  static int without(int first, _SendPort port) {
    for (var before = 0, word = first; word != 0; word = next(word)) {
      if (port == portOf(word)) {
        final after = next(word);
        _free(word);
        if (before == 0) return after;
        store64(before, after);
        return first;
      }
      before = word;
    }
    return first;
  }
}

/// Moves [message] to the receiver [id] of [mailbox], which has not ended.
void _forward(int message, int mailbox, int id) {
  final copies = loadInt64(message + _addressStart);
  final length = loadInt64(message + _lengthStart);
  final root = loadInt64(message + _rootStart);
  final moved = _reserve(mailbox, id, root, length, copies);
  final address = loadInt64(moved + _addressStart);
  if (address != copies) _fill(address, copies, length);
  _send(mailbox, moved, length);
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
  if (address != message + _copiesStart) freeMemory(address);
}
