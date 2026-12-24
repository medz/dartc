part of 'system.dart';

/// What comes with the bytes of a message.
final class const ControlMessage(
  final int level,
  final int type,
  final Bytes data,
) {
  static const _rights = 1;

  /// Descriptors for the other side.
  factory handles(List<int> files) {
    final data = Bytes(4 * files.length);
    for (final (i, file) in files.indexed) {
      data.set32(4 * i, file);
    }
    return ControlMessage(SocketLevel.socket, _rights, data);
  }
}

// A `struct cmsghdr` has a size, a level and a type before its data.
int get _controlSize => isDarwin ? 12 : 16;

int _alignControl(int size) {
  final mask = isDarwin ? 3 : 7;
  return size + mask & ~mask;
}

/// A `struct msghdr` with the parts that it points to, all in one block: the
/// header, the place of the data, the control messages and the data.
final class _Message(final int _controlLength, final int _dataLength) {
  static const _headerSize = 56;
  static const _control = _headerSize + 16;

  int get _data => _control + _alignControl(_controlLength + 7);

  late final bytes = Bytes(_data + _dataLength);

  int get _controlLengthPlace => 40;

  /// The address of the header, whose pointers are only good for the next call.
  int prepare() {
    final place = addressOf(bytes);
    bytes
      ..set64(16, place + _headerSize)
      ..set32(24, 1)
      ..set64(_headerSize, place + _data)
      ..set64(_headerSize + 8, _dataLength);
    if (_controlLength > 0) {
      bytes
        ..set64(32, place + _control)
        ..set32(_controlLengthPlace, _controlLength);
    }
    return place;
  }
}

/// Sends [count] bytes from [at] in [bytes] together with [controls].
int sendMessage(
  int socket,
  List<ControlMessage> controls,
  Bytes bytes,
  int at,
  int count,
) {
  var size = 0;
  for (final control in controls) {
    size += _alignControl(_controlSize + control.data.length);
  }
  final message = _Message(size, count);
  final block = message.bytes..copy(message._data, bytes, at, count);
  var place = _Message._control;
  for (final control in controls) {
    final length = _controlSize + control.data.length;
    block
      ..set32(place, length)
      ..set32(place + _controlSize - 8, control.level)
      ..set32(place + _controlSize - 4, control.type)
      ..copy(place + _controlSize, control.data, 0, control.data.length);
    place += _alignControl(length);
  }
  return _retried(() {
    final header = message.prepare();
    return isDarwin
        ? _checked(_sendmsg(socket, header, 0))
        : systemCall(_Call.sendMessage, socket, header, _noSignal);
  });
}

/// Reads up to [count] bytes and what comes with them. Gives the number of
/// bytes or an error.
(int, Bytes, List<ControlMessage>) receiveMessage(int socket, int count) {
  // As many descriptors as Linux allows in a message.
  const mostHandles = 253;
  final message = _Message(_controlSize + 4 * mostHandles, count);
  final block = message.bytes;
  final length = _retried(() {
    final header = message.prepare();
    const closeOnExec = 0x40000000;
    return isDarwin
        ? _checked(_recvmsg(socket, header, 0))
        : systemCall(_Call.receiveMessage, socket, header, closeOnExec);
  });
  if (length < 0) return (length, Bytes(0), const []);
  final data = Bytes(length)..copy(0, block, message._data, length);
  final controls = <ControlMessage>[];
  final end = _Message._control + block.getInt32(message._controlLengthPlace);
  for (var at = _Message._control; at + _controlSize <= end;) {
    final size = block.getInt32(at);
    if (size < _controlSize) break;
    final dataSize = size - _controlSize;
    final control = ControlMessage(
      block.getInt32(at + _controlSize - 8),
      block.getInt32(at + _controlSize - 4),
      Bytes(dataSize)..copy(0, block, at + _controlSize, dataSize),
    );
    controls.add(control);
    if (control.level == SocketLevel.socket &&
        control.type == ControlMessage._rights) {
      for (var i = 0; i + 4 <= dataSize; i += 4) {
        _own(control.data.getInt32(i));
      }
    }
    at += _alignControl(size);
  }
  return (length, data, controls);
}
