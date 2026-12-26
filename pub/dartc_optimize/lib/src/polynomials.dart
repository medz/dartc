part of '../dartc_optimize.dart';

/// A sum of products of polynomials over GF(2) modulo a polynomial Q of degree
/// 128, times a constant. So what each bit of the plain sum of products gives is
/// `x` times what the bit below it gives.
///
/// Which bits of the words that come in are multiplied tells their order, and
/// what each product gives tells Q. A program can compute that in any way that
/// ends up with these sums of products.
final class _Product(
  final _BitValues _bits,

  /// The words with the result.
  final List<ValueId> _outs,
) {
  /// The number of bits in a word, which is 32 or 64.
  late final int _width = 128 ~/ _outs.length;

  /// What the product of bits of two words gives, by the kind of the term. It
  /// is a set of bits of [_outs], the lower ones first.
  final _given = <int, (int, int)>{};

  /// How far each word that comes in is above the lowest one of its factor.
  final _offsets = <int, int>{};

  final _gives = List.filled(255, (0, 0));

  /// The factors of each product, as sums of the words at each offset.
  late final List<(List<Set<int>>, List<Set<int>>)> _factors;

  /// Emits the products into [maker] and gives the words for [_outs].
  List<ValueId>? make(_Maker maker) {
    if (!_collect() || !_findFactors() || !_orderOuts()) return null;
    return _reduced(maker);
  }

  /// Notes what each product gives, if the bits have nothing but products that
  /// each are all with one sum of places.
  bool _collect() {
    for (final (i, v) in _outs.indexed) {
      final bits = _bits.of(v);
      for (final (j, bit) in bits.indexed) {
        if (bit == null || j >= _width && bit.isNotEmpty) return false;
        for (var k = 0; k < bit.length; k += 2) {
          if (!_ProductTerms.isProduct(bit[k])) return false;
          final places = _ProductTerms.partsOf(bit[k]).places;
          if (bit[k + 1] != _all(places)) return false;
          final (low, high) = _given[bit[k]] ?? (0, 0);
          final at = _width * i + j;
          _given[bit[k]] = at < 64
              ? (low | 1 << at, high)
              : (low, high | 1 << at - 64);
        }
      }
    }
    return _given.isNotEmpty;
  }

  /// The places in the first of two words whose sums with a place in the other
  /// are [places].
  int _all(int places) {
    final first = max(0, places - _width + 1), last = min(places, _width - 1);
    return (-1 << first) & (-1 >>> 63 - last);
  }

  (int, int) _of(int left, int right, int places) =>
      _given[(left < right
              ? left + 1 << 28 | right + 1 << 8
              : right + 1 << 28 | left + 1 << 8) |
          places] ??
      (0, 0);

  /// Whether [a] with the third word gives [distance] places further on what
  /// [b] gives with it.
  bool _isAbove(int a, int b, int third, int distance) {
    for (var i = 0; i < 2 * _width - 1 - distance; i++) {
      if (_of(a, third, i) != _of(b, third, i + distance)) return false;
    }
    return true;
  }

  bool _findFactors() {
    final partners = <int, Set<int>>{};
    for (final kind in _given.keys) {
      final (:left, :right, places: _) = _ProductTerms.partsOf(kind);
      (partners[left] ??= {}).add(right);
      (partners[right] ??= {}).add(left);
    }
    final factors = <(List<Set<int>>, List<Set<int>>)>[];
    final left = partners.keys.toSet();
    while (left.isNotEmpty) {
      final a = {left.first}, b = <int>{};
      for (var known = -1; known != a.length + b.length;) {
        known = a.length + b.length;
        b.addAll(a.expand((v) => partners[v]!));
        a.addAll(b.expand((v) => partners[v]!));
      }
      left
        ..removeAll(a)
        ..removeAll(b);
      final x = _placed(a, b.first), y = _placed(b, a.first);
      if (x == null || y == null) return false;
      factors.add((x, y));
    }
    _factors = factors;
    for (final kind in _given.keys) {
      final (:left, :right, :places) = _ProductTerms.partsOf(kind);
      final at = _offsets[left]! + _offsets[right]! + places;
      _gives[at] = _given[kind]!;
    }
    return true;
  }

  /// The [words] of one factor by their offsets. The word [other] is one of the
  /// other factor.
  List<Set<int>>? _placed(Set<int> words, int other) {
    final offsets = {words.first: 0}, open = [words.first];
    while (open.isNotEmpty) {
      final b = open.removeLast();
      for (final a in words) {
        if (offsets.containsKey(a)) continue;
        final offset = _isAbove(a, b, other, 0)
            ? 0
            : _isAbove(a, b, other, _width)
            ? _width
            : _isAbove(b, a, other, _width)
            ? -_width
            : null;
        if (offset == null) continue;
        offsets[a] = offsets[b]! + offset;
        open.add(a);
      }
    }
    if (offsets.length < words.length) return null;
    final lowest = offsets.values.reduce(min);
    final placed = [for (var i = 0; i < 128; i += _width) <int>{}];
    for (final MapEntry(:key, :value) in offsets.entries) {
      final offset = _offsets[key] = value - lowest;
      if (offset >= 128) return null;
      placed[offset ~/ _width].add(key);
    }
    return placed.any((words) => words.isEmpty) ? null : placed;
  }

  /// Puts [_outs] in order. Most products of high degree give one bit each.
  bool _orderOuts() {
    final places = <int, int>{};
    for (var p = 0; p < _gives.length; p++) {
      final (low, high) = _gives[p];
      if (low != 0 && high != 0) continue;
      final word = low | high;
      if (word == 0 || word & word - 1 != 0) continue;
      final bit = (word - 1).bitLength + (low == 0 ? 64 : 0);
      places[bit ~/ _width] = p - bit % _width;
    }
    if (places.length < _outs.length) return false;
    final order = places.keys.toList()..sort((a, b) => places[a]! - places[b]!);
    int part(int i, (int, int) bits) =>
        (i < 64 ? bits.$1 >>> i : bits.$2 >>> i - 64) & (-1 >>> 64 - _width);
    for (var p = 0; p < _gives.length; p++) {
      final bits = _gives[p];
      var low = 0, high = 0;
      for (final (i, from) in order.indexed) {
        final word = part(_width * from, bits), at = _width * i;
        if (at < 64) {
          low |= word << at;
        } else {
          high |= word << at - 64;
        }
      }
      _gives[p] = (low, high);
    }
    _outs.setAll(0, [for (final i in order) _outs[i]]);
    return true;
  }

  /// The product of [a] and `x` modulo the polynomial with the lower
  /// coefficients [q].
  static (int, int) _next((int, int) a, (int, int) q) {
    final all = a.$2 >> 63;
    return (a.$1 << 1 ^ all & q.$1, (a.$2 << 1 | a.$1 >>> 63) ^ all & q.$2);
  }

  /// The factor with the sums of [words]. Words that belong together are at the
  /// same place in each sum, so they are joined before they are added.
  ValueId _joined(_Maker maker, List<Set<int>> words) {
    final sums = [
      for (final sum in words)
        [for (final i in sum.toList()..sort()) _bits.inputs[i]],
    ];
    final count = sums.first.length;
    if (sums.any((sum) => sum.length != count)) {
      return maker.joined([for (final sum in sums) maker.sum(sum)]);
    }
    return [
      for (var i = 0; i < count; i++)
        maker.joined([for (final sum in sums) sum[i]]),
    ].reduce((a, b) => maker.lanes(.xor, a, b));
  }

  List<ValueId>? _reduced(_Maker maker) {
    final carried = _gives.indexWhere((bits) => bits.$2 < 0);
    if (carried < 0 || carried + 1 == _gives.length) return null;
    final plain = _next(_gives[carried], (0, 0)), after = _gives[carried + 1];
    final q = (plain.$1 ^ after.$1, plain.$2 ^ after.$2);
    for (var p = 1; p < _gives.length; p++) {
      if (_gives[p] != _next(_gives[p - 1], q)) return null;
    }
    // Then adding a multiple of Q that clears the lowest word takes just one
    // more product. That happens twice, which divides by x^128.
    if (q.$1 != 1) return null;
    var scale = _gives[0];
    for (var i = 0; i < 256; i++) {
      scale = _next(scale, q);
    }
    final none = maker.joined([maker.number(0), maker.number(0)]);
    final fold = maker.joined([maker.number(q.$2), maker.number(0)]);
    ValueId turned(ValueId v) => maker.halves(v, v, 1, 0);
    ValueId divided((ValueId, ValueId) product) {
      var (low, high) = product;
      for (var i = 0; i < 2; i++) {
        low = maker.lanes(
          .xor,
          turned(low),
          maker.lanes(.polynomialLow, low, fold),
        );
      }
      return maker.lanes(.xor, high, low);
    }

    (ValueId, ValueId) whole(List<(ValueId, ValueId)> factors) {
      ValueId sum(LaneArithmetic operation, List<(ValueId, ValueId)> factors) =>
          [for (final (a, b) in factors) maker.lanes(operation, a, b)]
              .reduce((a, b) => maker.lanes(.xor, a, b));

      final crossed = [for (final (a, b) in factors) (a, turned(b))];
      final middle = maker.lanes(
        .xor,
        sum(.polynomialLow, crossed),
        sum(.polynomialHigh, crossed),
      );
      return (
        maker.lanes(
          .xor,
          sum(.polynomialLow, factors),
          maker.halves(none, middle, 0, 0),
        ),
        maker.lanes(
          .xor,
          sum(.polynomialHigh, factors),
          maker.halves(middle, none, 1, 0),
        ),
      );
    }

    // The factor that the function has first is the one that stays the same.
    final constant = maker.joined([
      maker.number(scale.$1),
      maker.number(scale.$2),
    ]);
    int first(List<Set<int>> words) =>
        [for (final i in words.expand((s) => s)) _bits.inputs[i].index]
            .reduce(max);
    final factors = [
      for (final (a, b) in _factors)
        if ((first(a) < first(b) ? (b, a) : (a, b)) case (
          final varied,
          final fixed,
        ))
          (
            _joined(maker, varied),
            divided(whole([(_joined(maker, fixed), constant)])),
          ),
    ];
    return maker.words(divided(whole(factors)), _outs.length);
  }
}

