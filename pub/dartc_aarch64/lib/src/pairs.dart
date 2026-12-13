part of 'emitter.dart';

extension on FunctionEmitter {
  /// The register holding a stored value; zero is the zero register.
  int _stored(ValueId value) =>
      _allocation.constants[value] == 0 ? zero : _read(value, _right);

  /// Emits two word accesses at neighbouring offsets from one base as one
  /// pair, and tells whether it did. Two loads pair when both results go to
  /// distinct registers and the first does not replace the base, which the
  /// second load would otherwise read.
  bool _paired((ValueId, WordOp) current, (ValueId, WordOp) next) {
    final (firstId, first) = current;
    final (second, op) = next;
    final (address, offset, other, reverse) = switch ((first, op)) {
      (
        StoreWord(:final address, width: .word, :final offset),
        StoreWord(address: final other, width: .word, offset: final after),
      )
          when after == offset + 8 =>
        (address, offset, other, false),
      (
        LoadWord(:final address, width: .word, :final offset) ||
            LoadReference(:final address, :final offset),
        LoadWord(address: final other, width: .word, offset: final after) ||
            LoadReference(address: final other, offset: final after),
      )
          when after == offset + 8 || after == offset - 8 =>
        (address, after < offset ? after : offset, other, after < offset),
      _ => (null, 0, null, false),
    };
    if (address == null || address != other || offset % 8 != 0) return false;
    if (_allocation.pageBases.contains(address)) return false;
    if (offset < -512 || offset > 496) return false;
    if (first case StoreWord(value: final a)) {
      final StoreWord(value: b) = op as StoreWord;
      final base = _read(address, _left);
      final left = _stored(a);
      final right = _allocation.constants[b] == 0 ? zero : _read(b, 8);
      _words.add(pair(left, right, base, offset ~/ 8, load: false));
      return true;
    }
    final at = _allocation.locations[address];
    final (one, two) = (
      _allocation.locations[firstId],
      _allocation.locations[second],
    );
    if (at == null || one == null || two == null) return false;
    if (!at.isRegister || !one.isRegister || !two.isRegister) return false;
    if (one.register == two.register || one.register == at.register) {
      return false;
    }
    final (lo, hi) = reverse ? (two, one) : (one, two);
    _words.add(
      pair(lo.register, hi.register, at.register, offset ~/ 8, load: true),
    );
    return true;
  }
}
