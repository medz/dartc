part of 'widen.dart';

/// All the terms are multiples of `2^(exponent - 53)`. Below `2^exponent`
/// every sum on that grid is exactly representable as a double.
final class _Precision() {
  final _word = ByteData(8);
  var exponent = 53;

  ConstI64 constant(double n) =>
      ConstI64((_word..setFloat64(0, n)).getInt64(0));

  /// An upper bound on one nonnegative element, or the exact sum of a
  /// constant or periodic initializer over [start] up to [end].
  double bound(_Loop loop, ValueId v, [int start = 0, int? end]) =>
      switch (loop[v]) {
        BinaryF64(operation: .add, :final left, :final right)
            when loop[left] is ConstI64 || loop[right] is ConstI64 =>
          _term(loop, left, start, end) + _term(loop, right, start, end),
        _ => _term(loop, v, start, end),
      };

  /// The low bit of a term tells us how far we can add before rounding.
  double _term(_Loop loop, ValueId v, int start, int? n) {
    switch (loop[v]) {
      case ConstI64(:final bits) when bits >= 0:
        if (bits == 0) return 0;
        final mantissa = (bits & ((1 << 52) - 1)) | 1 << 52;
        final places = (bits >>> 52) - 1023 + (mantissa & -mantissa).bitLength;
        if (places < exponent) exponent = places;
        final value = (_word..setInt64(0, bits)).getFloat64(0);
        return n == null ? value : value * (n - start);
      case SignedI64ToF64(:final value):
        final op = loop[value];
        if (op is! AndI64) return double.infinity;
        final mask = loop._number(op.right);
        if (mask == null || mask < 0) return double.infinity;
        if (n == null) return mask.toDouble();
        if (op.left != loop.counter) return double.infinity;
        var total = 0.0;
        for (var bit = 1; bit < n; bit <<= 1) {
          if (mask & bit != 0) {
            total += bit.toDouble() * (_ones(n, bit) - _ones(start, bit));
          }
        }
        return total;
      default:
        return double.infinity;
    }
  }

  /// Every run of twice the bit's value has that bit set in the second half.
  static int _ones(int n, int bit) {
    final rest = n % (2 * bit);
    return n ~/ (2 * bit) * bit + (rest > bit ? rest - bit : 0);
  }
}

extension on _Loop {
  /// A traversal from zero with one memory access per element. Neither the
  /// counter nor its test may escape an initialization that we remove.
  (BasicBlock<WordOp>, WordOp, ValueId)? _scan(int count) {
    final end = header.end;
    if (step != 1 ||
        _number(startOf(counter)) != 0 ||
        header.definitions.length != 1 ||
        end is! Branch) {
      return null;
    }
    final test = this[end.condition];
    if (test is! SignedLessI64 ||
        test.left != counter ||
        _number(test.right) != count) {
      return null;
    }
    final body = _function.blockTable[end.yes.block]!;
    final back = body.end;
    if (body.parameters.isNotEmpty ||
        back is! Jump ||
        back.edge.block != header.id) {
      return null;
    }
    WordOp? access;
    var uses = 1;
    for (final (_, op) in body.definitions) {
      for (final v in op.inputs) {
        if (v == counter) uses++;
      }
      if (op is ComputeOp) continue;
      if (access != null) return null;
      access = op;
    }
    if (access == null ||
        _function.usesOf(counter) != uses ||
        _function.usesOf(end.condition) != 1) {
      return null;
    }
    if (access
        case LoadWord(:final address, width: .word, :final offset) ||
            StoreWord(:final address, width: .word, :final offset)
        when offset == heapFormat.payload) {
      if (this[address]
          case SubProductI64(:final from, :final left, :final right)
          when left == counter &&
              _number(right) == -8 &&
              _function.usesOf(address) == 1) {
        return (body, access, from);
      }
    }
    return null;
  }

  /// The enclosing loop starts at +0.0 and carries the result directly
  /// into the next sum. What precedes it is the initialization.
  _Loop? _initializer(List<_Loop> loops, ValueId sum) {
    final incoming = _function.incoming;
    final outer = incoming[before.id]?.singleOrNull;
    final latch = _function.blockTable[(header.end as Branch).no.block]!;
    final back = latch.end;
    if (outer == null ||
        incoming.count(latch.id) != 1 ||
        back is! Jump ||
        back.edge.block != outer.id ||
        incoming.count(outer.id) != 2) {
      return null;
    }
    final sources = incoming[outer.id]!;
    final enter = sources.first == latch ? sources.last : sources.first;
    final at = outer.parameters.indexOf(startOf(sum)), initial = enter.end;
    if (at < 0 ||
        initial is! Jump ||
        _number(initial.edge.arguments[at]) != 0 ||
        back.edge.arguments[at] != sum) {
      return null;
    }
    final prior = incoming[enter.id]?.singleOrNull;
    for (final loop in loops) {
      if (loop.header == prior && loop.header.parameters.length == 1) {
        return loop;
      }
    }
    return null;
  }

