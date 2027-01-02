part of '../mir.dart';

/// What packed functions share: each operation once, whatever it reads and
/// wherever it stands.
final class PackedForms({
  Iterable<MirOp> known = const [],

  /// Whether a call or a wait can have a line.
  final bool keepsLines = true,
}) {
  /// What the packed functions need to open again. Those known from the
  /// start come first.
  final operations = <MirOp>[];
  final _places = <Object, int>{};

  /// Calls and field accesses occur so often that building a key with
  /// every property costs more than comparing the few variants directly.
  /// A declaration indexes calls and a field number and size index accesses.
  final _latest = <Object, int>{};
  final _previous = <int, int>{};

  this {
    known.forEach(placeOf);
  }

  /// The place of an operation that does all that [op] does.
  int placeOf(MirOp op) {
    final key = _keyOf(op);
    if (key == null) return _places[_whole(op)] ??= _add(op);
    final first = _latest[key];
    for (var at = first; at != null; at = _previous[at]) {
      if (_matches(op, operations[at])) return at;
    }
    final place = _add(op);
    if (first != null) _previous[place] = first;
    return _latest[key] = place;
  }

  static bool _matches(MirOp op, MirOp known) {
    if (op is StaticCall) {
      known as StaticCall;
      return known.writes == op.writes &&
          known.classTag == op.classTag &&
          known.fails == op.fails &&
          known.signature == op.signature;
    }
    op as FieldAccess;
    known as FieldAccess;
    return known.field == op.field &&
        known.size == op.size &&
        known.reference == op.reference &&
        switch (op) {
          ReadField() => known is ReadField && op.weak == known.weak,
          WriteField() =>
            known is WriteField &&
                op.memo == known.memo &&
                op.isUpper == known.isUpper,
        };
  }

  int _add(MirOp op) {
    // Each call has its line beside it.
    operations.add(op.sourceLine == null ? op : op.atLine(null));
    return operations.length - 1;
  }

  /// Takes out all but the first [length] operations.
  void shorten(int length) {
    for (var place = operations.length - 1; place >= length; place--) {
      final op = operations.removeLast();
      final key = _keyOf(op);
      if (key == null) {
        _places.remove(_whole(op));
      } else if (_previous.remove(place) case final before?) {
        _latest[key] = before;
      } else {
        _latest.remove(key);
      }
    }
  }

  static Object? _keyOf(MirOp op) => switch (op) {
    StaticCall(:final target) => target,
    FieldAccess(:final field, :final size) => size << 32 ^ field,
    _ => null,
  };

  /// Has [change] for each operation in its place. No function is packed later.
  /// A [FunctionOp] stays one and nothing else becomes one, since the lines of a
  /// function are in the order of those.
  void replace(MirOp Function(MirOp op) change) {
    for (var i = 0; i < operations.length; i++) {
      final op = change(operations[i]);
      assert(op is FunctionOp == operations[i] is FunctionOp);
      operations[i] = op;
    }
  }

  /// [MirOp.form] with what only some phases look at.
  static Object _whole(MirOp op) => switch (op) {
    // Its form does not tell how many operands it takes.
    Invoke(:final form, :final arguments) => (form, arguments.length),
    ConstantReference(:final form, :final text) => (form, text),
    ClassTag(:final usual) => (ClassTag, usual),
    Activate(:final target, :final classTag, :final arguments) => (
      Activate,
      target,
      classTag,
      arguments.length,
    ),
    Suspend(:final toOne) => (Suspend, toOne),
    IntLiteral(:final value) => op.runtimeType == IntLiteral ? value : op,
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
      _out.lines,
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

  /// The line of each [FunctionOp], or null, up to the last that has one.
  final List<SourceLine?> _lines,
) {
  /// Whether it is the same as [other] of the same [PackedForms].
  bool isSame(PackedFunction other) =>
      signature == other.signature &&
      _bytes.length == other._bytes.length &&
      _lines.length == other._lines.length &&
      sameValues(_bytes, other._bytes) &&
      sameValues(_lines, other._lines);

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

  /// As [PackedFunction] has them.
  List<SourceLine?> lines = const [];
  int _calls = 0;

  void function(MirFunction function) {
    _length = _last = _calls = 0;
    lines = const [];
    _number(function.blocks.length);
    function.blocks.forEach(_block);
    if (!_forms.keepsLines) return;
    for (final block in function.blocks) {
      for (final (_, op) in block.definitions) {
        if (op is FunctionOp) _line(op.sourceLine);
      }
    }
  }

  void _block(BasicBlock<MirOp> block) {
    _number(block.id.index << 1 | (block.cold ? 1 : 0));
    _values(block.parameters);
    _number(block.definitions.length);
    for (final (id, op) in block.definitions) {
      _number(_forms.placeOf(op));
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

  void _line(SourceLine? line) {
    final place = _calls++;
    if (line == null) return;
    if (lines.isEmpty) lines = [];
    while (lines.length < place) {
      lines.add(null);
    }
    lines.add(line);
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
    if (number < 0x80 && _length < _items.length) {
      _items[_length++] = number;
    } else {
      _more(number);
    }
  }

  void _more(int number) {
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
  final _lines = _function._lines, _lineCount = _function._lines.length;
  int _at = 0, _last = 0, _calls = 0;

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
    if (count == 1) return _value().asList;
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
    final value = _value(), read = op._on(_values());
    if (_calls >= _lineCount || op is! FunctionOp) return (value, read);
    final line = _lines[_calls++];
    return (value, line == null ? read : read.atLine(line));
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
    final first = _bytes[_at++];
    return first < 0x80 ? first : _more(first & 0x7f);
  }

  int _more(int number) {
    for (var shift = 7; ; shift += 7) {
      final next = _bytes[_at++];
      number |= (next & 0x7f) << shift;
      if (next < 0x80) return number;
    }
  }
}
