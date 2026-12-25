/// Records, in which everything travels, and what hides them.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-5)
library;

import 'dart:typed_data';

import 'aead.dart';
import 'cipher_suite.dart';
import 'failure.dart';

/// What a record holds.
abstract final class ContentType() {
  static const changeCipherSpec = 20;
  static const alert = 21;
  static const handshake = 22;
  static const applicationData = 23;
}

/// The bytes before what a record holds: its type, a version that no longer
/// says anything, and a length.
const _headerBytes = 5;

/// How many bytes a record may hold.
const longestText = 1 << 14;

const _overflow = TlsFailure(.recordOverflow, 'A record is too long.');

/// Finds the records in what arrives.
final class RecordReader() {
  /// The bytes from [_start] to [_end] are still to be read. A list with room
  /// after them was made here. One without may belong to somebody else.
  var _bytes = Uint8List(0), _start = 0, _end = 0;

  /// The bytes that the longest record of any version takes.
  static const _longest = _headerBytes + longestText + 2048;

  /// Whether no part of a record is left.
  bool get isEmpty => _start == _end;

  /// Takes the next [bytes], which must not change any more.
  void add(Uint8List bytes) {
    final rest = _end - _start, length = rest + bytes.length;
    if (rest == 0) {
      _bytes = bytes;
      _start = 0;
    } else {
      if (_end + bytes.length > _bytes.length) {
        // Small parts of a record then find room, and so do many records that
        // nobody reads yet.
        final room = length < _longest ? _longest : length;
        final joined = Uint8List(rest < _longest ? room : 2 * room)
          ..setRange(0, rest, _bytes, _start);
        _bytes = joined;
        _start = 0;
        _end = rest;
      }
      _bytes.setAll(_end, bytes);
    }
    _end = _start + length;
  }

  /// The next record, or null if it is not all there. After its header follow at
  /// most [limit] bytes.
  Uint8List? next(int limit) {
    if (isEmpty) return null;
    // A server that knows nothing of TLS may wait for more after its answer.
    if (_bytes[_start] >> 2 != ContentType.changeCipherSpec >> 2) {
      throw const TlsFailure(
        .unexpectedMessage,
        'The other side does not speak TLS.',
      );
    }
    if (_end - _start < _headerBytes) return null;
    final length = _bytes[_start + 3] << 8 | _bytes[_start + 4];
    if (length > limit) throw _overflow;
    final start = _start, end = start + _headerBytes + length;
    if (end > _end) return null;
    _start = end;
    return Uint8List.sublistView(_bytes, start, end);
  }
}

/// Makes the records of one direction, or reads them.
sealed class Protection() {
  /// How many bytes may follow the header of a record.
  int get limit;

  /// How many records were made or read.
  int get count => _count;
  var _count = 0;

  /// The record that holds [text], of at most [longestText] bytes.
  Uint8List seal(int type, Uint8List text);

  /// The type of what [record] holds, and what it holds.
  (int, Uint8List) open(Uint8List record);

  /// Overwrites the key.
  void clear();

  /// Writes the header of a record with [length] bytes to [bytes].
  static void _describe(Uint8List bytes, int type, int length) => bytes
    ..[0] = type
    ..[1] = 3
    ..[2] = 3
    ..[3] = length >> 8
    ..[4] = length & 255;
}

/// No protection, before there is a key.
final class Unprotected() extends Protection {
  @override
  int get limit => longestText;

  @override
  Uint8List seal(int type, Uint8List text) {
    final record = Uint8List(_headerBytes + text.length);
    Protection._describe(record, type, text.length);
    record.setAll(_headerBytes, text);
    // Old servers want to see this version in the first record.
    if (_count++ == 0) record[2] = 1;
    return record;
  }

  @override
  (int, Uint8List) open(Uint8List record) {
    _count++;
    return (record[0], Uint8List.sublistView(record, _headerBytes));
  }

  @override
  void clear() {}
}

/// Protection by a cipher, whose nonces follow from the number of the record.
sealed class _Encryption(final Aead _aead, final Uint8List _start)
    extends Protection {
  final _nonce = Uint8List(Aead.nonceBytes);

  /// The nonce of the next record: [_start], with the number of the record
  /// combined into its end.
  Uint8List _next() {
    final number = _count++;
    _nonce.setAll(0, _start);
    ByteData.sublistView(_nonce)
      ..setUint32(4, _nonceWord(4) ^ number >> 32)
      ..setUint32(8, _nonceWord(8) ^ number & 0xffffffff);
    return _nonce;
  }

  int _nonceWord(int at) => ByteData.sublistView(_nonce).getUint32(at);

  static const _broken = TlsFailure(
    .badRecordMac,
    'A record was changed on its way.',
  );

  @override
  void clear() {
    _aead.clear();
    _start.fillRange(0, _start.length, 0);
    _nonce.fillRange(0, _nonce.length, 0);
  }
}

