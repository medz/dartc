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
    element?.library?.uri.toString() ==
    'package:dartc_libraries/primitives.dart';

/// [type], or the first that it declares to be if its class is one that the
/// libraries of the language keep to themselves. Null if there is none.
InterfaceType? _publicType(InterfaceType type) {
  final library = type.element.library;
  final isHidden =
      type.element.isPrivate || library.uri.path.startsWith('dartc.');
  if (!library.isInSdk || !isHidden) return type;
  return [
    ...type.interfaces,
    ?type.superclass,
    ...type.mixins,
  ].where((t) => !t.isDartCoreObject).map(_publicType).nonNulls.firstOrNull;
}

/// What is known of the class of a reference, and whether it can be null.
/// Construction supplies one of [classes], a conditional takes the union, and
/// calls carry that evidence. An instance of one of [types] can be of any
/// class that the program turns out to create.
final class _Instances(
  final List<_Class> classes, {
  final List<InterfaceType> types = const [],
  final bool nullable = false,
}) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  late final String key = [
    [
      for (final c in classes) '${c.element.name}@${c.tag}',
      for (final t in types) '*${_typeKey(t)}',
    ].join('|'),
    if (nullable) '?',
  ].join();

  _Instances get nonNull => nullable ? _Instances(classes, types: types) : this;

  _Instances get orNull =>
      nullable ? this : _Instances(classes, types: types, nullable: true);

  int get length => classes.length + types.length;

  /// Neither side has a class or type within one of its own types, so only
  /// those of the other can hold it.
  _Instances union(_Instances other) {
    bool isWithin(InterfaceType t, List<InterfaceType> types) =>
        types.any((w) => _hasShape(t, w));
    final wider = [
      for (final t in other.types)
        if (!isWithin(t, types)) t,
    ];
    final more = [
      for (final c in other.classes)
        if (!classes.contains(c) && !isWithin(c.shape, types)) c,
    ];
    if (wider.isEmpty && more.isEmpty) return other.nullable ? orNull : this;
    return _Instances(
      [...classes.where((c) => !isWithin(c.shape, wider)), ...more]
        ..sort((a, b) => a.tag.compareTo(b.tag)),
      types: [...types.where((t) => !isWithin(t, wider)), ...wider],
      nullable: nullable || other.nullable,
    );
  }

  @override
  bool operator ==(Object other) => other is _Instances && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

bool _isSubtype(InterfaceType a, DartType b) =>
    a.element.library.typeSystem.isSubtypeOf(a, b);

/// Whether some type with the shape [own] is a subtype of one with the shape
/// [wide].
bool _hasShape(InterfaceType own, InterfaceType wide) {
  final base = own.asInstanceOf(wide.element);
  if (base == null) return false;
  final system = own.element.library.typeSystem;
  return _objectShape(base).typeArguments.indexed
      .every((t) => system.isSubtypeOf(t.$2, wide.typeArguments[t.$1]));
}

/// The first word of a field, how it holds a value, and how many words every
/// object with this field has at least.
typedef _Field = ({int slot, _Kind kind, int size});

/// A member of a class: its code, the field that it reads or writes, or the
/// [handler] that gets an Invocation instead of a call.
typedef _Member = ({_Routine routine, _Field? field, _Routine? handler});

/// The field that each of [classes] has at the same place, if several do. No
/// test has to tell them apart to read it.
_Field? _sameField(List<_Class> classes, _Member Function(_Class) lookup) {
  if (classes.length < 2) return null;
  final fields = [for (final c in classes) lookup(c).field];
  _Field? common = fields.first;
  for (final field in fields) {
    if (field == null ||
        common == null ||
        field.kind is _Late ||
        (field.slot, field.kind) != (common.slot, common.kind)) {
      return null;
    }
    if (field.size < common.size) common = field;
  }
  return common;
}

