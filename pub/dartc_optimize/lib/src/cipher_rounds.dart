part of '../dartc_optimize.dart';

/// A round of the cipher AES gives each byte of a block from four bytes: twice
/// what the cipher substitutes for the first of them, three times that for the
/// second, and once for the others. The last round gives each from one.
///
/// What counts is only which function of which bytes each byte is. A program
/// may look that up in tables or compute it bit by bit, for one block or for
/// several at once, and have the bytes in words of either order.
typedef _RoundByte = List<int>;

/// The bytes that a word of [bits] is made of by a round, or null if one is not.
/// Only its lower half need be of such bytes if the upper one is zero.
List<_RoundByte>? _roundBytes(List<_Bit> bits) {
  if (bits.any((bit) => bit == null)) return null;
  final bytes = <_RoundByte>[];
  for (var at = 0; at < 64; at += 8) {
    if (at == 32 && bits.skip(32).every((bit) => bit!.isEmpty)) return bytes;
    final byte = _roundByte(bits, at, bytes.firstOrNull?.length);
    if (byte == null) return null;
    bytes.add(byte);
  }
  return bytes;
}

/// The bytes that the one of [bits] at [at] comes from, by the factor of each.
/// There are [count] of them, if that is given.
_RoundByte? _roundByte(List<_Bit> bits, int at, int? count) {
  final from = <int>{};
  for (var i = 0; i < 8; i++) {
    final bit = bits[at + i]!;
    for (var j = 0; j < bit.length; j += 2) {
      if (bit[j] != 0) from.add(_ByteTerms.byteOf(bit[j]));
    }
    if (from.length > 4) return null;
  }
  if (from.length != (count ?? from.length)) return null;
  if (from.length != 1 && from.length != 4) return null;
  final factors = from.length == 1 ? const [1] : _CipherBox.factors;
  final ordered = List.filled(factors.length, -1);
  for (final byte in from) {
    final values = _BitValues._valuesOf([
      for (var i = 0; i < 8; i++) _of(bits[at + i]!, byte),
    ], byte);
    final factor = [1, 2, 3].where((f) => _substitutes(values, f)).firstOrNull;
    if (factor == null) return null;
    var place = factors.indexOf(factor);
    if (place < 0) return null;
    if (ordered[place] >= 0 && place + 1 < factors.length) place++;
    if (ordered[place] >= 0) return null;
    ordered[place] = byte;
  }
  return ordered;
}

/// The terms of [bit] for one [byte].
Int64List _of(Int64List bit, int byte) => .fromList([
  for (var i = 0; i < bit.length; i += 2)
    if (bit[i] != 0 && _ByteTerms.byteOf(bit[i]) == byte) ...[
      bit[i],
      bit[i + 1],
    ],
]);

bool _substitutes(Int64List values, int factor) {
  final box = _CipherBox.substitutes;
  for (var i = 0; i < 256; i++) {
    if (values[i] != _CipherBox.times(factor, box[i] ^ box[0])) return false;
  }
  return true;
}

extension on _Recognizer {
  /// The rounds among the values of the function.
  void _findRounds() {
    final bits = _BitValues(_body, _ByteTerms(), _data);
    final found = <ValueId, List<_RoundByte>>{};
    for (final block in _body.blocks) {
      for (final (v, op) in block.definitions) {
        if (op is! IntXor && op is! IntOr && op is! IntAdd) continue;
        if (_roundBytes(bits.of(v)) case final bytes?) found[v] = bytes;
      }
    }
    // Words belong to one block if they come from the same ones. The words of
    // the last round often come from those that another round takes too.
    for (final last in const [false, true]) {
      _findBlocks(bits, {
        for (final MapEntry(:key, :value) in found.entries)
          if ((value.first.length == 1) == last) key: value,
      });
    }
  }

  void _findBlocks(_BitValues bits, Map<ValueId, List<_RoundByte>> found) {
    final words = {
      for (final MapEntry(:key, :value) in found.entries)
        key: {
          for (final bytes in value)
            for (final byte in bytes) byte >> 3,
        },
    };
    for (final outs in _connected(words)) {
      final ins = {for (final v in outs) ...words[v]!}.toList()
        ..sort((a, b) => bits.inputs[a].index - bits.inputs[b].index);
      final from = [for (final v in outs) ...found[v]!];
      if (from.length != 16 || ins.length != 2 && ins.length != 4) continue;
      // Two words with eight bytes each, or four with four.
      if (outs.length.isOdd) continue;
      final width = 16 ~/ ins.length;
      if (from.any((bytes) => bytes.any((b) => b & 7 >= width))) continue;
      final order = _blockOrder([
        for (final bytes in from)
          [
            for (final byte in bytes)
              width * ins.indexOf(byte >> 3) + (byte & 7),
          ],
      ]);
      if (order == null) continue;
      final maker = _maker();
      final state = maker.ordered(
        maker.joined([for (final i in ins) bits.inputs[i]]),
        order.given,
      );
      final round = maker.lanes(
        from.first.length == 1 ? .aesLastRound : .aesRound,
        state,
        maker.joined([maker.number(0), maker.number(0)]),
      );
      final results = maker.words(
        maker.ordered(round, order.taken),
        outs.length,
      );
      _accept(bits, maker, .fromIterables(outs, results));
    }
  }

  /// In which order the round takes the bytes of its block and in which order
  /// it gives them, where byte `i` comes from the ones in `from[i]`.
  static ({List<int> given, List<int> taken})? _blockOrder(
    List<List<int>> from,
  ) {
    final given = List.filled(16, -1), taken = List.filled(16, -1);
    final free = {0, 1, 2, 3};
    for (var i = 0; i < 16; i++) {
      if (taken[i] >= 0) continue;
      // The bytes of a column come from the same ones, each a row further on.
      final column = free.contains(i >> 2) ? i >> 2 : free.first;
      free.remove(column);
      var j = i;
      for (var row = i; row < i + 4; row++) {
        final at = 4 * column + (row & 3);
        if (from[i].length == 1) {
          j = at;
        } else if (row > i) {
          final next = from[j][1];
          j = from.indexWhere((bytes) => bytes[0] == next);
        }
        if (j < 0 || taken[j] >= 0) return null;
        taken[j] = at;
        given[_CipherBox.source(at, 0)] = from[j][0];
      }
    }
    return (given: given, taken: taken);
  }
}

extension on _Numbers {
  /// [sum], or if that adds something to a round of a cipher without a key, the
  /// round with that as its key, which it adds last.
  _Other _keyed(LanesArithmetic sum) => switch (_ops[sum.left]) {
    LanesArithmetic(
      operation: final round && (.aesRound || .aesLastRound),
      :final width,
      left: final block,
      right: final key,
    )
        when _isNoLanes(key) =>
      _Other(LanesArithmetic(round, width, block, sum.right)),
    _ => _Other(sum),
  };

  bool _isNoLanes(ValueId v) => switch (_ops[v]) {
    JoinedHalves(:final left, :final right) =>
      _literal(left) == 0 && _literal(right) == 0,
    _ => false,
  };
}