extension on _Recognizer {
  /// Puts products in place of the loops that compute them, one loop after the
  /// other: the next one may read what the first one gives.
  void _passLoops() {
    final seen = <BlockId>{};
    bool pass() {
      for (final MapEntry(key: header, value: loop)
          in _body.dominators.loops.entries) {
        if (!seen.add(header)) continue;
        var sums = 0;
        for (final id in loop) {
          for (final (_, op) in _body.blockTable[id]!.definitions) {
            if (op is IntXor) sums++;
          }
        }
        if (sums >= 3 && _pass(header, loop)) return true;
      }
      return false;
    }

    while (pass()) {}
  }

  void _findProducts() {
    final bits = _BitValues(_body, _products, _data, reorders: true);
    final roots = <ValueId>{
      for (final block in _body.blocks) ...[
        for (final (_, op) in block.definitions)
          if (op is! ScalarOp) ...op.inputs,
        ...block.end.inputs,
      ],
    };
    final found = <ValueId, Set<int>>{};
    for (final block in _body.blocks) {
      for (final (v, op) in block.definitions) {
        // In the order of the function, so that none waits for many others.
        if (op is! BinaryWord) continue;
        final words = _wordsOf(bits.of(v));
        if (words == null || !roots.contains(v)) continue;
        if (!_replaced.containsKey(v)) found[v] = words;
      }
    }
    for (final outs in _connected(found)) {
      if (outs.length != 2 && outs.length != 4) continue;
      final maker = _maker(), product = _Product(bits, outs);
      final made = product.make(maker);
      if (made != null) _accept(bits, maker, .fromIterables(outs, made));
    }
    for (final MapEntry(:key, :value) in bits.same.entries) {
      _replaced[key] ??= value;
    }
    for (final MapEntry(key: v, value: op) in bits.turned.entries) {
      _after[v] = [(_replaced[v] = ValueId(_next++), op)];
    }
  }

