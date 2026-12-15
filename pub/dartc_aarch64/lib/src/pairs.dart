part of 'emitter.dart';

extension on FunctionEmitter {
  /// The register holding a stored value; zero is the zero register.
  int _stored(ValueId value) =>
      _allocation.constants[value] == 0 ? zero : _read(value, _right);

  void _update(({int base, int index, bool words, int mask, bool set}) u) {
    final change = u.set ? Logic.orr : Logic.and;
    _words
      ..add(wordAtIndex(_left, u.base, u.index, words: u.words))
      ..add(change.registers(_left, _left, u.mask))
      ..add(wordAtIndex(_left, u.base, u.index, words: u.words, load: false));
  }

  int _combine(List<(ValueId, WordOp)> defs, int i) {
    if (_allocation.indexedUpdate(defs, i) case final update?) {
      _update(update);
      return 4;
    }
    if (_allocation.wordSeries(defs, i) case final run?) {
      _series(run);
      return run.groups * 16;
    }
    return i + 1 < defs.length && _paired(defs[i], defs[i + 1]) ? 2 : 0;
  }

  void _series(WordSeries run) {
    _constant(_right, run.start);
    _words.add(move(_doubleScratch, _right));
    _constant(_right, run.start + run.step);
    _words.add(0x4e181c00 | _right << 5 | 31); // ins v31.d[1], x17
    _constant(_right, run.step * 2);
    _words.add(0x4e080c00 | _right << 5 | 30); // dup v30.2d, x17
    _words.add(addImmediate(_left, run.base, run.offset));
    _constant(_right, run.groups);
    final top = _words.length;
    for (var i = 0; i < 4; i++) {
      _words
        ..add(0x3c810400 | _left << 5 | 31) // str q31, [x16], #16
        ..add(0x4efe87ff); // add v31.2d, v31.2d, v30.2d
    }
    _words.add(subImmediate(_right, _right, 1));
    _words.add(branchIfZero(_right, top - _words.length, ifNonzero: true));
  }

  bool _clearBits((ValueId, WordOp) current, (ValueId, WordOp) next) {
    final (firstId, first) = current;
    final (second, op) = next;
    if ((first, op)
        case (
          XorI64(:final left, :final right),
          AndI64(left: final bits, right: final mask),
        )
        when bits == firstId &&
            _allocation.constants[right] == -1 &&
            _allocation.uses(firstId) == 1 &&
            _allocation.uses(second) > 0) {
      final d = _target(second);
      _words.add(clearBits(d, _read(mask, _left), _read(left, _right)));
      _write(second, d);
      return true;
    }
    return false;
  }

  /// Combines an address and its only load or two adjacent word accesses.
  /// Two loads pair when both results go to
  /// distinct registers and the first does not replace the base, which the
  /// second load would otherwise read.
  bool _paired((ValueId, WordOp) current, (ValueId, WordOp) next) {
    final (firstId, first) = current;
    final (second, op) = next;
    if (_clearBits(current, next)) return true;
    if (_allocation.byteAddress(current, next) case (final base, final index)) {
      if (op is StoreWord) {
        _words.add(byteAtIndex(_stored(op.value), base, index, load: false));
      } else {
        final d = _target(second);
        _words.add(byteAtIndex(d, base, index, load: true));
        _write(second, d);
      }
      return true;
    }
    if ((first, op)
        case (
          SubProductI64(:final from, :final left, :final right),
          LoadWord(:final address, width: .word, offset: 0),
        )
        when firstId == address &&
            _allocation.uses(firstId) == 1 &&
            _allocation.uses(second) > 0) {
      final scale = _allocation.constants[right];
      if (scale != -8 && scale != -1) return false;
      final d = _target(second);
      final base = _read(from, _left), index = _read(left, _right);
      _words.add(wordAtIndex(d, base, index, words: scale == -8));
      _write(second, d);
      return true;
    }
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