  /// Fuse a private buffer's initialization with its repeated sum. Each time
  /// only a prefix can change. Fold the unchanged tail once, keeping the
  /// original order when the running sum can no longer be exact.
  void _reuse(
    _Names names,
    BlockTable<List<BasicBlock<WordOp>>> ways,
    List<_Loop> loops,
  ) {
    final sum = floating!, count = most;
    // The element count must be exactly representable as a double.
    if (count == null || count > 1 << 53) return;
    final scan = _scan(count);
    if (scan == null) return;
    final (read, load, base) = scan;
    if (load is! LoadWord || load != this[sum.right]) return;
    final allocation = this[base];
    if (allocation is! CallDirect ||
        (allocation.target != allocateBuffer &&
            allocation.target != allocateBytes) ||
        _number(allocation.arguments.first) != count * 8) {
      return;
    }
    final fill = _initializer(loops, sum.left);
    if (fill == null || _function.homes[base] != fill.before.id) return;
    final write = fill._scan(count);
    if (write == null) return;
    final (init, store, target) = write;
    if (store is! StoreWord || target != base) return;
    final entry = _sumEntry(names, base, fill, store.value, count, read.id);
    if (entry == null) return;
    ways[before.id] = entry;
    ways[fill.before.id] = [
      fill.before.changed(
        definitions: [
          for (final d in fill.before.definitions)
            if (d.$1 != base) d,
        ],
        end: Jump((fill.header.end as Branch).no),
      ),
    ];
    ways[fill.header.id] = ways[init.id] = const [];
    // The tail is never empty. On the slow path only the back edge
    // needs a test. Merge the two sums after that loop.
    final partial = names.value(), index = fill._back.single;
    final body = [
      for (final d in init.definitions)
        if (d.$2 != store && d.$1 != store.address) d,
    ];
    final added = names.add(body, BinaryF64(.add, partial, store.value));
    final more = names.add(body, SignedLessI64(index, limits.single));
    ways[read.id] = [
      BasicBlock(
        read.id,
        [fill.counter, partial],
        body,
        Branch(more, Edge(read.id, [index, added]), Edge(header.id, [added])),
      ),
    ];
    ways[header.id] = [
      BasicBlock(
        header.id,
        [sum.left],
        const [],
        Jump((header.end as Branch).no),
      ),
    ];
  }

  /// Unroll consecutive stores at the start. Compute the sum of the
  /// remaining elements from their initializer at compile time.
  List<BasicBlock<WordOp>>? _sumEntry(
    _Names names,
    ValueId base,
    _Loop fill,
    ValueId value,
    int count,
    BlockId body,
  ) {
    // Only the fill, the read and at most one vector of updates may
    // see the buffer. As with widening, leave short runs alone.
    final changes = _function.usesOf(base) - 2;
    if (changes > 2 || count < changes + 8) return null;
    final precision = _Precision();
    var high = 0.0;
    final prefix = <ValueId>[];
    final first = startOf(floating!.left);
    final ready = <(ValueId, WordOp)>[];
    for (final d in before.definitions) {
      final op = d.$2;
      if (op is StoreWord && op.address == base) {
        if (op.width != .word ||
            op.offset != heapFormat.payload + 8 * prefix.length) {
          return null;
        }
        high += precision.bound(this, op.value);
        prefix.add(op.value);
      } else {
        ready.add(d);
      }
    }
    if (prefix.length != changes) return null;
    final tail = precision.bound(fill, value, prefix.length, count);
    final bound = high + tail, exponent = precision.exponent;
    if (exponent <= 0) return null;
    final limit = 1 << exponent;
    if (!(bound < limit)) return null;
    // Recomputing the initializer can cost more than a load. Require
    // enough exact trips for a 32-bit range of element additions first.
    if (fill[value] is! ConstI64 &&
        bound * (1 << 32) >= count.toDouble() * limit) {
      return null;
    }
    // Only one addition waits for the previous trip. When the whole trip
    // may not fit, replay the prefix in order and resume at the next item.
    var part = names.add(ready, precision.constant(tail));
    var total = first;
    final slow = names.block(), replay = <(ValueId, WordOp)>[];
    for (final item in prefix) {
      part = names.add(ready, BinaryF64(.add, part, item));
      total = names.add(replay, BinaryF64(.add, total, item));
    }
    final next = names.add(ready, BinaryF64(.add, first, part));
    // The remaining room is exact on the same grid. Nonnegative doubles
    // have the same order as their unsigned bits.
    final room = names.add(ready, precision.constant(limit - bound));
    final holds = names.add(ready, UnsignedLessI64(first, room));
    final start = names.add(ready, ConstI64(prefix.length));
    return [
      before.changed(
        definitions: ready,
        end: Branch(holds, Edge(header.id, [next]), Edge(slow)),
      ),
      BasicBlock(slow, const [], replay, Jump(Edge(body, [start, total]))),
    ];
  }
}
