/// The messages of a handshake, and the fields that they consist of.
/// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-3)
library;

import 'dart:typed_data';

import 'failure.dart';
import 'input.dart';

/// What a message is for.
abstract final class MessageType() {
  /// In TLS 1.2.
  static const helloRequest = 0;
  static const clientHello = 1;
  static const serverHello = 2;
  static const newSessionTicket = 4;
  static const encryptedExtensions = 8;
  static const certificate = 11;

  /// In TLS 1.2.
  static const serverKeyExchange = 12;
  static const certificateRequest = 13;

  /// In TLS 1.2.
  static const serverHelloDone = 14;
  static const certificateVerify = 15;

  /// In TLS 1.2.
  static const clientKeyExchange = 16;
  static const finished = 20;
  static const keyUpdate = 24;

  /// What stands for the first message where the server asked for another.
  static const messageHash = 254;
}

/// The bytes before the fields of a message: its type and its length.
const messageHeader = 4;

/// How many bytes a message may have. Certificates are the longest, and some
/// servers list all signers that they know.
const _longest = 1 << 17;

/// The next message of [input], which holds what records held, or null if it is
/// not all there.
Uint8List? nextMessage(Input input) {
  if (input.length < messageHeader) return null;
  final length = input[1] << 16 | input[2] << 8 | input[3];
  if (length > _longest) {
    throw const TlsFailure(.illegalParameter, 'A message is too long.');
  }
  return input.take(messageHeader + length);
}

const malformedMessage = TlsFailure(.decodeError, 'A message is malformed.');

/// Reads fields one after the other. What is not there throws
/// [malformedMessage].
final class FieldReader(final Uint8List _bytes) {
  var _at = 0;

  /// Reads the fields of the whole [message].
  factory of(Uint8List message) =>
      FieldReader(Uint8List.sublistView(message, messageHeader));

  bool get isEmpty => _at == _bytes.length;

  /// Checks that nothing follows.
  void close() {
    if (!isEmpty) throw malformedMessage;
  }

  /// The next [count] bytes.
  Uint8List take(int count) {
    final start = _at, end = start + count;
    if (end > _bytes.length) throw malformedMessage;
    _at = end;
    return Uint8List.sublistView(_bytes, start, end);
  }

  /// The number in the next [bytes] bytes.
  int number(int bytes) {
    var number = 0;
    for (final byte in take(bytes)) {
      number = number << 8 | byte;
    }
    return number;
  }

  /// The bytes after their number, which has [lengthBytes] bytes itself.
  Uint8List list(int lengthBytes) => take(number(lengthBytes));

  /// The fields in the next [list].
  FieldReader part(int lengthBytes) => FieldReader(list(lengthBytes));

  /// The next extensions, by their type.
  Map<int, Uint8List> extensions() {
    final all = part(2), found = <int, Uint8List>{};
    while (!all.isEmpty) {
      final type = all.number(2);
      if (found.containsKey(type)) {
        throw const TlsFailure(
          .illegalParameter,
          'A message has the same extension twice.',
        );
      }
      found[type] = all.list(2);
    }
    return found;
  }
}

/// The [bytes] bytes of [number].
List<int> field(int bytes, int number) => [
  for (var i = bytes - 1; i >= 0; i--) number >> 8 * i & 255,
];

/// [content] after its length, which has [lengthBytes] bytes.
List<int> sized(int lengthBytes, List<int> content) {
  if (content.length >> 8 * lengthBytes > 0) {
    throw const TlsFailure(
      .internalError,
      'A message has no room for all that it should say.',
    );
  }
  return [...field(lengthBytes, content.length), ...content];
}

/// A message with [content].
Uint8List message(int type, List<int> content) =>
    Uint8List.fromList([type, ...sized(3, content)]);
