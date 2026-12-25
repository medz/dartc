/// Encryption that also shows whether anybody changed the text.
library;

import 'dart:typed_data';

/// A cipher that seals the texts of records with one key.
/// [RFC 5116](https://www.rfc-editor.org/rfc/rfc5116)
abstract base class Aead() {
  static const nonceBytes = 12;
  static const tagBytes = 16;

  /// Turns the text of [length] bytes at the start of [buffer] into what hides
  /// it, or back. [buffer] has blocks of 64 bytes, and what is after the text
  /// may change.
  void encrypt(Uint8List nonce, Uint8List buffer, int length);

  /// The tag for [additional] and for the hidden text of [length] bytes at the
  /// start of [buffer], which zeros complete to a block.
  Uint8List authenticate(
    Uint8List nonce,
    Uint8List additional,
    Uint8List buffer,
    int length,
  );

  /// Overwrites the key, after which nothing can be sealed or opened.
  void clear();

  /// Hides [text] and appends the tag, which also covers [additional]. No two
  /// texts may have the same [nonce].
  Uint8List seal(Uint8List nonce, Uint8List additional, Uint8List text) {
    final length = text.length, buffer = _blocks(length)..setAll(0, text);
    encrypt(nonce, buffer, length);
    buffer.fillRange(length, buffer.length, 0);
    final tag = authenticate(nonce, additional, buffer, length);
    buffer.setAll(length, tag);
    return Uint8List.sublistView(buffer, 0, length + tagBytes);
  }

  /// The text that [seal] made [sealed] of, or null if [sealed], [nonce] or
  /// [additional] are not those of that call.
  Uint8List? open(Uint8List nonce, Uint8List additional, Uint8List sealed) {
    final length = sealed.length - tagBytes;
    if (length < 0) return null;
    final buffer = _blocks(length)..setRange(0, length, sealed);
    final tag = authenticate(nonce, additional, buffer, length);
    var different = 0;
    for (var i = 0; i < tagBytes; i++) {
      different |= tag[i] ^ sealed[length + i];
    }
    if (different != 0) return null;
    encrypt(nonce, buffer, length);
    buffer.fillRange(length, buffer.length, 0);
    return Uint8List.sublistView(buffer, 0, length);
  }
}

/// Blocks of 64 zeros for a text of [length] bytes and its tag.
Uint8List _blocks(int length) => Uint8List(length + Aead.tagBytes + 63 & -64);