  /// The words that the terms of [bits] multiply, if they have no others.
  static Set<int>? _wordsOf(List<_Bit> bits) {
    final words = <int>{};
    for (final bit in bits) {
      if (bit == null) return null;
      for (var i = 0; i < bit.length; i += 2) {
        if (!_ProductTerms.isProduct(bit[i])) return null;
        final (:left, :right, places: _) = _ProductTerms.partsOf(bit[i]);
        words
          ..add(left)
          ..add(right);
      }
    }
    return words.isEmpty ? null : words;
  }

  /// Puts a product in place of the [loop] with [header] if that always makes the
  /// same number of trips and gives one.
  bool _pass(BlockId header, Set<BlockId> loop) {
    final before = [
      for (final block in _body.incoming[header]!)
        if (!loop.contains(block.id)) block,
    ];
    if (before case [BasicBlock(:final id, end: Jump(:final edge))]) {
      final bits = _BitValues(_body, _products, _data);
      final out = bits.run(header, edge, loop);
      if (out == null) return false;
      final own = {
        for (final id in loop) ...[
          ..._body.blockTable[id]!.parameters,
          for (final (v, _) in _body.blockTable[id]!.definitions) v,
        ],
      };
      // What is left when the loop ends is what it computed last.
      final outs = {
        ...out.arguments,
        for (final block in _body.blocks)
          if (!loop.contains(block.id)) ...[
            for (final (_, op) in block.definitions) ...op.inputs,
            ...block.end.inputs,
          ],
      }.where(own.contains).toList();
      if (outs.length != 2 && outs.length != 4) return false;
      final maker = _maker(), made = _Product(bits, outs).make(maker);
      if (made == null) return false;
      final replaced = Map.fromIterables(outs, made);
      if (!_givesSame(bits, maker, replaced)) return false;
      _next = maker._next;
      ValueId use(ValueId v) => replaced[v] ?? v;
      _body = _body.withBlocks(
        _reachable([
          for (final block in _body.blocks)
            block.changed(
              definitions: [
                for (final (v, op) in block.definitions)
                  (v, op.withInputs(use)),
                if (block.id == id) ...maker.definitions,
              ],
              end: mapTransfer(block.id == id ? Jump(out) : block.end, use),
            ),
        ]).toList(),
      );
      return true;
    }
    return false;
  }
}
