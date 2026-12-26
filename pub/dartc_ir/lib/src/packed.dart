part of '../mir.dart';

/// What packed functions share: each operation once, whatever it reads and
/// wherever it stands.
final class PackedForms([Iterable<MirOp> known = const []]) {
  /// What the packed functions need to open again. Those known from the
  /// start come first.
  final operations = <MirOp>[];
  final _places = <Object, int>{};

  this {
    known.forEach(_placeOf);
  }

  /// The place of an operation that does all that [op] does.
  int _placeOf(MirOp op) =>
      _places.putIfAbsent((op.inputs.length, _whole(op)), () {
        operations.add(op);
        return operations.length - 1;
      });

  /// Has [change] for each operation in its place. No function is packed later.
  void replace(MirOp Function(MirOp op) change) {
    _places.clear();
    for (var i = 0; i < operations.length; i++) {
      operations[i] = change(operations[i]);
    }
  }

  /// [MirOp.form] with what only some phases look at.
  static Object _whole(MirOp op) => switch (op) {
    StaticCall(:final form, :final writes, :final classTag, :final fails) => (
      form,
      writes,
      classTag,
      fails,
    ),
    ConstantReference(:final form, :final text) => (form, text),
    ClassTag(:final usual) => (ClassTag, usual),
    IntLiteral() when op.runtimeType != IntLiteral => op,
    _ => op.form,
  };

  /// [function] in a form that takes a few bytes for each operation and has no
  /// object for any, so it can wait, or go to another isolate, at little cost.
  PackedFunction pack(MirFunction function) {
    _out.function(function);
    return PackedFunction._(
      function.declaration,
      function.signature,
      _out.bytes,
    );
  }

  late final _out = _Packing(this);
}

/// A function that opens with the operations of the [PackedForms] that packed
/// it.
final class PackedFunction._(
  final Declaration declaration,
  final CallSignature signature,
  final Uint8List _bytes,
) {
  /// About how much there is to do for it.
  int get size => _bytes.length;

  /// The function, with the name and signature of [of] if it was made of that.
  MirFunction open(List<MirOp> operations, {MirFunction? of}) =>
      _Opening(operations, this, of).body;
}

/// How a packed block ends.
enum _PackedEnd() {
  give,
  jump,
  branch,
  guard,
  stop,
  never,
}

/// Numbers in groups of seven bits, the low ones first. Each value counts from
/// the one before it, which is mostly near.
final class _Packing(final PackedForms _forms) {
  var _items = Uint8List(1024);
  int _length = 0, _last = 0;

  Uint8List get bytes => _items.sublist(0, _length);

  void function(MirFunction function) {
    _length = _last = 0;
    _number(function.blocks.length);
    function.blocks.forEach(_block);
  }

  void _block(BasicBlock<MirOp> block) {
    _number(block.id.index << 1 | (block.cold ? 1 : 0));
    _values(block.parameters);
    _number(block.definitions.length);
    for (final (id, op) in block.definitions) {
      _number(_forms._placeOf(op));
      _value(id);
      _values(op.inputs);
    }
    switch (block.end) {
      case Return(:final value, :final rest):
        _end(.give, value);
        _values(rest);
      case Jump(:final edge):
        _end(.jump);
        _edge(edge);
      case Branch(:final condition, :final yes, :final no):
        _end(.branch, condition);
        _edge(yes);
        _edge(no);
      case Catch(:final call, :final next, :final handler):
        _end(.guard, call);
        _edge(next);
        _edge(handler);
      case Stop(:final call, :final frame):
        _end(.stop, call);
        _number(frame.index);
      case Unreachable():
        _end(.never);
    }
  }

  void _end(_PackedEnd end, [ValueId? value]) {
    _number(end.index);
    if (value != null) _value(value);
  }

  void _edge(Edge edge) {
    _number(edge.block.index);
    _values(edge.arguments);
  }

  void _values(List<ValueId> values) {
    _number(values.length);
    for (var i = 0; i < values.length; i++) {
      _value(values[i]);
    }
  }

  void _value(ValueId value) {
    final distance = value.index - _last;
    _last = value.index;
    _number(distance << 1 ^ distance >> 63);
  }

  void _number(int number) {
    if (_length + 10 > _items.length) {
      _items = Uint8List(2 * _items.length)..setRange(0, _length, _items);
    }
    for (; number > 0x7f; number >>>= 7) {
      _items[_length++] = number & 0x7f | 0x80;
    }
    _items[_length++] = number;
  }
}

/// Reads what [_Packing] wrote.
final class _Opening(
  final List<MirOp> _operations,
  final PackedFunction _function,
  final MirFunction? _origin,
) {
  late final _bytes = _function._bytes;
  int _at = 0, _last = 0;

  late final body = MirFunction(
    _origin?.declaration ?? _function.declaration,
    _several(_block),
    signature: _origin?.signature ?? _function.signature,
  );

  List<T> _several<T>(T Function() next) =>
      .generate(_number(), (_) => next(), growable: false);

  List<ValueId> _values() {
    final count = _number();
    if (count == 0) return const <ValueId>[];
    return .generate(count, (_) => _value(), growable: false);
  }

  BasicBlock<MirOp> _block() {
    final head = _number();
    final parameters = _values(), definitions = _several(_definition);
    return BasicBlock(
      BlockId(head >> 1),
      parameters,
      definitions,
      _end(),
      cold: head.isOdd,
    );
  }

  (ValueId, MirOp) _definition() {
    final op = _operations[_number()];
    return (_value(), op._on(_values()));
  }

  Transfer _end() => switch (_PackedEnd.values[_number()]) {
    .give => Return(_value(), _values()),
    .jump => Jump(_edge()),
    .branch => Branch(_value(), _edge(), _edge()),
    .guard => Catch(_value(), _edge(), _edge()),
    .stop => Stop(_value(), frame: StopFrame.values[_number()]),
    .never => Unreachable(),
  };

  Edge _edge() => Edge(BlockId(_number()), _values());

  ValueId _value() {
    final number = _number();
    return ValueId(_last += number >>> 1 ^ -(number & 1));
  }

  int _number() {
    var number = 0;
    for (var shift = 0; ; shift += 7) {
      final next = _bytes[_at++];
      number |= (next & 0x7f) << shift;
      if (next < 0x80) return number;
    }
  }
}
