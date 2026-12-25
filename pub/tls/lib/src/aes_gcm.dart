/// The cipher AES-GCM of
/// [NIST SP 800-38D](https://doi.org/10.6028/NIST.SP.800-38D), with keys of 128
/// and 256 bits.
library;

import 'dart:typed_data';

import 'aead.dart';
import 'aes_gcm_lanes.dart';
import 'aes_gcm_words.dart';
import 'cipher_instructions.dart';

abstract base class AesGcm.alone() extends Aead {
  /// Takes the instructions for AES if there are some.
  factory(Uint8List key) =>
      _hasInstructions ? AesGcmOfLanes(key) : AesGcmOfWords(key);

  /// How many words of 32 bits [key] has.
  static int wordsIn(Uint8List key) => switch (key.length) {
    final length && (16 || 32) => length >> 2,
    _ => throw ArgumentError('A key has 16 or 32 bytes.'),
  };
}

final _hasInstructions = hasCipherInstructions();
