part of 'math.dart';

/// A source of random numbers.
abstract interface class Random {
  /// Numbers that look random. A [seed] always gives the same ones.
  factory Random([int? seed]) = _SeededRandom;

  /// Numbers that nobody can predict, from the operating system.
  factory Random.secure() = _SecureRandom;

  /// A number from 0 to [max] - 1, each as likely. [max] is at most 2^32.
  int nextInt(int max);

  /// A number from 0.0 up to but not including 1.0.
  double nextDouble();

  bool nextBool();
}

/// What a source of random words makes of them.
abstract base class _WordRandom implements Random {
  int _nextWord();

  @override
  int nextInt(int max) {
    RangeError.checkValueInInterval(max, 1, 1 << 32, 'max');
    // The upper half of a product with 32 random bits is below [max]. Each
    // number has as many products once those with the least lower halves are
    // left out.
    var product = (_nextWord() >>> 32) * max;
    if (product & 0xffffffff < max) {
      final excess = (1 << 32) % max;
      while (product & 0xffffffff < excess) {
        product = (_nextWord() >>> 32) * max;
      }
    }
    return product >>> 32;
  }

  @override
  double nextDouble() => (_nextWord() >>> 11) * (1 / (1 << 53));

  @override
  bool nextBool() => _nextWord() < 0;
}

/// SplitMix64 by Guy Steele, Doug Lea and Christine Flood: a counter that
/// passes through all words, each mixed by two multiplications.
final class _SeededRandom extends _WordRandom {
  int _state;

  _SeededRandom([int? seed]) : _state = seed ?? _SecureRandom()._nextWord();

  @override
  int _nextWord() {
    var word = _state += -0x61c8864680b583eb;
    word = (word ^ word >>> 30) * -0x40a7b892e31b1a47;
    word = (word ^ word >>> 27) * -0x6b2fb644ecceee15;
    return word ^ word >>> 31;
  }
}

/// Words from the operating system, which are read 32 at a time.
final class _SecureRandom extends _WordRandom {
  final Bytes _bytes = Bytes(256);
  int _used = 256;

  @override
  int _nextWord() {
    if (_used == 256) {
      if (!fillRandom(_bytes)) {
        throw UnsupportedError('The system has no source of random numbers');
      }
      _used = 0;
    }
    final word = _bytes.getInt64(_used);
    // A word that was given away is not kept.
    _bytes.set64(_used, 0);
    _used += 8;
    return word;
  }
}
