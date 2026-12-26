/// Records, in which everything travels, and what hides them.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-5)
library;

import 'dart:typed_data';

import 'aead.dart';
import 'cipher_suite.dart';
import 'failure.dart';
import 'input.dart';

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

/// The next record of what arrived, or null if it is not all there. After its
/// header follow at most [limit] bytes.
Uint8List? nextRecord(Input input, int limit) {
  if (input.length == 0) return null;
  // A server that knows nothing of TLS may wait for more after its answer.
  if (input[0] >> 2 != ContentType.changeCipherSpec >> 2) {
    throw const TlsFailure(
      .unexpectedMessage,
      'The other side does not speak TLS.',
    );
  }
  if (input.length < _headerBytes) return null;
  final length = input[3] << 8 | input[4];
  if (length > limit) throw _overflow;
  return input.take(_headerBytes + length);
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

  /// Whether [record] is the next one, which [open] can still open then.
  bool fits(Uint8List record) => false;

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
final class Unprotected({
  /// Whether the first record names an old version, which old servers want to
  /// see there.
  final bool _beginsOld = false,
}) extends Protection {
  @override
  int get limit => longestText;

  @override
  Uint8List seal(int type, Uint8List text) {
    final record = Uint8List(_headerBytes + text.length);
    Protection._describe(record, type, text.length);
    record.setAll(_headerBytes, text);
    if (_count++ == 0 && _beginsOld) record[2] = 1;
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
    const at = 16, start = at - _headerBytes;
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
  bool fits(Uint8List record) {
    final text = _open(record);
    _count--;
    return text != null;
  }

  Uint8List? _open(Uint8List record) => _aead.open(
    _next(),
    Uint8List.sublistView(record, 0, _headerBytes),
    Uint8List.sublistView(record, _headerBytes),
  );

  @override
  (int, Uint8List) open(Uint8List record) {
    if (record[0] != ContentType.applicationData) {
      throw const TlsFailure(
        .unexpectedMessage,
        'The other side does not protect what it sends.',
      );
    }
    final text = _open(record);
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
    const at = 16;
    final given = at - _given, start = given - _headerBytes;
    final length = text.length;
    final room = Uint8List(at + Aead.roomFor(length))..setAll(at, text);
    Protection._describe(
      Uint8List.sublistView(room, start),
      type,
      _given + length + Aead.tagBytes,
    );
    final additional = _additional(type, length), nonce = _next();
    room.setRange(given, at, nonce, Aead.nonceBytes - _given);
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
