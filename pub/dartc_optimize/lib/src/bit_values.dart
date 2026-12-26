part of '../dartc_optimize.dart';

/// What the recognitions ask about the rest of the program.
typedef ProgramData = ({
  MirFunction? Function(Declaration) bodyOf,
  ConstantField? Function(String symbol, int field) fieldOf,
});

/// The first element of an array that is data, as a field of it.
const _firstElement = 2;

/// The bits of the values of a function, from the lowest, as sums that [terms]
/// has for them. What no operation on bits gives is an input. [added] has
/// operations that are not in the function.
final class _BitValues(
  final MirFunction _body,
  final _Terms terms,
  final ProgramData _data, {

  /// Whether [same] and [turned] are wanted.
  final bool _reorders = false,

  /// Whether [turned] is, for all values and not only for inputs.
  final bool _turns = false,
}) {
  final added = <ValueId, MirOp>{};

  /// The values that are another one, and those that are one with the bytes in
  /// the other order, which are inputs then.
  final same = <ValueId, ValueId>{}, turned = <ValueId, MirOp>{};

  /// The calls that do nothing but compute bits.
  final calls = <ValueId>{};
  final _known = <ValueId, List<_Bit>>{};

  /// The values that are constant objects, by symbol.
  final _objects = <ValueId, String>{};

  /// The inputs, by the number that [terms] knows each by.
  final inputs = <ValueId>[];

  /// How many bits the inputs have.
  late final _widths = _Widths(_body, _data.bodyOf);

  List<_Bit> of(ValueId v) => _known[v] ??= _compute(v);

  /// Makes [v] an input, whatever computes it.
  List<_Bit> _input(ValueId v) {
    inputs.add(v);
    final bits = _widths.of(v);
    return [
      for (var i = 0; i < 64; i++)
        i < bits ? terms.input(inputs.length - 1, i) : _zero,
    ];
  }

  static final List<_Bit> _unknown = .filled(64, null);
  static List<_Bit> _word(int value) => [
    for (var i = 0; i < 64; i++) _constantBit(value >> i),
  ];

  /// The number that [bits] are, if none depends on an input.
  static int? _number(List<_Bit> bits) {
    var number = 0;
    for (final (i, bit) in bits.indexed) {
      if (bit == null || !_isConstant(bit)) return null;
      if (bit.isNotEmpty) number |= 1 << i;
    }
    return number;
  }

  /// The largest number that [bits] can be, or that of an int if the highest of
  /// them can be one.
  static int _most(List<_Bit> bits) {
    var most = 0;
    for (final (i, bit) in bits.indexed) {
      if (bit == null || bit.isNotEmpty) most |= 1 << i;
    }
    return most < 0 ? -1 >>> 1 : most;
  }

  List<_Bit> _compute(ValueId v) {
    if (terms.room < 0) return _unknown;
    final bits = _find(v);
    terms.room -= bits.length;
    for (final bit in bits) {
      if (bit != null) terms.room -= bit.length;
    }
    return bits;
  }

  List<_Bit> _find(ValueId v) {
    final op = added[v] ?? _body.operations[v];
    switch (op) {
      case IntLiteral(:final value):
        return _word(value);
      case NullLiteral():
        return _word(0);
      case JoinedHalves(:final left, :final right):
        return [...of(left), ...of(right)];
      // The function has halves only of what is computed whole.
      case HalfOf(:final lanes, :final index) when added.containsKey(v):
        return of(lanes).sublist(64 * index, 64 * index + 64);
      case LanesArithmetic():
        return _lanes(op);
      case ShuffledLanes(:final left, :final right, :final order):
        final a = of(left), b = of(right), from = _number(of(order));
        if (from == null || a.length != 128 || b.length != 128) {
          return .filled(128, null);
        }
        return [
          for (var i = 0; i < 4; i++)
            ...() {
              final at = 32 * (from >> 2 * i & 3);
              return (i < 2 ? a : b).sublist(at, at + 32);
            }(),
        ];
      case BinaryWord():
        return _reordered(v, _binary(v, op));
      case SwapBytes(:final bytes, :final value) when terms is _ByteTerms:
        final bits = of(value);
        return [
          for (var i = 0; i < 64; i++)
            i < 8 * bytes ? bits[i ^ 8 * bytes - 8] : _zero,
        ];
      case ConstantReference(:final symbol):
        _objects[v] = symbol;
        return _unknown;
      case ReadField(:final receiver, :final field):
        of(receiver);
        final symbol = _objects[receiver];
        final constant = symbol == null ? null : _data.fieldOf(symbol, field);
        if (constant == null) break;
        if (constant.reference case final reference?) {
          _objects[v] = reference;
          return _unknown;
        }
        return op.reference ? _unknown : _word(constant.bits);
      case ReadElement(:final array, :final index, reference: false):
        of(array);
        if (_objects[array] case final symbol?) return _element(symbol, index);
      case final StaticCall call:
        if (terms.within(() => _called(call)) case final result?) {
          calls.add(v);
          return _reordered(v, result);
        }
      default:
        break;
    }
    return _input(v);
  }

  /// The [bits] of [v], or those of a new input if they are those of what it is
  /// computed from with the bytes in the other order.
  List<_Bit> _reordered(ValueId v, List<_Bit> bits) {
    if (!_reorders && !_turns || bits.contains(null)) return bits;
    var value = v;
    for (var steps = 0; steps < 8; steps++) {
      final op = _body.operations[value];
      if (op is IntAnd || op is IntOr || op is IntShiftRight) {
        value = op!.inputs.first;
      } else if (op is IntShiftLeft) {
        value = op.left;
      } else if (op case StaticCall(arguments: [final only])) {
        value = only;
      } else {
        break;
      }
      final old = of(value);
      for (final bytes in _turns ? const [4, 8] : const [1, 4, 8]) {
        if (!_isTurned(bits, old, bytes)) continue;
        if (bytes == 1) {
          same[v] = value;
          return bits;
        }
        turned[v] = SwapBytes(bytes, value);
        return _input(v);
      }
    }
    return bits;
  }

  /// Whether [bits] are those of [old] with the [count] lowest bytes in the other
  /// order and none above, or just those if that is one. Only an input in the
  /// other order is worth to be one too, and all of it.
  bool _isTurned(List<_Bit> bits, List<_Bit> old, int count) {
    for (var i = 0; i < 64; i++) {
      final from = count == 1
          ? old[i]
          : i < 8 * count
          ? old[i ^ 8 * count - 8]
          : _zero;
      if (from == null || !_equalBits(bits[i], from)) return false;
      if (count > 1 && i < 8 * count) {
        if (_turns && from.isNotEmpty && !_isConstant(from)) continue;
        if (from case [final kind, final place]
            when kind == old.first?.firstOrNull &&
                place == 1 << (i ^ 8 * count - 8)) {
          continue;
        }
        return false;
      }
    }
    return true;
  }

  List<_Bit> _binary(ValueId v, BinaryWord op) {
    final a = of(op.left), b = of(op.right);
    final x = _number(a), y = _number(b);
    if (x != null && y != null) {
      final n = _Numbers._computed(op, x, y);
      return n == null ? _unknown : _word(n);
    }
    return switch (op) {
      IntXor() => [for (var i = 0; i < 64; i++) _sumOf(a[i], b[i])],
      IntAnd() => [for (var i = 0; i < 64; i++) terms.product(a[i], b[i])],
      IntOr() => [
        for (var i = 0; i < 64; i++)
          _sumOf(_sumOf(a[i], b[i]), terms.product(a[i], b[i])),
      ],
      IntShiftLeft() when y != null && y >= 0 => [
        for (var i = 0; i < 64; i++) i < y ? _zero : a[i - y],
      ],
      IntShiftRight(:final signed) when y != null && y >= 0 => [
        for (var i = 0; i < 64; i++)
          y < 64 - i
              ? a[i + y]
              : signed
              ? a[63]
              : _zero,
      ],
      IntRotateRight32() when y != null => [
        for (var i = 0; i < 64; i++) i < 32 ? a[i + y & 31] : _zero,
      ],
      // A sum that is not known is worth more as a word of its own.
      IntAdd() when _reorders && y != null => _input(v),
      IntAdd() => _columns((i) => [a[i], b[i]]),
      IntMultiply() => _multiplied(a, b),
      // An index that no number in these bits puts outside of a list.
      IntBelow() when y != null && _most(a) < y => _word(1),
      WordEquals() when y != null => _equals(a, y),
      _ => _unknown,
    };
  }

  /// The product, with carries, of [a] and [b]. A bit is known where nothing can
  /// be carried to it.
  List<_Bit> _multiplied(List<_Bit> a, List<_Bit> b) {
    terms.room -= 2048;
    final places = _placesIn(a), product = <_Bit>[];
    var carried = 0;
    for (var i = 0; i < 64; i++) {
      final (sum, count) = terms.sumAt(i, a, b, places);
      product.add(carried == 0 ? sum : null);
      carried = carried + count >> 1;
    }
    return product;
  }

  /// The places of those of [bits] that can be ones.
  static List<int> _placesIn(List<_Bit> bits) => [
    for (final (i, bit) in bits.indexed)
      if (bit == null || bit.isNotEmpty) i,
  ];

  /// Whether [bits], of which only one can be a one, are the number [value].
  static List<_Bit> _equals(List<_Bit> bits, int value) {
    final at = bits.indexWhere((bit) => bit != _zero);
    if (at < 0 || bits.lastIndexWhere((bit) => bit != _zero) != at) {
      return _unknown;
    }
    if (value & ~(1 << at) != 0) return _word(0);
    return [
      value == 0 ? _sumOf(_one, bits[at]) : bits[at],
      for (var i = 1; i < 64; i++) _zero,
    ];
  }

  /// The sum, with carries, of the bits that [column] has for each place. A bit
  /// is known where nothing can be carried to it.
  static List<_Bit> _columns(List<_Bit> Function(int) column) {
    final sum = <_Bit>[];
    var carried = 0;
    for (var i = 0; i < 64; i++) {
      final bits = [
        for (final bit in column(i))
          if (bit == null || bit.isNotEmpty) bit,
      ];
      sum.add(carried == 0 ? bits.fold(_zero, _sumOf) : null);
      carried = carried + bits.length >> 1;
    }
    return sum;
  }

  /// The element of a constant array at an [index] that depends on one byte.
  List<_Bit> _element(String symbol, ValueId index) {
    final places = of(index), terms = this.terms;
    if (_number(places) case final place?) {
      final element = _elementAt(symbol, place);
      return element == null ? _unknown : _word(element.bits);
    }
    if (terms is! _ByteTerms) return _unknown;
    int? byte;
    for (final bit in places) {
      if (bit == null) return _unknown;
      if (_isConstant(bit)) continue;
      final only = _ByteTerms.onlyByte(bit);
      if (only == null || byte != null && only != byte) return _unknown;
      byte = only;
    }
    final elements = Int64List(256);
    final values = _valuesOf(places, byte!);
    for (var i = 0; i < 256; i++) {
      final element = _elementAt(symbol, values[i]);
      if (element == null || element.reference != null) return _unknown;
      elements[i] = element.bits;
    }
    return _functionOf(byte, elements, 64);
  }

  /// The element at [place], which can be any number.
  ConstantField? _elementAt(String symbol, int place) {
    final field = _firstElement + place;
    return field < _firstElement ? null : _data.fieldOf(symbol, field);
  }

  /// The number in [bits] for each value of the only [byte] that they have.
  static Int64List _valuesOf(List<_Bit> bits, int byte) {
    final values = Int64List(256);
    for (final (i, bit) in bits.indexed) {
      if (bit!.isEmpty) continue;
      final ones = _ByteTerms.valuesOf(bit, byte);
      for (var j = 0; j < 256; j++) {
        values[j] |= (ones[j >> 6] >>> (j & 63) & 1) << i;
      }
    }
    return values;
  }

  /// The low bits, [count] of them, of the function of [byte] with [values].
  static List<_Bit> _functionOf(int byte, Int64List values, int count) => [
    for (var i = 0; i < count; i++)
      _ByteTerms.functionOf(byte, [
        for (var at = 0; at < 256; at += 64)
          () {
            var ones = 0;
            for (var j = 0; j < 64; j++) {
              ones |= (values[at + j] >>> i & 1) << j;
            }
            return ones;
          }(),
      ]),
  ];

  /// What [call] returns if the way through the function depends on no input.
  List<_Bit>? _called(StaticCall call) {
    if (call.signature.returnsLanes) return null;
    final body = _data.bodyOf(call.target);
    if (body == null || !_isSmall(body)) return null;
    final callee = _BitValues(body, terms, _data);
    for (final (i, p) in body.parameters.indexed) {
      final v = call.arguments[i];
      callee._known[p] = of(v);
      if (_objects[v] case final symbol?) callee._objects[p] = symbol;
    }
    final result = callee._follow(body.blocks.first, (_) => false);
    // It computed something from what is not known here.
    if (callee.inputs.isNotEmpty) return null;
    return result == null ? null : callee.of(result.value!);
  }

  static bool _isSmall(MirFunction body) =>
      body.blocks.length <= 8 &&
      body.blocks.every((b) => b.definitions.length <= 128);

  /// Computes what the blocks do from [block] on, up to an edge that [stops]
  /// says leads out, or a return. The way depends on no input, but for blocks
  /// that a bit skips.
  ({Edge? edge, ValueId? value})? _follow(
    BasicBlock<MirOp> block,
    bool Function(BlockId) stops,
  ) {
    final blocks = _body.blockTable;
    for (var steps = 0; steps < 4096; steps++) {
      for (final (v, op) in block.definitions) {
        if (op is! ScalarOp &&
            op is! ConstantReference &&
            op is! ReadField &&
            op is! ReadElement &&
            op is! StaticCall) {
          return null;
        }
        _known[v] = _compute(v);
        if (inputs.lastOrNull == v) return null;
      }
      final Edge edge;
      switch (block.end) {
        case Jump(edge: final next):
          edge = next;
        case Return(:final value):
          return (edge: null, value: value);
        case Branch(:final condition, :final yes, :final no):
          final bits = of(condition);
          final holds = _number(bits);
          if (holds != null) {
            edge = holds == 0 ? no : yes;
          } else {
            final join = _joined(bits, yes, no);
            // What the two ways of an outer branch share is not computed for
            // each of them.
            if (join == null || stops(join.id)) return null;
            block = join;
            continue;
          }
        default:
          return null;
      }
      if (stops(edge.block)) return (edge: edge, value: null);
      block = blocks[edge.block]!;
      final given = [for (final v in edge.arguments) of(v)];
      for (final (i, p) in block.parameters.indexed) {
        _known[p] = given[i];
      }
    }
    return null;
  }

  /// The block where the ways from [yes] and [no] meet, with what it receives
  /// computed from the bit that decides between them.
  BasicBlock<MirOp>? _joined(List<_Bit> condition, Edge yes, Edge no) {
    final bit = condition.first;
    if (condition.skip(1).any((b) => b == null || b.isNotEmpty)) return null;
    Edge? end(Edge edge) {
      if (_body.incoming.count(edge.block) > 1) return edge;
      if (edge.arguments.isNotEmpty) return null;
      final block = _body.blockTable[edge.block]!;
      return _follow(block, (id) => _body.incoming.count(id) > 1)?.edge;
    }

    final a = terms.within(() => end(yes)), b = terms.within(() => end(no));
    if (a == null || b == null || a.block != b.block) return null;
    final block = _body.blockTable[a.block]!;
    final chosen = [
      for (final (i, v) in a.arguments.indexed)
        () {
          final x = of(v), y = of(b.arguments[i]);
          return [
            for (var j = 0; j < 64; j++)
              _equalBits(x[j], y[j])
                  ? x[j]
                  : _sumOf(y[j], terms.product(bit, _sumOf(x[j], y[j]))),
          ];
        }(),
    ];
    for (final (i, p) in block.parameters.indexed) {
      _known[p] = chosen[i];
    }
    return block;
  }

  /// Runs the loop with [header], which [entry] leads to, and gives the edge
  /// that leaves it. What enters are inputs, unless they are numbers.
  Edge? run(BlockId header, Edge entry, Set<BlockId> loop) {
    final block = _body.blockTable[header]!;
    for (final (i, p) in block.parameters.indexed) {
      final v = entry.arguments[i], bits = of(v);
      _known[p] = _number(bits) == null ? _known[v] = _input(v) : bits;
    }
    return _follow(block, (id) => !loop.contains(id))?.edge;
  }

  List<_Bit> _lanes(LanesArithmetic op) {
    final a = of(op.left), b = of(op.right);
    if (a.length != 128 || b.length != 128) return .filled(128, null);
    return switch (op.operation) {
      .xor => [for (var i = 0; i < 128; i++) _sumOf(a[i], b[i])],
      .takeBytes => [
        for (var i = 0; i < 16; i++)
          ...() {
            final from = _number(b.sublist(8 * i, 8 * i + 8));
            return from == null || from > 15
                ? List<_Bit>.filled(8, null)
                : a.sublist(8 * from, 8 * from + 8);
          }(),
      ],
      .polynomialLow => _wholeProduct(a, b, 0),
      .polynomialHigh => _wholeProduct(a, b, 64),
      .aesRound => _cipherRound(a, b, last: false),
      .aesLastRound => _cipherRound(a, b, last: true),
      _ => .filled(128, null),
    };
  }

  /// The product, without carries, of the halves of [a] and [b] from [at].
  List<_Bit> _wholeProduct(List<_Bit> a, List<_Bit> b, int at) {
    final x = a.sublist(at, at + 64), y = b.sublist(at, at + 64);
    final places = _placesIn(x);
    return [for (var i = 0; i < 128; i++) terms.sumAt(i, x, y, places).$1];
  }

  /// One round of the cipher AES for the block [a], where column `i` of four
  /// has the bytes from 4 · `i`, with the key [b].
  List<_Bit> _cipherRound(List<_Bit> a, List<_Bit> b, {required bool last}) {
    if (terms is! _ByteTerms) return .filled(128, null);
    final substituted = [
      for (var i = 0; i < 16; i++) _substituted(a.sublist(8 * i, 8 * i + 8)),
    ];
    return [
      for (var i = 0; i < 16; i++)
        for (var j = 0; j < 8; j++)
          [
            b[8 * i + j],
            for (final (k, factor)
                in (last ? const [1] : _CipherBox.factors).indexed)
              substituted[_CipherBox.source(i, k)]?[factor - 1][j],
          ].fold(_zero, _sumOf),
    ];
  }

  /// One, two and three times what the cipher substitutes for the byte [bits].
  static List<List<_Bit>>? _substituted(List<_Bit> bits) {
    int? byte;
    for (final bit in bits) {
      if (bit == null) return null;
      if (_isConstant(bit)) continue;
      final only = _ByteTerms.onlyByte(bit);
      if (only == null || byte != null && only != byte) return null;
      byte = only;
    }
    final values = _valuesOf(bits, byte ?? 0);
    return [
      for (var factor = 1; factor < 4; factor++)
        _functionOf(
          byte ?? 0,
          .fromList([
            for (final v in values)
              _CipherBox.times(factor, _CipherBox.substitutes[v]),
          ]),
          8,
        ),
    ];
  }
}
