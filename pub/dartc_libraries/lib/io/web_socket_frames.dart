part of 'io.dart';

/// The kinds of frames of a web socket.
/// [RFC 6455, 5.2](https://www.rfc-editor.org/rfc/rfc6455#section-5.2)
abstract final class _Opcode() {
  static const int continuation = 0;
  static const int text = 1;
  static const int binary = 2;
  static const int close = 8;
  static const int ping = 9;
  static const int pong = 10;
}

/// The peer broke the rules of web sockets, so that the connection ends with
/// [code].
final class const _WebSocketFailure(final int code, final String reason)
    implements Exception;

/// Changes [data] in place with the four bytes of [mask], of which [turn] were
/// used before.
void _mask(Uint8List data, int mask, int turn) {
  var i = 0;
  void one() {
    data[i] ^= mask >>> ((i + turn & 3) << 3) & 0xff;
    i++;
  }

  while (i < data.length && data.offsetInBytes + i & 7 != 0) {
    one();
  }
  final rotation = (i + turn & 3) << 3;
  final word = (mask >>> rotation | mask << 32 - rotation) & 0xffffffff;
  final words = data.length - i >> 3;
  if (words > 0) {
    final wide = Uint64List.sublistView(data, i, i + (words << 3));
    final pair = word << 32 | word;
    for (var j = 0; j < words; j++) {
      wide[j] ^= pair;
    }
    i += words << 3;
  }
  while (i < data.length) {
    one();
  }
}

/// A frame with all of [content], which a client masks.
Uint8List _frameOf(
  int opcode,
  List<int> content, {
  required int? mask,
  bool isCompressed = false,
}) {
  final length = content.length;
  final lengthBytes = length < 126
      ? 0
      : length < 1 << 16
      ? 2
      : 8;
  final start = 2 + lengthBytes + (mask == null ? 0 : 4);
  final frame = Uint8List(start + length);
  final view = ByteData.sublistView(frame);
  frame[0] = 0x80 | (isCompressed ? 0x40 : 0) | opcode;
  frame[1] =
      (mask == null ? 0 : 0x80) |
      switch (lengthBytes) {
        0 => length,
        2 => 126,
        _ => 127,
      };
  if (lengthBytes == 2) view.setUint16(2, length);
  if (lengthBytes == 8) view.setInt64(2, length);
  frame.setRange(start, frame.length, content);
  if (mask != null) {
    view.setUint32(start - 4, mask, Endian.little);
    _mask(Uint8List.sublistView(frame, start), mask, 0);
  }
  return frame;
}

/// Reads the frames that come in any parts.
final class _FrameReader(
  /// Whether the other side is a client, which has to mask its frames.
  final bool _isServer,

  /// What makes messages smaller, if both sides agreed on that.
  final _Deflate? _deflate,

  /// The most bytes of a message.
  final int _most,

  /// Takes a message, which is a text or bytes, or the content of a frame that
  /// controls the connection.
  final void Function(int opcode, Object content) _onMessage,
) {
  // The start of a frame, which has up to 14 bytes.
  final _start = Uint8List(14);
  var _count = 0;
  var _needed = 2;

  // The frame that is read, and what is left of it.
  var _opcode = 0;
  var _isFinal = false;
  var _hasMask = false;
  var _key = 0;
  var _turn = 0;
  var _left = 0;

  // The message that the frame belongs to.
  int? _message;
  var _isCompressed = false;
  final _content = BytesBuilder(copy: false);
  final _control = BytesBuilder(copy: false);

  bool get _isControl => _opcode >= _Opcode.close;

  /// Reads [data], which nobody else uses.
  void add(Uint8List data) {
    var at = 0;
    while (at < data.length) {
      if (_count < _needed) {
        _start[_count++] = data[at++];
        if (_count == 2) _readFlags();
        if (_count < _needed) continue;
        _readLength();
      } else {
        final end = min(data.length, at + _left);
        final part = Uint8List.sublistView(data, at, end);
        if (_hasMask) _mask(part, _key, _turn);
        _turn = _turn + part.length & 3;
        _left -= part.length;
        (_isControl ? _control : _content).add(part);
        at = end;
      }
      if (_left == 0) _endFrame();
    }
  }

  static Never _fail(
    String reason, [
    int code = WebSocketStatus.protocolError,
  ]) => throw _WebSocketFailure(code, reason);

  void _readFlags() {
    final first = _start[0];
    _isFinal = first & 0x80 != 0;
    _opcode = first & 0xf;
    final isCompressed = first & 0x40 != 0;
    final length = _start[1] & 0x7f;
    _hasMask = _start[1] & 0x80 != 0;
    if (first & 0x30 != 0) _fail('Reserved bits');
    if (_hasMask != _isServer) _fail('Wrong use of a mask');
    if (_isControl) {
      if (_opcode > _Opcode.pong) _fail('Unknown frame');
      if (!_isFinal || length > 125 || isCompressed) {
        _fail('Invalid control frame');
      }
    } else if (_opcode == _Opcode.continuation) {
      if (_message == null || isCompressed) _fail('Nothing to continue');
    } else {
      if (_opcode > _Opcode.binary) _fail('Unknown frame');
      if (_message != null) _fail('A message within a message');
      if (isCompressed && _deflate == null) _fail('Compression was not agreed');
      _message = _opcode;
      _isCompressed = isCompressed;
    }
    _needed =
        2 +
        switch (length) {
          126 => 2,
          127 => 8,
          _ => 0,
        } +
        (_hasMask ? 4 : 0);
  }

  void _readLength() {
    final view = ByteData.sublistView(_start);
    _left = switch (_start[1] & 0x7f) {
      126 => view.getUint16(2),
      127 => view.getInt64(2),
      final length => length,
    };
    if (_left < 0) _fail('Invalid length');
    if (!_isControl && _content.length + _left > _most) _refuseSize();
    if (_hasMask) _key = view.getUint32(_needed - 4, Endian.little);
    _turn = 0;
  }

  static Never _refuseSize() => _fail('The message is too long');

  void _endFrame() {
    _count = 0;
    _needed = 2;
    if (_isControl) return _onMessage(_opcode, _control.takeBytes());
    if (!_isFinal) return;
    var content = _content.takeBytes();
    if (_isCompressed) content = _deflate!.inflate(content, _most);
    final kind = _message!;
    _message = null;
    _onMessage(kind, kind == _Opcode.text ? _textFrom(content) : content);
  }

  static String _textFrom(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      _fail('Invalid UTF-8', WebSocketStatus.invalidFramePayloadData);
    }
  }
}
