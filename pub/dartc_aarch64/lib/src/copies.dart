part of 'emitter.dart';

/// Leaves out moves to where the word already is. Each instruction has one
/// word here, which tells what it writes.
extension on FunctionEmitter {
  void _move(int d, int m) {
    if (d < d0 && m < d0) {
      _copy(d, m, move(d, m));
    } else {
      _words.add(move(d, m));
    }
  }

  /// Copies between registers and slots with [word] if [to] does not have
  /// what [from] has.
  void _copy(int to, int from, int word) {
    for (; _copied < _words.length; _copied++) {
      if (_written(_words[_copied]) case final place?) {
        _copies.wrote(_copied, _copied + 1, place);
      }
    }
    if (_copies.areSame(_copied, to, from)) return;
    _words.add(word);
    _copies.copied(_copied, ++_copied, to, from);
  }

  /// The last word, which another one is to replace.
  int _dropLast() {
    _copies.forget();
    final word = _words.removeLast();
    if (_copied > _words.length) _copied = _words.length;
    return word;
  }

  /// The register that [word] writes, or 31 if it writes none and no slot.
  /// Null stands for all other instructions.
  int? _written(int word) {
    final d = word & 31, n = word >> 5 & 31;
    return switch (word >> 25 & 15) {
      // Arithmetic. With an immediate, 31 can be SP.
      8 || 9 => d == 31 && word & 1 << 29 == 0 ? null : d,
      5 || 13 => d,
      // One general register at an address that is not in the frame.
      4 || 12 when word & 0x3b000000 == 0x39000000 && n != 31 =>
        word & 3 << 22 == 0 ? 31 : d,
      _ => null,
    };
  }
}
