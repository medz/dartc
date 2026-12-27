/// What both sides send each other in a connection, apart from what it means.
library;

import 'dart:typed_data';

import 'failure.dart';
import 'input.dart';
import 'message.dart';
import 'record.dart';

/// Turns records into messages, texts and alerts, and those into records.
final class Channel({required bool isClient}) {
  /// Records, and what those hold of messages.
  final _arrived = Input(), _messages = Input();
  Protection _reading = Unprotected(),
      _writing = Unprotected(beginsOld: isClient);
  final _output = <Uint8List>[];

  /// Whether the other side may send records that say nothing, which devices
  /// between both sides expect, and whether this side has to send one.
  /// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#appendix-E.4)
  var dropsChanges = isClient, owesChange = false;

  var _hasDropped = false;

  /// How many bytes of text to skip that no key of this connection protects.
  var _early = 0;

  /// Skips text that the client protects with a key of a former connection,
  /// until something has a key that this side knows. No server lets more than
  /// this follow without an answer.
  /// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4.3.10)
  void skipEarlyText() => _early = 1 << 15;

  /// How much arrived since the last text of either side that led nowhere.
  var _idle = 0;

  /// Whether this side has said that nothing more follows.
  bool get isClosed => _isClosed;
  var _isClosed = false;

  /// The bytes of the last record, or one before the first.
  var _usual = 1;

  /// How many bytes, at most [most], end a record together with those that have
  /// arrived, if all are as long as the last one.
  int wholeRecords(int most) {
    final count = most ~/ _usual * _usual - _arrived.length;
    return count > 0 ? count : most;
  }

  /// Takes what the network brought.
  void add(Uint8List bytes) => _arrived.add(bytes);

  /// Whether all that arrived is whole, so that nothing is known to follow.
  bool get isWhole => _arrived.length == 0 && _messages.length == 0;

  /// What to send, or null if there is nothing.
  Uint8List? takeOutput() {
    if (_output.isEmpty) return null;
    if (_output.length == 1) return _output.removeLast();
    final all = BytesBuilder(copy: false);
    _output.forEach(all.add);
    _output.clear();
    return all.takeBytes();
  }

  /// The type of what arrived next, and a whole message, an alert, or a part of
  /// the text. Null if more has to arrive.
  (int, Uint8List)? next() {
    while (true) {
      final message = nextMessage(_messages);
      if (message != null) return (ContentType.handshake, message);
      final record = nextRecord(_arrived, _reading.limit);
      if (record == null) return null;
      _usual = record.length;
      final isChange = record[0] == ContentType.changeCipherSpec;
      if (_early > 0 && _isEarly(record)) continue;
      final (type, content) = isChange && dropsChanges
          ? Unprotected().open(record)
          : _reading.open(record);
      if (type == ContentType.handshake) {
        if (content.isEmpty) throw unexpected;
        _messages.add(content);
        continue;
      }
      // Nothing may come between the parts of a message.
      checkBoundary();
      if (type == ContentType.applicationData) {
        if (content.isNotEmpty) _idle = 0;
      } else if (content.isEmpty) {
        throw unexpected;
      } else if (isChange && dropsChanges) {
        if (content.length > 1 || content[0] != 1) throw unexpected;
        _hasDropped = true;
        countIdle();
        continue;
      }
      return (type, content);
    }
  }

  /// Whether [record] is text of a former connection.
  bool _isEarly(Uint8List record) {
    if (record[0] != ContentType.applicationData || _reading.fits(record)) {
      if (record[0] != ContentType.changeCipherSpec) _early = 0;
      return false;
    }
    _early -= record.length;
    if (_early > 0) return true;
    throw const TlsFailure(
      .unexpectedMessage,
      'The client sends too much that nobody can read.',
    );
  }

  /// Counts what led nowhere. An endless row of it would keep this side busy.
  void countIdle() {
    if (++_idle > 32) {
      throw const TlsFailure(
        .unexpectedMessage,
        'The other side keeps sending what leads nowhere.',
      );
    }
  }

  /// Checks that no part of a message is left. The next one has another key, or
  /// answers something that is still to be sent.
  void checkBoundary() {
    if (_messages.length > 0) throw unexpected;
  }

  /// Gives also those records that say nothing in TLS 1.3. In TLS 1.2 they say
  /// that the keys change, and none may have come yet.
  void expectChange() {
    if (_hasDropped) throw unexpected;
    dropsChanges = false;
  }

  /// Reads with [protection] from now on.
  void changeReading(Protection protection) {
    checkBoundary();
    _reading.clear();
    _reading = protection;
  }

  /// Writes with [protection] from now on.
  void changeWriting(Protection protection) {
    _writing.clear();
    _writing = protection;
  }

  /// How many records were written with the key of now.
  int get written => _writing.count;

  /// Sends a whole message.
  void sendMessage(Uint8List message) {
    _payChange();
    for (var at = 0; at < message.length; at += longestText) {
      final rest = message.length - at;
      final end = at + (rest < longestText ? rest : longestText);
      final part = Uint8List.sublistView(message, at, end);
      _output.add(_writing.seal(ContentType.handshake, part));
    }
  }

  /// Sends [text], of at most [longestText] bytes.
  void sendText(Uint8List text) {
    _idle = 0;
    _output.add(_writing.seal(ContentType.applicationData, text));
  }

  /// Sends [alert], unless this side has closed.
  void sendAlert(Alert alert) {
    if (_isClosed) return;
    if (alert == .closeNotify) _isClosed = true;
    _payChange();
    const warnings = {
      Alert.closeNotify,
      Alert.userCanceled,
      Alert.noRenegotiation,
    };
    final content = Uint8List.fromList([
      warnings.contains(alert) ? 1 : 2,
      alert.code,
    ]);
    _output.add(_writing.seal(ContentType.alert, content));
  }

  /// Says that the keys change, which nothing protects.
  void sendChange() => _output.add(
    Uint8List.fromList([ContentType.changeCipherSpec, 3, 3, 0, 1, 1]),
  );

  void _payChange() {
    if (!owesChange) return;
    owesChange = false;
    sendChange();
  }

  /// Overwrites the keys.
  void clear() {
    _reading.clear();
    _writing.clear();
  }
}

const unexpected = TlsFailure(
  .unexpectedMessage,
  'The other side sent something that has no place there.',
);

const changedHandshake = TlsFailure(
  .decryptError,
  'Somebody changed what both sides said.',
);
