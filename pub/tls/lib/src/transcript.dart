/// What both sides said in a handshake.
library;

import 'dart:typed_data';

import 'hash.dart';
import 'message.dart';

/// The hash of all messages so far. The server chooses its function in answer
/// to the first.
final class Transcript() {
  Uint8List? _first;
  late Hash _hash;

  /// Adds the whole [message].
  void add(Uint8List message) {
    if (_first == null && !_isChosen) {
      _first = message;
    } else {
      _hash.add(message);
    }
  }

  var _isChosen = false;

  /// Chooses the function. If the server [asksAgain] for the first message, the
  /// hash of that one stands for it.
  /// [RFC 9846](https://www.rfc-editor.org/rfc/rfc9846#section-4.5.1)
  void choose(Hash Function() hash, {required bool asksAgain}) {
    if (_isChosen) return;
    _isChosen = true;
    _hash = hash();
    var first = _first!;
    if (asksAgain) {
      first = message(MessageType.messageHash, (hash()..add(first)).close());
    }
    _hash.add(first);
    _first = null;
  }

  /// The digest of all messages so far.
  Uint8List get digest => _hash.copy().close();
}