/// What an expression asks of an object. Private names belong to [library]. If
/// the object [isOwn], it is `this`, whose type arguments no type hides, and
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
typedef _FieldOf = ({FieldElement field, int nth});
typedef _SuperOf = ({InterfaceElement element, int nth});

/// A class with the types that its type parameters stand for, where those
/// without code of their own go by the names of the parameters. Its [tag]
/// tells as much at run time.
final class _Class(
  final InterfaceType type,
  @override final int tag,
  final _Objects objects,
) extends _Reified {
  @override
  List<DartType> get arguments => type.typeArguments;

  @override
  List<TypeParameterElement> get parameters => element.typeParameters;

  late final InterfaceType shape = _objectShape(type);

  InterfaceElement get element => type.element;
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
        result[(field: f, nth: nth)] = (slot: next, kind: kind, size: size);
        next += kind.lanes.length;
      }
    }
    return result;
  }

  /// The member that an instance with the type arguments [own] has for
  /// [message], or for a super call the one [after] a layer.
  /// [Lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3361-L3386)
  _Member? member(_Message message, {_SuperOf? after, List<DartType>? own}) {
    if (message.access == .getter && message.name == 'index') {
      if (_index case final index?) return index;
    }
    var found = after == null;
    for (final (type: layer, :nth) in layers) {
      if (found) {
        if (_declared(layer.element, message) case final e?) {
          final field = switch (e) {
            PropertyAccessorElement(
              isOriginVariable: true,
              variable: final FieldElement f,
            ) =>
              fields[(field: f, nth: nth)],
            _ => null,
          };
          return (
            routine: _Routine(e, [
              ..._given(layer, own),
              ...message.types,
            ], nth: nth),
            field: field,
            handler: null,
          );
        }
      } else {
        found = (element: layer.element, nth: nth) == after;
      }
    }
    return _forwarder(message, own);
  }

  /// What the arguments of the supertype [layer] are where [own] are those of
  /// this class.
  List<DartType> _given(InterfaceType layer, List<DartType>? own) => own == null
      ? layer.typeArguments
      : [
          for (final t in layer.typeArguments)
            normalize(
              substitute(t, [for (final p in parameters) p.own], own),
              element.library.typeSystem,
            ),
        ];

  /// What the interface has for [message] without an implementation.
  /// [Forwarders](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3599-L3643)
  _Member? _forwarder(_Message message, List<DartType>? own) {
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final promised = element.getInterfaceMember(
      .forLibrary(from, access == .setter ? '$name=' : name),
    );
    final object = type.element.library.typeProvider.objectType.element;
    // No code of its library can tell this class what a private name needs.
    final handler = name.startsWith('_') && from != element.library
        ? _Routine(object.getMethod('noSuchMethod')!, const [])
        : this.handler;
    if (promised == null ||
        handler == null ||
        (promised is MethodElement) != (access == .method || access == .call)) {
      return null;
    }
    final e = promised.baseElement;
    final owner = type.asInstanceOf(e.enclosingElement as InterfaceElement)!;
    return (
      routine: _Routine(e, [..._given(owner, own), ...types]),
      field: null,
      handler: handler,
    );
  }

  /// The noSuchMethod of this class unless it is the one of Object.
  _Routine? get handler {
    final found = member((
      access: .method,
      name: 'noSuchMethod',
      library: element.library,
      types: const [],
      isOwn: false,
    ))!.routine;
    final owner = found.element.enclosingElement;
    return owner is ClassElement && owner.isDartCoreObject ? null : found;
  }

  /// The index of every enum value is its first word. No declaration tells so.
  _Member? get _index {
    if (element is! EnumElement) return null;
    final index = element.lookUpGetter(
      name: 'index',
      library: element.library,
    )!;
    final routine = _Routine(index.baseElement, const []);
    return (
      routine: routine,
      field: (slot: 0, kind: _Value.integer, size: 1),
      handler: null,
    );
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

final class _Objects(final LibraryMir sources) {
  late final _finalizable = <InterfaceElement, bool>{};

  // Finalizable includes nullable types and FutureOr recursively.
  bool includesFinalizable(DartType type) => switch (type) {
    TypeParameterType(:final bound) => includesFinalizable(bound),
    InterfaceType() when type.isDartAsyncFutureOr => includesFinalizable(
      type.typeArguments.single,
    ),
    InterfaceType() => finalizable(type.element),
    _ => false,
  };

  bool finalizable(InterfaceElement type) {
    bool marker(InterfaceElement e) => e.name == 'Finalizable' && _isForeign(e);
    return _finalizable[type] ??=
        marker(type) || type.allSupertypes.any((t) => marker(t.element));
  }

  /// The declarations that have objects, in the order of the tags. The
  /// classes of the program come first, so their tags do not depend on the
  /// libraries it uses. Subclasses follow their superclass, so that a type
  /// test compares few ranges of tags.
  late final Set<InterfaceElement> elements = _elements();

  Set<InterfaceElement> _elements() {
    final own = {
      for (final unit in sources.units) unit.declaredFragment!.element,
    };
    final standard = sources._declarations.standard;
    return {
      ..._inherited([
        for (final library in own) ...[...library.classes, ...library.enums],
      ]),
      ..._inherited([
        for (final library in standard) ...[
          ...library.classes.where((c) => !_hasOwnKind(c)),
          ...library.enums,
        ],
      ]),
      for (final library in [...own, ...standard]) ...library.mixins,
    };
  }

  /// [classes] with each before its subclasses, and those before any other.
  static Iterable<InterfaceElement> _inherited(List<InterfaceElement> classes) {
    final under = <InterfaceElement?, List<InterfaceElement>>{};
    final all = classes.toSet();
    for (final c in classes) {
      final parent = c.supertype?.element;
      (under[all.contains(parent) ? parent : null] ??= []).add(c);
    }
    Iterable<InterfaceElement> below(InterfaceElement? parent) => [
      for (final c in under[parent] ?? const <InterfaceElement>[]) ...[
        c,
        ...below(c),
      ],
    ];
    return below(null);
  }

  /// The tags of [elements] that no object has. Each class of a generic
  /// declaration has a tag of its own.
  late final unused = {
    for (final (tag, e) in elements.indexed)
      if (e.typeParameters.isNotEmpty ||
          e is MixinElement ||
          e is ClassElement && e.isAbstract)
        tag,
  };

  /// The classes without type parameters.
  late final Map<InterfaceElement, _Class> classes = {
    for (final (tag, e) in elements.indexed)
      if (e.typeParameters.isEmpty) e: _Class(e.thisType, tag, this),
  };

  /// The constructors known to be small, or not to be.
  final plain = <ConstructorElement, bool>{};

  /// The concrete classes under each type that they implement.
  late final _implementations = _index();

  Map<InterfaceElement, List<InterfaceElement>> _index() {
    final byType = <InterfaceElement, List<InterfaceElement>>{};
    for (final c in elements) {
      if (c is MixinElement || c is ClassElement && c.isAbstract) continue;
      for (final e in {c, for (final type in c.allSupertypes) type.element}) {
        (byType[e] ??= []).add(c);
      }
    }
    return byType;
  }

  /// Whether instances of [type] can be of generic classes, which are only
  /// known at the end.
  bool isGeneric(InterfaceElement type) =>
      _implementations[type]?.any((e) => e.typeParameters.isNotEmpty) ?? false;

  /// Whether only the end tells which classes instances of [type] can have,
  /// since the libraries declare more of them than most programs use.
  bool isOpen(InterfaceElement type) =>
      isGeneric(type) ||
      (_implementations[type]?.any(
            (e) => sources._declarations.standard.contains(e.library),
          ) ??
          false);

  /// The classes of the objects that the program makes so far.
  final created = <_Class>{};

  void create(_Class c) {
    if (created.add(c)) sources._arguments.declare(c.type);
  }

  /// The classes that an instance of [type] can have, once the whole program
  /// is built.
  List<_Class> within(InterfaceType type) =>
      sources._ask(() => _within.of(type));

  late final _within = _Within(
    created,
    (c, type) => _hasShape(c.shape, type as InterfaceType),
    (c) => c.tag,
  );

  /// Where the objects of [kind], which share an implementation, have [f].
  _Field place(_Instances kind, _FieldOf f) =>
      (kind.classes.firstOrNull ?? at(kind.types.single)).fields[f] ??
      (throw const _OutsideSlice());

  /// The classes that a value of [kind] can have.
  List<_Class> all(_Instances kind) => kind.types.isEmpty
      ? kind.classes
      : ({...kind.classes, for (final t in kind.types) ...within(t)}.toList()
          ..sort((a, b) => a.tag.compareTo(b.tag)));

  /// [kind] with its classes, once all are known.
  _Instances whole(_Instances kind) =>
      _Instances(all(kind), nullable: kind.nullable);

  /// What a reference of [type] can denote, if the program declares it.
  _Instances? declared(DartType type) {
    if (type is! InterfaceType || !elements.contains(type.element)) return null;
    final shape = sources._staticShape(type);
    return _declared[shape] ??= _declare(shape);
  }

  final _declared = <InterfaceType, _Instances>{};

  _Instances _declare(InterfaceType type) {
    final nullable = type.nullabilitySuffix != .none;
    final plain = type.element.instantiate(
      typeArguments: type.typeArguments,
      nullabilitySuffix: .none,
    );
    // A lone class is known at once.
    return isGeneric(type.element) ||
            isOpen(type.element) && _implementations[type.element]!.length > 1
        ? _Instances(const [], types: [plain], nullable: nullable)
        : _Instances([
            for (final e in _implementations[type.element] ?? const [])
              if (_hasShape(classes[e]!.shape, plain)) classes[e]!,
          ], nullable: nullable);
  }

  // The public Object() constructor creates a stateless object whose
  // only property is identity. Its exact class is distinct from the
  // declared Object domain, which includes all non-null values.
  _Class? _root;
  final _generic = <InterfaceType, _Class>{};

  /// What the libraries declare for the values of [type], which have no
  /// class of their own here.
  _Class core(InterfaceType type) => _generic[type] ??= _Class(type, -1, this);

  final _own = <String, ClassElement>{};

  final _ownFunctions = <String, TopLevelFunctionElement>{};

  /// The function [name], which the libraries keep to themselves.
  _Routine ownFunction(String name, List<DartType> arguments) => _Routine(
    _ownFunctions[name] ??=
        sources._declarations.standard
            .map((library) => library.getTopLevelFunction(name))
            .nonNulls
            .firstOrNull ??
        (throw const _OutsideSlice()),
    arguments,
  );

  /// The class [name], which the libraries keep to themselves.
  _Class own(String name, List<DartType> arguments) =>
      at(ownType(name, arguments));

  InterfaceType ownType(String name, List<DartType> arguments) =>
      ownClass(name)
          .instantiate(typeArguments: arguments, nullabilitySuffix: .none);

  ClassElement ownClass(String name) => _own[name] ??=
      sources._declarations.standard
          .map((library) => library.getClass(name))
          .nonNulls
          .firstOrNull ??
      (throw const _OutsideSlice());

  _Class at(InterfaceType type) {
    if (type.isDartCoreObject) {
      return _root ??= _Class(type, sources._tag(heap: true), this);
    }
    if (type.typeArguments.isEmpty) {
      return classes[type.element] ?? (throw const _OutsideSlice());
    }
    if (!elements.contains(type.element)) throw const _OutsideSlice();
    return _generic[_objectShape(type)] ??= _Class(
      _withArguments(
        type,
        _ownTypes(type.element.typeParameters, type.typeArguments),
      ),
      sources._tag(heap: true),
      this,
    );
  }
}
