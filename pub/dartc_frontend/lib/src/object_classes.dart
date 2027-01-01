part of '../dartc_frontend.dart';

final class _Objects(final LibraryMir sources) {
  Model get model => sources.model;

  late final _finalizable = <InterfaceElement, bool>{};

  // Finalizable includes nullable types and FutureOr recursively.
  bool includesFinalizable(DartType type) => switch (type) {
    TypeParameterType(:final element) => includesFinalizable(element.bound),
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

  /// The declarations that have members for objects.
  late final Set<InterfaceElement> elements = _elements();

  Set<InterfaceElement> _elements() {
    final (:own, :standard) = sources.libraries;
    return {
      for (final library in own) ...[...library.classes, ...library.enums],
      for (final library in standard) ...[
        ...library.classes.where((c) => !_hasOwnKind(c)),
        ...library.enums,
      ],
      for (final library in [...own, ...standard]) ...library.mixins,
    };
  }

  /// The tag of the class among [classes] that most lists have, if there is
  /// one. That for elements which are objects comes first.
  int? usual(List<_Class> classes) {
    for (final c in classes) {
      if (identical(c.element, _list)) return c.tag;
    }
    return null;
  }

  late final _list = ownClass('_GrowableList');

  /// The first tag after those of general values.
  static const firstTag = 6;

  /// The tags of the classes of the program, which do not depend on the
  /// libraries it uses. Subclasses follow their superclass, so that a type test
  /// compares few ranges of tags.
  late final Map<InterfaceElement, int> _numbers = () {
    final lasting = sources.numbering == null
        ? null
        : sources._tags as _LastingTags;
    var tag = firstTag;
    return {
      for (final e in _inherited([
        for (final library in sources.libraries.own) ...[
          ...library.classes,
          ...library.enums,
        ],
      ]))
        if (e.typeParameters.isEmpty && !_isAbstract(e))
          e: () {
            _tagNames[tag] = _wordsOf(e);
            return lasting?.ofClass(e) ?? tag++;
          }(),
    };
  }();

  /// The tag behind [_numbers].
  int get endTag => firstTag + _numbers.length;

  static bool _isAbstract(InterfaceElement e) =>
      e is MixinElement || e is ClassElement && e.isAbstract;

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

  /// What the fields that can be null hold.
  final contents = <FieldElement, _Content>{};

  final _simple = <InterfaceElement, _Class>{};

  /// The class of [e], which has no type parameters. If it is abstract, it has
  /// no objects and no tag. One of the libraries gets its tag here, since the
  /// tables by tag of each program have a place for every class that has one.
  _Class plainAt(InterfaceElement e) => _simple[e] ??= _Class(
    e.thisType,
    _isAbstract(e)
        ? -1
        : _numbers[e] ?? sources._tags.take(e, _rootOf(e), .plain),
    this,
  );

  /// The class right below Object that [e] extends. Type tests are mostly of
  /// classes with the same one.
  static InterfaceElement _rootOf(InterfaceElement e) {
    final parent = e.supertype?.element;
    return parent == null || parent.supertype == null ? e : _rootOf(parent);
  }

  /// The constructors known to be small, or not to be.
  final plain = <ConstructorElement, bool>{};

  /// The concrete classes under each type that they implement.
  late final _implementations = _index();

  Map<InterfaceElement, List<InterfaceElement>> _index() {
    final byType = <InterfaceElement, List<InterfaceElement>>{};
    for (final c in elements) {
      if (_isAbstract(c)) continue;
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

  /// A program that is built again and again is there sooner if a receiver of
  /// more classes than these has one function that looks at them, in place of
  /// each call. It can run slower for that.
  static const _several = 8;

  /// Whether only the end tells which classes instances of [type] can have,
  /// since the libraries declare more of them than most programs use.
  bool isOpen(InterfaceElement type) => _outline
      ? _closed(type)?.any((e) => e.typeParameters.isNotEmpty) ?? true
      : isOpenOld(type);

  bool isOpenOld(InterfaceElement type) =>
      isGeneric(type) ||
      sources.numbering != null &&
          (_implementations[type]?.length ?? 0) > _several ||
      (_implementations[type]?.any(
            (e) => sources.libraries.standard.contains(e.library),
          ) ??
          false);

  /// The classes of the objects that the program makes so far.
  final created = <_Class>{};

  /// The tags of the classes without objects so far.
  late final unused = {..._numbers.values};

  /// Whatever has the tag of [c] comes with a call of this, since members that
  /// no object can be the receiver of have no code, and a choice that would lead
  /// to them is taken out.
  void create(_Class c) {
    if (!created.add(c)) return;
    unused.remove(c.tag);
    _within.add(c);
    sources._arguments.declare(c.type);
  }

  /// Whether [create] was told of the classes of all objects that the constants
  /// are and that [operations] make. Only a [NewInstance] can have the tag of a
  /// class. NewArray, NewByteList and Activate have tags of their own, which no
  /// member takes for its receiver, and only the optimizer makes a NewChain.
  bool knowsAll(List<MirOp> operations) {
    final unknown = {
      for (final c in [..._simple.values, ..._generic.values, ?_root])
        if (c.tag >= 0 && !created.contains(c)) c.tag,
    };
    return !sources.constants.values.any((c) => unknown.contains(c.tag)) &&
        !operations.any(
          (op) => op is NewInstance && unknown.contains(op.classTag),
        );
  }

  /// The classes that an instance of [type] can have, once the whole program
  /// is built.
  List<_Class> within(InterfaceType type) =>
      sources._ask(() => _within.of(type), .classes, type);

  late final _within = _ClassesWithin();

  /// The classes whose objects can run the code that a class has for [type].
  List<_Class> _owned(InterfaceType type) =>
      sources._ask(() => _within.own.of(type), .ownClasses, type);

  /// The classes of the objects that the types of [kind] tell of.
  Iterable<_Class> typed(_Instances kind) =>
      kind.types.expand(kind.isOwn ? _owned : within);

  /// The classes that a value of [kind] can have.
  List<_Class> all(_Instances kind) => switch (kind) {
    _Instances(types: [], :final classes) => classes,
    _Instances(classes: [], types: [final type], :final isOwn) =>
      isOwn ? _owned(type) : within(type),
    _ => {
      ...kind.classes,
      ...typed(kind),
    }.toList()..sort((a, b) => a.tag.compareTo(b.tag)),
  };

  /// [kind] with its classes, once all are known.
  _Instances whole(_Instances kind) =>
      _Instances(all(kind), nullable: kind.nullable);

  /// What a reference of [type] can denote, if the program declares it.
  _Instances? declared(DartType type) {
    if (type is! InterfaceType || !elements.contains(type.element)) return null;
    return _shaped(type.staticShape);
  }

  /// What can run the code that a class or mixin has for [type].
  _Instances? receivers(InterfaceType type) {
    if (!elements.contains(type.element)) return null;
    final shape = receiverShapeOf(type);
    return _receivers[shape] ??= _ownKind(_shaped(shape));
  }

  final _receivers = <DartType, _Instances>{};

  _Instances _ownKind(_Instances kind) => switch (kind) {
    _Instances(types: [_], classes: []) => _Instances(
      const [],
      types: kind.types,
      nullable: kind.nullable,
      isOwn: true,
    ),
    _ => kind,
  };

  _Instances _shaped(InterfaceType shape) =>
      _declared[shape] ??= _declare(shape);

  final _declared = <DartType, _Instances>{};

  _Instances _declare(InterfaceType type) {
    final nullable = type.isNullable;
    if (!_outline) return _declareOld(type);
    final plain = type.element.instantiate(type.typeArguments);
    final closed = _closed(type.element);
    if (closed == null || closed.any((e) => e.typeParameters.isNotEmpty)) {
      return _Instances(const [], types: [plain], nullable: nullable);
    }
    return _Instances(
      [
        for (final e in closed)
          if (hasShape(plainAt(e).shape, plain)) plainAt(e),
      ]..sort((a, b) => a.tag.compareTo(b.tag)),
      nullable: nullable,
    );
  }

  /// The concrete classes under [e] if its own library has them all.
  List<InterfaceElement>? _closed(InterfaceElement e) =>
      _closedUnder.putIfAbsent(e, () {
        if (e is EnumElement) return [e];
        if (!_isHidden(e)) return null;
        final found = [if (!_isAbstract(e)) e];
        for (final c in [
          ...e.library.classes,
          ...e.library.enums,
          ...e.library.mixins,
        ]) {
          if (c == e || !c.allSupertypes.any((t) => t.element == e)) continue;
          if (c is! EnumElement && !_isHidden(c)) return null;
          if (!_isAbstract(c)) found.add(c);
        }
        return found;
      });

  /// Whether only the library of [e] can have classes right below it. Others
  /// can name a private one by an alias.
  bool _isHidden(InterfaceElement e) =>
      e.isClosed ||
      e.isPrivate &&
          !e.library.declarations.whereType<TypeAliasElement>().any(
            (a) => switch (a.aliasedType) {
              InterfaceType(:final element) =>
                element == e && !a.name.startsWith('_'),
              _ => false,
            },
          );

  final _closedUnder = <InterfaceElement, List<InterfaceElement>?>{};

  _Instances _declareOld(InterfaceType type) {
    final nullable = type.isNullable;
    final plain = type.element.instantiate(type.typeArguments);
    // A lone class is known at once.
    return isGeneric(type.element) ||
            isOpen(type.element) && _implementations[type.element]!.length > 1
        ? _Instances(const [], types: [plain], nullable: nullable)
        : _Instances(
            [
              for (final e
                  in _implementations[type.element] ??
                      const <InterfaceElement>[])
                if (hasShape(plainAt(e).shape, plain)) plainAt(e),
            ]..sort((a, b) => a.tag.compareTo(b.tag)),
            nullable: nullable,
          );
  }

  // The public Object() constructor creates a stateless object whose
  // only property is identity. Its exact class is distinct from the
  // declared Object domain, which includes all non-null values.
  _Class? _root;
  final _generic = <DartType, _Class>{};

  /// What the libraries declare for the values of [type], which have no
  /// class of their own here.
  _Class core(InterfaceType type) => _generic[type] ??= _Class(type, -1, this);

  final _own = <String, ClassElement>{};

  final _ownFunctions = <String, TopLevelFunctionElement>{};

  /// The function [name], which the libraries keep to themselves.
  /// Only one library may declare it, private or not.
  _Routine ownFunction(String name, List<DartType> arguments) {
    Iterable<TopLevelFunctionElement> found() => sources.libraries.standard
        .map((library) => library.getTopLevelFunction(name))
        .nonNulls;
    assert(found().length < 2, 'Several libraries declare $name.');
    return _Routine(
      _ownFunctions[name] ??=
          found().firstOrNull ?? (throw const _OutsideSlice()),
      arguments,
    );
  }

  /// The class [name], which the libraries keep to themselves.
  _Class own(String name, List<DartType> arguments) =>
      at(ownType(name, arguments));

  InterfaceType ownType(String name, List<DartType> arguments) =>
      ownClass(name).instantiate(arguments);

  ClassElement ownClass(String name) => _own[name] ??=
      sources.libraries.standard
          .map((library) => library.getClass(name))
          .nonNulls
          .firstOrNull ??
      (throw const _OutsideSlice());

  /// An iterable is usually tested by what it holds. A subclass of a generic
  /// base often shares code with its siblings for the same type arguments.
  /// Otherwise keep all instantiations of one class in a single range.
  Object _familyOf(InterfaceType type) {
    if (type.asInstanceOf(model.iterableElement) case final it?) {
      return it.typeArguments.single;
    }
    final base = _rootOf(type.element);
    return base != type.element && base.typeParameters.isNotEmpty
        ? type.asInstanceOf(base)!
        : type.element;
  }

  /// A new tag for [type], which has no objects yet.
  int _tagFor(InterfaceType type) {
    final tag = sources._tags.take(
      type.objectShape,
      _familyOf(type),
      _rowsOf(type),
    );
    unused.add(tag);
    return tag;
  }

  /// Which rows are for the generic class of [type].
  _Tagged _rowsOf(InterfaceType type) {
    bool isBelow(InterfaceElement e) => type.asInstanceOf(e) != null;
    if (isBelow(ownClass('_List'))) return .list;
    if (isBelow(model.iterableElement)) return .iterable;
    return isBelow(model.mapElement) ? .map : .generic;
  }

  _Class at(InterfaceType type) {
    if (type.isDartCoreObject) {
      return _root ??= _Class(type, sources._tags.take('Object'), this);
    }
    if (type.typeArguments.isEmpty) {
      return elements.contains(type.element)
          ? plainAt(type.element)
          : (throw const _OutsideSlice());
    }
    if (!elements.contains(type.element)) throw const _OutsideSlice();
    final shape = type.objectShape;
    if (shape.typeArguments.any((t) => t.isAny)) throw const _OutsideSlice();
    if (_generic[shape] case final known?) return known;
    sources._countClass(shape);
    return _generic[shape] = _Class(
      withArguments(
        type,
        ownTypes(type.element.typeParameters, shape.typeArguments),
      ),
      _tagFor(type),
      this,
    );
  }
}
