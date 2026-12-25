/// Encryption that also shows whether anybody changed the text.
library;

import 'dart:typed_data';

/// A cipher that seals the texts of records with one key.
/// [RFC 5116](https://www.rfc-editor.org/rfc/rfc5116)
abstract base class Aead() {
  static const nonceBytes = 12;
  static const tagBytes = 16;

  /// Hides the text of [length] bytes at the start of [buffer], or shows it
  /// again if [opens], and gives the tag for [additional] and the hidden text.
  /// [buffer] has blocks of 64 bytes. All after the text is zero, before and
  /// after.
  ///
  /// Both happen here so that a cipher can do them together.
  Uint8List apply(
    Uint8List nonce,
    Uint8List additional,
    Uint8List buffer,
    int length, {
    required bool opens,
  });

  /// Overwrites the key.
  void erase();

  var _isCleared = false;

  /// Overwrites the key, after which nothing can be sealed or opened.
  void clear() {
    _isCleared = true;
    erase();
  }

  /// Hides [text] and appends the tag, which also covers [additional]. No two
  /// texts may have the same [nonce] of [nonceBytes] bytes.
  Uint8List seal(Uint8List nonce, Uint8List additional, Uint8List text) {
    final length = text.length;
    final buffer = Uint8List(roomFor(length))..setAll(0, text);
    sealIn(nonce, additional, buffer, length);
    return Uint8List.sublistView(buffer, 0, length + tagBytes);
  }

  /// As [seal] for the text of [length] bytes at the start of [buffer], which
  /// has [roomFor] them, starts at a multiple of four bytes, and is zero after
  /// the text.
  void sealIn(
    Uint8List nonce,
    Uint8List additional,
    Uint8List buffer,
    int length,
  ) {
    _check(nonce);
    final tag = apply(nonce, additional, buffer, length, opens: false);
    buffer.setAll(length, tag);
  }

  /// The bytes of blocks of 64 for a text of [length] bytes and its tag.
  static int roomFor(int length) => length + tagBytes + 63 & -64;

  /// The text that [seal] made [sealed] of, or null if [sealed], [nonce] or
  /// [additional] are not those of that call.
  Uint8List? open(Uint8List nonce, Uint8List additional, Uint8List sealed) {
    _check(nonce);
    final length = sealed.length - tagBytes;
    if (length < 0) return null;
    final buffer = Uint8List(roomFor(length))..setRange(0, length, sealed);
    final tag = apply(nonce, additional, buffer, length, opens: true);
    var different = 0;
    for (var i = 0; i < tagBytes; i++) {
      different |= tag[i] ^ sealed[length + i];
    }
    if (different != 0) {
      buffer.fillRange(0, length, 0);
      return null;
    }
    return Uint8List.sublistView(buffer, 0, length);
  }

  /// Without its key, or with a part of [nonce], a cipher would still give
  /// something, which others could open.
  void _check(Uint8List nonce) {
    if (_isCleared) throw StateError('The key is cleared.');
    if (nonce.length != nonceBytes) {
      throw ArgumentError.value(nonce, 'nonce', 'not of $nonceBytes bytes');
    }
  }
}
