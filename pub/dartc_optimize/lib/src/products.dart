part of '../dartc_optimize.dart';

/// A word whose upper half some value is, by a shift that is signed or not.
final class _Upper(final ValueId word, {required final bool signed});

/// The product of two words has 128 bits. In plain Dart its upper 64 are a sum
/// of the products of the halves, such as
///
///     final x = a & 0xffffffff, y = a >>> 32;
///     final u = b & 0xffffffff, v = b >>> 32;
///     final middle = y * u + (x * u >>> 32);
///     final other = x * v + (middle & 0xffffffff);
///     final high = y * v + (middle >>> 32) + (other >>> 32);
///
/// A processor has one instruction for that. What counts is only what is added
/// up: the highest product, and the carry out of the lower ones, in whichever
/// steps the sum has it. With `>>` for the upper halves the words are signed.
extension on _Numbers {
  _Simpler? _highProduct(IntAdd sum) {
    if (_ops[sum.left] is! IntAdd && _ops[sum.right] is! IntAdd) return null;
    IntMultiply? highest;
    final carries = <_Upper>[];
    for (final term in _terms(sum)) {
      if (_upper(term) case final carry?) {
        carries.add(carry);
      } else if (_ops[term] case final IntMultiply op when highest == null) {
        highest = op;
      } else {
        return null;
      }
    }
    if (highest == null || carries.length < 2 || carries.length > 3) {
      return null;
    }
    if ((_upper(highest.left), _upper(highest.right)) case (final a?, final b?)
        when a.signed == b.signed &&
            carries.any((last) => _carriesAll(carries, last.word, a, b))) {
      return _Other(IntMultiplyHigh(a.word, b.word, signed: a.signed));
    }
    return null;
  }

  /// Whether the upper halves of the sums [carries] are the carry from the
  /// lower three products of [a] and [b] into the highest one. The sum [last]
  /// adds the lower half of each other one.
  bool _carriesAll(List<_Upper> carries, ValueId last, _Upper a, _Upper b) {
    final others = [for (final c in carries) c.word]..remove(last);
    // A bit for each product, by what [_halves] tells of it.
    var found = 0;
    bool isNew(int halves) {
      final before = found;
      return (found |= 1 << halves) != before;
    }

    for (final _Upper(word: sum, :signed) in carries) {
      // Products are below 2^64 by twice what a half can hold or, if they have
      // a sign, below 2^63 by once that.
      var products = 0, room = a.signed ? 1 : 2;
      for (final term in _termsOf(sum)) {
        final halves = _halves(term, a.word, b.word, signed: a.signed);
        final upper = _upper(term);
        if (halves == 1 || halves == 2) {
          // In a square both of them are one value.
          if (!isNew(halves!) && !(a.word == b.word && isNew(3 - halves))) {
            return false;
          }
          products++;
        } else if (sum == last && others.remove(_masked(term))) {
          room--;
        } else if (upper != null &&
            !upper.signed &&
            _halves(upper.word, a.word, b.word, signed: a.signed) == 0 &&
            isNew(0)) {
          room--;
        } else {
          return false;
        }
      }
      // Without a product it is small, and no shift finds a sign.
      if (products > 1 || products == 1 && (room < 0 || signed != a.signed)) {
        return false;
      }
    }
    return others.isEmpty && found == 7;
  }

  /// The lower word of the product from the same ones. All but the lowest move
  /// up by 32 bits, so only their lower halves count, with signs or without.
  _Simpler? _lowProduct(IntOr op) {
    for (final (moved, half) in [(op.left, op.right), (op.right, op.left)]) {
      if ((_ops[moved], _masked(half))
          case (IntShiftLeft(left: final middle, :final right), final lowest?)
          when _literal(right) == 32) {
        if (_ops[lowest] case IntMultiply(:final left, :final right)) {
          final a = _masked(left), b = _masked(right);
          if (a != null && b != null && _addsMiddle(middle, lowest, a, b)) {
            return _Other(IntMultiply(a, b));
          }
        }
      }
    }
    return null;
  }

  /// Whether the lower half of [middle] is that of the two products of a lower
  /// and an upper half of [a] and [b], and of the upper half of [lowest].
  bool _addsMiddle(ValueId middle, ValueId lowest, ValueId a, ValueId b) {
    var found = 0;
    final open = [middle];
    while (open.isNotEmpty) {
      final v = open.removeLast(), inner = _masked(v) ?? v;
      if (_ops[inner] case final IntAdd sum) {
        open.addAll(_terms(sum));
        if (open.length > 3) return false;
        continue;
      }
      final halves = _upper(v)?.word == lowest
          ? 0
          : _halves(inner, a, b, signed: false) ??
                _halves(inner, a, b, signed: true);
      var bit = switch (halves) {
        0 when inner != lowest => 1,
        1 || 2 => 1 << halves!,
        _ => 0,
      };
      // In a square both products in the middle are one value.
      if (a == b && bit > 1 && found & bit != 0) bit = 6 - bit;
      if (bit == 0 || found & bit != 0) return false;
      found |= bit;
    }
    return found == 7;
  }

  /// Which halves of [a] and [b] the product [v] has: 1 for the upper one of
  /// [a] and 2 for that of [b], which come from shifts that are [signed].
  int? _halves(ValueId v, ValueId a, ValueId b, {required bool signed}) {
    bool? isUpper(ValueId half, ValueId word) {
      if (_masked(half) == word) return false;
      final upper = _upper(half);
      return upper?.word == word && upper!.signed == signed ? true : null;
    }

    if (_ops[v] case IntMultiply(:final left, :final right)) {
      for (final (x, y) in [(left, right), (right, left)]) {
        if ((isUpper(x, a), isUpper(y, b)) case (final l?, final r?)) {
          return (l ? 1 : 0) + (r ? 2 : 0);
        }
      }
    }
    return null;
  }

  _Upper? _upper(ValueId v) {
    final inner = _masked(v);
    return switch (_ops[inner ?? v]) {
      IntShiftRight(:final left, :final right, :final signed)
          when _literal(right) == 32 =>
        _Upper(left, signed: signed && inner == null),
      _ => null,
    };
  }

  /// The word whose lower half [v] is.
  ValueId? _masked(ValueId v) => switch (_unmasked(v)) {
    final word when word != v => word,
    _ => null,
  };

  List<ValueId> _termsOf(ValueId v) => switch (_ops[v]) {
    final IntAdd sum => _terms(sum),
    _ => [v],
  };

  /// What [sum] adds up. If that is more than six, some are sums themselves.
  List<ValueId> _terms(BinaryWord sum) {
    final terms = <ValueId>[], open = [sum.right, sum.left];
    while (open.isNotEmpty) {
      final v = open.removeLast();
      if (_ops[v] case IntAdd(:final left, :final right)
          when open.length + terms.length < 5) {
        open
          ..add(right)
          ..add(left);
      } else {
        terms.add(v);
      }
    }
    return terms;
  }
}
