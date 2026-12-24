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

  /// What a constructor returns, which nothing reads.
  nothing([.word]),

  /// Where the count of the arguments of the command is, and after it their
  /// address.
  arguments([.word]),

  /// What C passes for a pointer, or where it has a struct or union.
  address([.address]);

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

  /// What these and [other] have in common, or null for nothing.
  _Kind? within(_Numbers other) {
    final common = _Numbers(
      none: none && other.none,
      integer: integer && other.integer,
      floating: floating && other.floating,
    );
    if (common.none) return common;
    return integer && other.integer || floating && other.floating
        ? common.present
        : null;
  }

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

/// The lanes of each field, [positional] ones first and then those with
/// [names]. A word before them says whether there is a record at all. The
/// empty record has only that word.
final class _Record(
  final int positional,
  final List<String> names,
  final List<_Kind> fields, {
  final bool nullable = false,
}) implements _Kind {
  bool get _flagged => nullable || fields.isEmpty;

  @override
  late final List<Lane> lanes = [
    if (_flagged) .word,
    for (final f in fields) ...f.lanes,
  ];

  /// What a type test finds first: how many fields there are, and the names.
  late final String shape = '$positional{${names.join(',')}}';

  @override
  late final String key =
      '($shape:${fields.map((f) => f.key).join(',')})${nullable ? '?' : ''}';

  _Record get present => nullable ? _Record(positional, names, fields) : this;
  _Record get orNull => _Record(positional, names, fields, nullable: true);

  /// The same shape with a general word for each field.
  late final _Record general = _Record(positional, names, [
    for (final _ in fields) _Value.managed,
  ]);

  @override
  bool operator ==(Object other) => other is _Record && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

List<DartType> _fieldTypes(RecordType type) => [
  for (final f in type.positionalFields) f.type,
  for (final f in type.namedFields) f.type,
];

/// The value of an expression: what holds it, and its words. It has the
/// static type [type], if any is known, which can say more than its kind. An
/// object that was just made has exactly the type arguments that [made] says.
final class _Typed(
  final _Kind kind,
  final List<ValueId> lanes, [
  final DartType? type,
  final InterfaceType? made,
]) {
  new of(_Kind kind, ValueId word) : this(kind, [word]);

  ValueId get word => lanes.single;

  /// The same words under other facts.
  _Typed as(_Kind kind) => _Typed(kind, lanes, type, made);

  _Typed typed(DartType type) => _Typed(kind, lanes, type, made);

  /// The same words where they are the object [made], if that is known.
  _Typed created(InterfaceType? made) => made == null || kind is! _Instances
      ? this
      : _Typed(kind, lanes, made, made);

  /// The same words where nothing names the [variables].
  _Typed outside(Set<TypeParameterElement> variables, TypeSystem system) {
    T? closed<T extends DartType>(T? type) =>
        type == null || variablesOf(type).any(variables.contains) ? null : type;
    return _Typed(
      _outside(kind, variables, system),
      lanes,
      closed(type),
      closed(made),
    );
  }
}

/// [kind] as far as it can be told without the [variables].
_Kind _outside(
  _Kind kind,
  Set<TypeParameterElement> variables,
  TypeSystem system,
) => switch (kind) {
  _Functions(:final type?, :final targets, :final nullable) => _Functions(
    targets,
    type: closureOf(type, variables, system),
    nullable: nullable,
  ),
  _Record() => _Record(kind.positional, kind.names, [
    for (final f in kind.fields) _outside(f, variables, system),
  ], nullable: kind.nullable),
  _ => kind,
};

/// An evaluated argument of a call.
typedef _Argument = ({String? name, _Typed value});

bool _neverCompletes(Expression expression) =>
    expression.staticType is NeverType &&
    expression.staticType!.nullabilitySuffix == .none;

/// Whether only the libraries hold values of [kind]. They never let one out.
bool _isHidden(_Kind kind) =>
    kind is _Memory || kind is _Storage || kind is _Suspended;

/// Whether [kind] has a general word.
bool _representable(_Kind kind) =>
    kind is _Instances ||
    kind is _Functions ||
    kind is _Numbers ||
    kind is _Record && kind.fields.every(_representable) ||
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
