part of '../dartc_frontend.dart';

/// How the value of an expression is held, and what is known of it. The lanes
/// follow from the family of the value. Classes, targets and element types are
/// facts that a later conversion can drop.
sealed class _Kind() {
  String get key;
  List<Lane> get lanes;
}

/// Kinds without facts of their own.
enum _Value(@override final List<Lane> lanes) implements _Kind {
  integer([.word]),
  floating([.floating]),
  boolean([.word]),

  /// The general word of a bool, or zero. It never holds an object.
  optionalBoolean([.word]),
  string([.pointer]),
  optionalString([.pointer]),
  nullValue([.pointer]),

  /// A type that a scalar and an object can both implement.
  managed([.general]),
  symbol([.word]),

  /// A declared Invocation. An actual one has the shape of its call site.
  invocation([.pointer]),

  /// What a constructor returns, which nothing reads.
  nothing([.word]),

  /// The arguments of the command, and one of them.
  stringList([.address]),
  argument([.address]),

  /// The code units of a String, viewed through it.
  units([.pointer]),
  allocate([.address]),
  free([.address]),
  aggregate([.address]),

  /// The private state of a Stopwatch.
  watch([.address]),
  nativeAddress([.address]),
  nativeLibrary([.address]),
  nativeCallback([.address]),

  /// The captured variables of an activation, in its frame or in the heap.
  context([.address]),
  heapContext([.pointer]);

  @override
  String get key => name;
}

/// A number, or null where [none] is set, when no single scalar says which:
/// first 0 for null, 1 for an int and 2 for a double, then its bits.
final class const _Numbers({
  final bool none = false,
  final bool integer = false,
  final bool floating = false,
}) implements _Kind {
  static const nullLane = 0, integerLane = 1, floatingLane = 2;

  @override
  List<Lane> get lanes => const [.word, .word];

  @override
  String get key =>
      [if (none) 'null', if (integer) 'int', if (floating) 'double'].join('|');

  /// The same numbers without null, in one lane where one scalar is left.
  _Kind get present => integer && floating
      ? const _Numbers(integer: true, floating: true)
      : integer
      ? _Value.integer
      : _Value.floating;

  _Numbers union(_Numbers other) => _Numbers(
    none: none || other.none,
    integer: integer || other.integer,
    floating: floating || other.floating,
  );

  @override
  bool operator ==(Object other) => other is _Numbers && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// The numbers that a value of [kind] can be, or null if it can be more.
_Numbers? _numbers(_Kind kind) => switch (kind) {
  final _Numbers numbers => numbers,
  _Value.integer => const _Numbers(integer: true),
  _Value.floating => const _Numbers(floating: true),
  _Value.nullValue => const _Numbers(none: true),
  _ => null,
};

/// The lanes of each field, positional fields first and then by name.
final class _Record(final RecordType type, final List<_Kind> fields)
    implements _Kind {
  @override
  late final List<Lane> lanes = [for (final f in fields) ...f.lanes];

  @override
  late final String key =
      '(${type.getDisplayString()}:${fields.map((f) => f.key).join(',')})';

  @override
  bool operator ==(Object other) => other is _Record && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// The value of an expression: what holds it, and its words.
final class _Typed(final _Kind kind, final List<ValueId> lanes) {
  new of(_Kind kind, ValueId word) : this(kind, [word]);

  ValueId get word => lanes.single;

  /// The same words under other facts.
  _Typed as(_Kind kind) => _Typed(kind, lanes);
}

/// An evaluated argument of a call.
typedef _Argument = ({String? name, _Typed value});

bool _int(DartType? type) =>
    type != null && type.isDartCoreInt && type.nullabilitySuffix == .none;

bool _neverCompletes(Expression expression) =>
    expression.staticType is NeverType &&
    expression.staticType!.nullabilitySuffix == .none;

/// The kinds that have a general word.
bool _representable(_Kind kind) =>
    kind is _Instances ||
    kind is _Numbers ||
    const {
      _Value.integer,
      _Value.floating,
      _Value.boolean,
      _Value.optionalBoolean,
      _Value.string,
      _Value.optionalString,
      _Value.managed,
      _Value.nullValue,
    }.contains(kind);
