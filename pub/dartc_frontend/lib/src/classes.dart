part of '../dartc_frontend.dart';

/// The types of dart:core whose values are no objects with fields.
const _ownKinds = {
  'Object',
  'Null',
  'num',
  'int',
  'double',
  'bool',
  'String',
  'Function',
  'Record',
};

bool _hasOwnKind(InterfaceElement element) =>
    element.library.isDartCore && _ownKinds.contains(element.name) ||
    _isPrimitive(element) && _Observer.of(element) == null;

bool _isPrimitive(Element? element) =>
    element != null && element.library.isPrimitive;

/// [type], or the first that it declares to be if its class is one that the
/// libraries of the language keep to themselves. Null if there is none.
InterfaceType? _publicType(InterfaceType type) {
  final library = type.element.library;
  final isHidden = type.element.isPrivate || library.uri.path.startsWith('_');
  if (!library.isInSdk || !isHidden) return type;
  return [
    ...type.interfaces,
    ?type.superclass,
    ...type.mixins,
  ].where((t) => !t.isDartCoreObject).map(_publicType).nonNulls.firstOrNull;
}

/// What is known of the class of a reference, and whether it can be null.
/// Construction supplies one of [classes], a conditional takes the union, and
/// calls carry that evidence. They are in the order of their tags. An instance
/// of one of [types] can be of any class that the program turns out to create.
final class _Instances(
  final List<_Class> classes, {
  final List<InterfaceType> types = const [],
  final bool nullable = false,

  /// Whether every object has the arguments of its one type, not just some that
  /// are subtypes of them.
  final bool isOwn = false,
}) implements _Kind {
  this
    : assert(_areOrdered(classes)),
      assert(!isOwn || classes.isEmpty && types.length == 1);

  static bool _areOrdered(List<_Class> classes) =>
      classes.indexed.skip(1).every((c) => classes[c.$1 - 1].tag < c.$2.tag);

  @override
  List<Lane> get lanes => const [.pointer];

  @override
  late final String key = [
    [
      if (classes.firstOrNull case final c?) '${c.element.name}@$_tags',
      for (final t in types) '*${t.key}',
    ].join('|'),
    if (isOwn) '=',
    if (nullable) '?',
  ].join();
  late final String _tags = _tagsKey([for (final c in classes) c.tag]);

  _Instances get nonNull =>
      nullable ? _Instances(classes, types: types, isOwn: isOwn) : this;

  _Instances get orNull => nullable
      ? this
      : _Instances(classes, types: types, nullable: true, isOwn: isOwn);

  int get length => classes.length + types.length;

  /// Whether one word names each object.
  bool get areNamed =>
      !classes.any((c) => _isValue(c.element)) &&
      !types.any((t) => _isValue(t.element));

  /// This where a value also has each of some types.
  late final promoted = <DartType, _Instances>{};

  /// Neither side has a class or type within one of its own types, so only
  /// those of the other can hold it.
  _Instances union(_Instances other) {
    if (isOwn || other.isOwn) {
      return isOwn && other.isOwn && types.single == other.types.single
          ? (other.nullable ? orNull : this)
          : _open.union(other._open);
    }
    bool isWithin(InterfaceType t, List<InterfaceType> types) =>
        types.any((w) => hasShapes(t, w));
    bool isOneOf(_Class c, List<InterfaceType> types) =>
        types.any((w) => hasShape(c.shape, w));
    final wider = [
      for (final t in other.types)
        if (!isWithin(t, types)) t,
    ];
    final more = [
      for (final c in other._classesBeyond(this))
        if (!isOneOf(c, types)) c,
    ];
    if (wider.isEmpty && more.isEmpty) return other.nullable ? orNull : this;
    return _Instances(
      [...classes.where((c) => !isOneOf(c, wider)), ...more]
        ..sort((a, b) => a.tag.compareTo(b.tag)),
      types: [...types.where((t) => !isWithin(t, wider)), ...wider],
      nullable: nullable || other.nullable,
    );
  }

  /// The [classes] that [other] does not have, both in the order of their tags.
  List<_Class> _classesBeyond(_Instances other) {
    final known = other.classes, beyond = <_Class>[];
    var i = 0;
    for (final c in classes) {
      while (i < known.length && known[i].tag < c.tag) {
        i++;
      }
      if (i == known.length || known[i] != c) beyond.add(c);
    }
    return beyond;
  }

  /// These objects and those whose arguments are subtypes of theirs.
  _Instances get _open =>
      isOwn ? _Instances(classes, types: types, nullable: nullable) : this;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _Instances &&
          other.nullable == nullable &&
          other.isOwn == isOwn &&
          _areSame(other.classes, classes) &&
          _areSame(other.types, types);

  static bool _areSame(List<Object> a, List<Object> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  @override
  late final int hashCode = Object.hash(
    nullable,
    isOwn,
    Object.hashAll([for (final c in classes) c.tag]),
    Object.hashAll([for (final t in types) t.id.index]),
  );
}

bool _isSubtype(InterfaceType a, DartType b) => a.model.isSubtypeOf(a, b);

/// Where a field is: its first word, how it holds a value, and how many words
/// every object with this field has at least.
final class _Field(
  final int slot,
  final _Kind kind,
  final int size, {
  final _Content? content,

  /// Whether it is the second half of an object of lanes.
  final bool isUpper = false,
}) {
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _Field &&
          other.slot == slot &&
          other.size == size &&
          other.kind == kind;

  @override
  int get hashCode => Object.hash(slot, kind);
}

/// Whether a field that can be null ever is, and whether it is ever anything
/// else, as far as the program is built. The [readers] rely on that.
final class _Content() {
  bool hasNull = false, hasValue = false;
  final readers = <_Unit>{};
}

/// A member of a class: its code, the field that it reads or writes, or the
/// [handler] that gets an Invocation instead of a call.
final class _Member(
  final _Routine routine, {
  final _Field? field,
  final _Routine? handler,
}) {
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _Member &&
          other.routine == routine &&
          other.routine.inherited == routine.inherited &&
          other.field == field &&
          other.handler == handler;

  @override
  int get hashCode => routine.hashCode;
}

/// The field at one place that several classes have as their [members]. No test
/// has to tell them apart to read it.
_Field? _sameField(List<_Member> members) {
  if (members.length < 2) return null;
  _Field? common = members.first.field;
  for (final _Member(:field) in members) {
    if (field == null ||
        common == null ||
        field.kind is _Late ||
        (field.slot, field.kind) != (common.slot, common.kind)) {
      return null;
    }
    common = _Field(
      field.slot,
      field.kind,
      min(field.size, common.size),
      // Nothing is known of two that only lie at the same place.
      content: identical(field.content, common.content) ? field.content : null,
    );
  }
  return common;
}

/// What an expression asks of an object. Private names belong to `library`. If
/// the object `isOwn`, it is `this`, whose type arguments no type hides, and
/// what a call passes has the types that these tell.
typedef _Message = ({
  _Access access,
  String name,
  LibraryElement library,
  List<DartType> types,
  bool isOwn,
});

/// A mixin that a class applies several times has a member, a field and a
/// superclass for each, which its place among them from the lowest tells.
typedef _Layer = ({InterfaceType type, int nth});
typedef _SuperOf = ({InterfaceElement element, int nth});

final class const _FieldOf(final FieldElement field, [final int nth = 0]) {
  @override
  bool operator ==(Object other) =>
      other is _FieldOf && other.field == field && other.nth == nth;

  @override
  int get hashCode => field.hashCode * 31 + nth;
}

/// The `element` of a `layer` that implements something, the `field` that it
/// stands for, and its type if the class changes that where it is `inherited`.
typedef _Implementation = ({
  ExecutableElement element,
  _Layer layer,
  _Field? field,
  FunctionType? inherited,
});

/// Where names mean something else than for all: private ones of a [library],
/// and those of a super call [after] a layer.
final class _Scoped(final LibraryElement? library, final _SuperOf? after) {
  @override
  bool operator ==(Object other) =>
      other is _Scoped && other.library == library && other.after == after;

  @override
  int get hashCode => Object.hash(library, after);
}

/// What a name [found] in a class, and the member that it was at last, if the
/// arguments of the class were [own].
final class _Known(final _Implementation? found) {
  bool isMade = false;
  List<DartType>? own;
  _Member? member;
}

/// A class with the types that its type parameters stand for, where those
/// without code of their own go by the names of the parameters. Its [tag]
/// tells as much at run time.
final class _Class(
  final InterfaceType type,
  @override final int tag,
  final _Objects objects,
) extends _Reified {
  @override
  bool get holdsAll => objects.sources.isSeparate;

  @override
  List<DartType> get arguments => type.typeArguments;

  @override
  List<TypeParameterElement> get parameters => element.typeParameters;

  late final InterfaceType shape = type.objectShape;

  InterfaceElement get element => type.element;
  Model get model => type.model;
  late final kind = _Instances([this]);

  late final _Class? parent = switch (type.superclass) {
    null => null,
    InterfaceType(:final element) when _hasOwnKind(element) => null,
    // Every enum has its index before its own fields.
    _ when element is EnumElement => null,
    final base => objects.at(base),
  };

  /// This class, its mixins from the last to the first, then its superclass
  /// with the mixins of that.
  late final List<_Layer> layers = () {
    final result = [
      if (parent case final parent?)
        for (final (type: layer, :nth) in parent.layers)
          (
            type: substitute(layer, [
              for (final p in parent.parameters) p.own,
            ], type.superclass!.typeArguments) as InterfaceType,
            nth: nth,
          ),
      if (parent == null)
        for (var base = type.superclass; base != null; base = base.superclass)
          (type: base, nth: 0),
    ];
    for (final t in [...type.mixins, type]) {
      final below = result.where((l) => l.type.element == t.element);
      result.insert(0, (type: t, nth: below.length));
    }
    return result;
  }();

  /// Where each field is. A field takes one word for each lane.
  late final fields = _layout();
  @override
  late final int size = fields.values.lastOrNull?.size ?? _reserved;
  int get _reserved =>
      parent?.size ?? _observer?.size ?? (element is EnumElement ? 1 : 0);
  late final _observer = _Observer.of(element);
  @override
  late final InstanceEdges edges = (strong: references, weak: _observer?.weak);

  /// The slots that hold objects.
  late final references = [
    for (final f in fields.values)
      for (final (i, lane) in f.kind.lanes.indexed)
        if (lane.traced && _observer?.weak.slots.contains(f.slot + i) != true)
          f.slot + i,
  ];

  @override
  late final int borrowed = fields.values.fold(
    0,
    (bits, f) => bits | _borrowedLanes(f.kind, f.slot),
  );

  Map<_FieldOf, _Field> _layout() {
    final result = {...?parent?.fields};
    var next = _reserved;
    final own = layers.take(type.mixins.length + 1).toList();
    for (final (type: layer, :nth) in own.reversed) {
      final scope = _ClassScope(layer);
      final fields = <(FieldElement, _Kind)>[];
      for (final f in _instanceFields(layer.element)) {
        final type = scope.resolve(f.type);
        final kind = objects.sources._heldKind(
          type,
          late: f.isLate,
          made: objects.sources._creationOf(f, scope),
        );
        fields.add((f, kind ?? (throw const _OutsideSlice())));
      }
      final size = fields.fold(next, (n, f) => n + f.$2.lanes.length);
      for (final (f, kind) in fields) {
        final content =
            !objects.sources.isSeparate && kind is! _Late && _canBeNull(kind)
            ? objects.contents[f] ??= _Content()
            : null;
        result[_FieldOf(f, nth)] = _Field(
          next,
          kind,
          size,
          content: content,
          isUpper: element.isLanes && next > _reserved,
        );
        next += kind.lanes.length;
      }
    }
    return result;
  }

  /// The member that an instance with the type arguments [own] has for
  /// [message], or for a super call the one [after] a layer.
  /// [Lookup](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3363-L3388)
  _Member? member(_Message message, {_SuperOf? after, List<DartType>? own}) {
    if (message.access == .getter && message.name == 'index') {
      if (_index case final index?) return index;
    }
    final name = message.name;
    final library = name.startsWith('_') ? message.library : null;
    final names = after == null && library == null
        ? _names
        : _otherNames[_Scoped(library, after)] ??= [{}, {}, {}];
    final access = message.access == .call ? _Access.method : message.access;
    final known = names[access.index][name] ??= _Known(_find(message, after));
    if (message.types.isNotEmpty) return _memberOf(known.found, message, own);
    if (!known.isMade || !identical(own, known.own)) {
      known
        ..member = _memberOf(known.found, message, own)
        ..own = own
        ..isMade = true;
    }
    return known.member;
  }

  _Member? _memberOf(
    _Implementation? found,
    _Message message,
    List<DartType>? own,
  ) {
    if (found == null) return _forwarder(message, own);
    final (element: e, :layer, :field, :inherited) = found;
    return _Member(
      _Routine(
        e,
        [..._given(layer.type, own), ...message.types],
        nth: layer.nth,
        place: field?.kind is _Late ? field : null,
        inherited: inherited,
      ),
      field: field,
    );
  }

  /// What public names stand for: methods, getters and setters.
  final List<Map<String, _Known>> _names = [{}, {}, {}];

  /// The same for private names by their library, and for what a super call
  /// finds.
  final _otherNames = <_Scoped, List<Map<String, _Known>>>{};

  /// What the first layer that implements [message] declares for it, of those
  /// that come [after] one.
  _Implementation? _find(_Message message, _SuperOf? after) {
    final from = after == null
        ? 0
        : 1 +
              layers.indexWhere(
                (l) => (element: l.type.element, nth: l.nth) == after,
              );
    for (final layer in layers.skip(from)) {
      if (_declared(layer.type.element, message) case final e?) {
        final field = switch (e) {
          PropertyAccessorElement(
            isOriginVariable: true,
            variable: final FieldElement f,
          ) =>
            fields[_FieldOf(f, layer.nth)],
          _ => null,
        };
        return (
          element: e,
          layer: layer,
          field: field,
          inherited: layer == layers[from] || e.formalParameters.isEmpty
              ? null
              : inheritedType(e, [
                  if (after == null)
                    element
                  else
                    for (final l in layers.skip(from)) l.type.element,
                ]),
        );
      }
    }
    return null;
  }

  /// What the arguments of the supertype [layer] are where [own] are those of
  /// this class.
  List<DartType> _given(InterfaceType layer, List<DartType>? own) => own == null
      ? layer.typeArguments
      : [
          for (final t in layer.typeArguments)
            substitute(t, [for (final p in parameters) p.own], own).normal,
        ];

  /// What the interface has for [message] without an implementation.
  /// [Forwarders](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3601-L3645)
  _Member? _forwarder(_Message message, List<DartType>? own) {
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final promised = element.getInterfaceMember(
      from,
      name,
      isSetter: access == .setter,
    );
    final object = model.objectType.element;
    // No code of its library can tell this class what a private name needs,
    // but it can have a forwarder from a class of that library.
    final handler =
        name.startsWith('_') &&
            from != element.library &&
            !_inheritsForwarder(from, promised)
        ? _Routine(object.getMethod('noSuchMethod')!, const [])
        : this.handler;
    if (promised == null ||
        handler == null ||
        (promised is MethodElement) != (access == .method || access == .call)) {
      return null;
    }
    final e = promised;
    final owner = type.asInstanceOf(e.enclosingElement as InterfaceElement)!;
    return _Member(
      _Routine(e, [..._given(owner, own), ...types], isForwarder: true),
      handler: handler,
    );
  }

  /// Whether a superclass of [library] has a forwarder for its private member
  /// [promised], for which it has no code.
  bool _inheritsForwarder(LibraryElement library, ExecutableElement? promised) {
    if (promised == null) return false;
    for (
      var type = element.supertype;
      type != null;
      type = type.element.supertype
    ) {
      final above = type.element;
      if (above.library == library &&
          !above.isAbstract &&
          type.asInstanceOf(promised.enclosingElement as InterfaceElement) !=
              null) {
        return true;
      }
    }
    return false;
  }

  /// The noSuchMethod of this class unless it is the one of Object.
  late final _Routine? handler = () {
    final found = member((
      access: .method,
      name: 'noSuchMethod',
      library: element.library,
      types: const [],
      isOwn: false,
    ))!.routine;
    final owner = found.element.enclosingElement;
    return owner is ClassElement && owner.isDartCoreObject ? null : found;
  }();

  /// The index of every enum value is its first word. No declaration tells so.
  _Member? get _index {
    if (element is! EnumElement) return null;
    final index = element.getInterfaceMember(element.library, 'index')!;
    final routine = _Routine(index, const []);
    return _Member(routine, field: _Field(0, _Value.integer, 1));
  }

  static ExecutableElement? _declared(InterfaceElement e, _Message message) {
    final (:access, :name, :library, types: _, isOwn: _) = message;
    final found = switch (access) {
      .method || .call => e.getMethod(name),
      .getter => e.getGetter(name),
      .setter => e.getSetter(name),
    };
    return found == null ||
            found.isStatic ||
            found.isAbstract ||
            name.startsWith('_') && found.library != library
        ? null
        : found;
  }
}
