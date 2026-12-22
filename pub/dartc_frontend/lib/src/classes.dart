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
  'List',
  'Symbol',
  'Invocation',
  'WeakReference',
  'Expando',
  'Finalizer',
};

bool _hasOwnKind(InterfaceElement element) =>
    element.library.isDartCore && _ownKinds.contains(element.name) ||
    '${element.library.uri}' == 'dart:ffi' ||
    _isPrimitive(element);

bool _isPrimitive(Element? element) =>
    element?.library?.uri.toString() ==
    'package:dartc_libraries/primitives.dart';

/// The concrete classes a reference can denote, and whether it can be null.
/// Construction supplies a singleton, a conditional takes the union, and calls
/// carry that evidence. A reference of unknown origin can denote every class
/// of its static type.
final class _Instances(
  final List<_Class> classes, {
  final bool nullable = false,
}) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  String get key =>
      '${classes.map((c) => '${c.element.name}@${c.tag}').join('|')}'
      '${nullable ? '?' : ''}';

  _Instances get nonNull => nullable ? _Instances(classes) : this;

  @override
  bool operator ==(Object other) => other is _Instances && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

final class _Class(
  final InterfaceElement element,
  final int tag,
  final _Objects objects,
) {
  /// Known once the library of the class has been read.
  _ClassSource? get source => objects.sources._declarations.classes[element];

  late final type = _Instances([this]);

  /// The first slot of each field. A field takes one word for each lane.
  late final fields = _fields();
  late final int size = fields.keys.fold(
    0,
    (n, f) => n + objects.fieldKind(f).lanes.length,
  );

  /// The slots that hold objects.
  late final references = [
    for (final MapEntry(key: field, value: slot) in fields.entries)
      for (final (i, lane) in objects.fieldKind(field).lanes.indexed)
        if (lane.traced) slot + i,
  ];
  late final constructors = {
    for (final c in [...?source?.members].whereType<ConstructorDeclaration>())
      c.declaredFragment!.element: (body: c.body, initializers: c.initializers),
    if (source?.namePart case final PrimaryConstructorDeclaration c)
      c.declaredFragment!.element: (
        body: c.body?.body,
        initializers: c.body?.initializers ?? const <ConstructorInitializer>[],
      ),
  };

  Map<FieldElement, int> _fields() {
    if (element.thisType.isDartCoreObject) return {};
    final parent = element.supertype;
    if (element.typeParameters.isNotEmpty ||
        element.mixins.isNotEmpty ||
        parent == null) {
      throw const _OutsideSlice();
    }
    if (element is EnumElement) {
      if (_instanceFields(element).isNotEmpty) throw const _OutsideSlice();
      return {};
    }
    final base = parent.isDartCoreObject ? null : objects.of(parent.element);
    final slots = {...?base?.fields};
    var next = base?.size ?? 0;
    for (final f in _instanceFields(element)) {
      if (f.isLate || f.isExternal) throw const _OutsideSlice();
      slots[f] = next;
      next += objects.fieldKind(f).lanes.length;
    }
    return slots;
  }
}

final class _Objects(final LibraryMir sources) {
  late final _finalizable = <InterfaceElement, bool>{};

  // dart:ffi Finalizable includes nullable types and FutureOr recursively.
  bool includesFinalizable(DartType type) => switch (type) {
    TypeParameterType(:final bound) => includesFinalizable(bound),
    InterfaceType() when type.isDartAsyncFutureOr => includesFinalizable(
      type.typeArguments.single,
    ),
    InterfaceType() => finalizable(type.element),
    _ => false,
  };

  bool finalizable(InterfaceElement type) {
    bool marker(InterfaceElement e) =>
        e.name == 'Finalizable' && e.library.uri.toString() == 'dart:ffi';
    return _finalizable[type] ??=
        marker(type) || type.allSupertypes.any((t) => marker(t.element));
  }

  late final classes = _classes();

  /// The classes of the program come first, so their tags do not depend on
  /// the libraries it uses.
  Map<InterfaceElement, _Class> _classes() {
    final own = {
      for (final unit in sources.units) unit.declaredFragment!.element,
    };
    final elements = [
      for (final library in own) ...library.classes,
      for (final library in own) ...library.enums,
      for (final library in sources._declarations.standard) ...[
        ...library.classes.where((c) => !_hasOwnKind(c)),
        ...library.enums,
      ],
    ];
    return {
      for (final (tag, element) in elements.indexed)
        element: _Class(element, tag, this),
    };
  }

  /// The classes of the objects that the program can make.
  final created = <_Class>{};

  /// The classes of the program, and those of the libraries that it creates
  /// as far as is known.
  Iterable<_Class> get possible => classes.values.where(
    (c) => !_isStandard(c.element) || created.contains(c),
  );

  bool _isStandard(InterfaceElement element) =>
      sources._declarations.standard.contains(element.library);

  final _symbols = <(String, String), int>{};
  int symbol(String name, LibraryElement library) => _symbols.putIfAbsent((
    name.startsWith('_') ? '${library.uri}' : '',
    name,
  ), () => _symbols.length);

  /// Index each concrete class under its implementing types once. Entries
  /// and specializations use the same tag order even across libraries.
  late final _implementations = _index();

  Map<InterfaceElement, List<_Class>> _index() {
    final byType = <InterfaceElement, List<_Class>>{};
    for (final c in classes.values) {
      if (c.element case ClassElement(isAbstract: true)) continue;
      for (final e in {
        c.element,
        for (final type in c.element.allSupertypes) type.element,
      }) {
        if (classes.containsKey(e)) (byType[e] ??= []).add(c);
      }
    }
    return byType;
  }

  /// What a reference of [type] can denote, if it is a source class that some
  /// concrete class implements.
  _Instances? declared(DartType type) {
    if (type is! InterfaceType || type.typeArguments.isNotEmpty) return null;
    final concrete = _implementations[type.element];
    if (concrete == null) return null;
    return _Instances(concrete, nullable: type.nullabilitySuffix != .none);
  }

  // The public Object() constructor creates a stateless object whose
  // only property is identity. Its exact class is distinct from the
  // declared Object domain, which includes all non-null values.
  _Class? _root;

  _Class of(InterfaceElement element) {
    if (sources.entry != null && element.thisType.isDartCoreObject) {
      return _root ??= _Class(element, sources._tag(heap: true), this);
    }
    return classes[element] ?? (throw const _OutsideSlice());
  }

  _Kind fieldKind(FieldElement f) =>
      sources._fieldKind(f) ?? (throw const _OutsideSlice());

  int slot(FieldElement f) =>
      of(f.enclosingElement as InterfaceElement).fields[f.baseElement] ??
      (throw const _OutsideSlice());

  /// How many fields every object with the field [f] has at least.
  int sizeWith(FieldElement f) =>
      of(f.enclosingElement as InterfaceElement).size;
}