/// The protection of TLS 1.3, which also hides the type of a record.
final class Protection13(
  /// The key and the first nonce, which are not to be used otherwise.
  Uint8List key,
  Uint8List start,
  Cipher cipher,
) extends _Encryption {
  this : super(cipher.use(key), start);

  @override
  int get limit => longestText + 256;

  @override
  Uint8List seal(int type, Uint8List text) {
    const at = 8, start = at - _headerBytes;
    final length = text.length + 1;
    final room = Uint8List(at + Aead.roomFor(length))..setAll(at, text);
    room[at + text.length] = type;
    final header = Uint8List.sublistView(room, start, at);
    const hidden = ContentType.applicationData;
    Protection._describe(header, hidden, length + Aead.tagBytes);
    _aead.sealIn(_next(), header, Uint8List.sublistView(room, at), length);
    return Uint8List.sublistView(room, start, at + length + Aead.tagBytes);
  }

  @override
  (int, Uint8List) open(Uint8List record) {
    final text = _aead.open(
      _next(),
      Uint8List.sublistView(record, 0, _headerBytes),
      Uint8List.sublistView(record, _headerBytes),
    );
    if (text == null) throw _Encryption._broken;
    if (text.length > longestText + 1) throw _overflow;
    // Zeros may follow the type.
    var end = text.length - 1;
    while (end >= 0 && text[end] == 0) {
      end--;
    }
    if (end < 0) {
      throw const TlsFailure(.unexpectedMessage, 'A record has no type.');
    }
    return (text[end], Uint8List.sublistView(text, 0, end));
  }
}

/// The protection of TLS 1.2.
/// [RFC 5288](https://www.rfc-editor.org/rfc/rfc5288),
/// [RFC 7905](https://www.rfc-editor.org/rfc/rfc7905)
final class Protection12(
  /// The key and the start of the nonces, which are not to be used otherwise.
  Uint8List key,
  Uint8List start,
  Cipher cipher,
) extends _Encryption {
  /// AES-GCM has a secret start of four bytes. The rest of a nonce is in the
  /// record.
  final _given = Aead.nonceBytes - startBytes(cipher);

  this : super(cipher.use(key), Uint8List(Aead.nonceBytes)..setAll(0, start));

  /// The bytes of the start of the nonces that the keys come with.
  static int startBytes(Cipher cipher) =>
      cipher == .chaCha20 ? Aead.nonceBytes : 4;

  @override
  int get limit => longestText + 2048;

  /// What the tag covers besides the text of [length] bytes: the number of the
  /// record, which is the next one, and its header with that length.
  Uint8List _additional(int type, int length) {
    final bytes = Uint8List(8 + _headerBytes);
    ByteData.sublistView(bytes).setUint64(0, _count);
    Protection._describe(Uint8List.sublistView(bytes, 8), type, length);
    return bytes;
  }

  @override
  Uint8List seal(int type, Uint8List text) {
    final at = 8 + _given, start = 8 - _headerBytes, length = text.length;
    final room = Uint8List(at + Aead.roomFor(length))..setAll(at, text);
    Protection._describe(
      Uint8List.sublistView(room, start),
      type,
      _given + length + Aead.tagBytes,
    );
    final additional = _additional(type, length), nonce = _next();
    room.setRange(8, at, nonce, Aead.nonceBytes - _given);
    _aead.sealIn(nonce, additional, Uint8List.sublistView(room, at), length);
    return Uint8List.sublistView(room, start, at + length + Aead.tagBytes);
  }

  @override
  (int, Uint8List) open(Uint8List record) {
    final at = _headerBytes + _given;
    final length = record.length - at - Aead.tagBytes;
    if (length < 0) throw _Encryption._broken;
    final additional = _additional(record[0], length), nonce = _next();
    nonce.setRange(Aead.nonceBytes - _given, Aead.nonceBytes, record, 5);
    final text = _aead.open(
      nonce,
      additional,
      Uint8List.sublistView(record, at),
    );
    if (text == null) throw _Encryption._broken;
    if (length > longestText) throw _overflow;
    return (record[0], text);
  }
}
