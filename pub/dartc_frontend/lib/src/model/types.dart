import 'package:dartc_analysis/dartc_analysis.dart';

import 'elements.dart';
import 'model.dart';
import 'shapes.dart';

/// A type with all that is asked of it more than once. There is one object for
/// each number of a type, so two are the same type only if they are the same
/// object.
sealed class DartType(final Model model, final TypeId id) {
  /// Whether this is another type with a `?` behind it.
  bool get isNullable => false;

  /// This without the `?` behind it.
  DartType get plain => this;
  DartType get orNull => model.type(model.types.nullable(id));

  /// This as programs write it.
  String get text => model.program.texts.of(id);

  /// Whether this stands for a type that code does not know.
  bool get isSome => identical(this, model.someType);

  /// Whether this is a type parameter that can stand for any type, one with
  /// code of its own included, or the mark for that in a shape.
  bool get isAny => false;

  /// Whether this names a type parameter that no function type in it binds.
  late final bool isOpen = _isOpen(id);

  bool _isOpen(TypeId type) {
    final types = model.types;
    if (!types.isOpen(type)) return false;
    if (types.kind(type) == .variable) {
      return type != model.someType.id &&
          type != model.otherType.id &&
          type != model.anyType.id;
    }
    if (types.kind(type) == .promoted) return true;
    var result = false;
    types.mapParts(type, (part) {
      result = result || _isOpen(part);
      return part;
    });
    return result;
  }

  /// This type with what each extension type in it is at run time.
  late final DartType erased = model.type(model.members.erased(id));

  /// The type that stands at run time for all types that mean the same as this
  /// one. An extension type is its representation.
  /// [Normalization](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/normalization.md#L32-L129)
  late final DartType normal = model.type(
    model.algebra.canonical.normalize(erased.id),
  );

  /// The type parameters that this names and no function type in it binds, in
  /// the order of their first use.
  late final Set<TypeParameterElement> variables = () {
    final result = <TypeParameterElement>{};
    model.types.eachVariable(id, (v) => result.add(model.variable(v)));
    return result;
  }();

  /// The least closed type that every value of this has.
  /// Whether this names a type parameter that is not one of [bound].
  bool isOpenBeyond(List<TypeParameterElement> bound) =>
      isOpen && variables.any((v) => !bound.contains(v));

  late final DartType closure = isOpen ? closureWithout(variables) : this;

  /// The greatest type that every value has which has this one.
  late final DartType least = isOpen ? _without(variables, false) : this;

  /// The least type without these [variables] that every value of this has.
  DartType closureWithout(Iterable<TypeParameterElement> variables) =>
      _without(variables, true);

  DartType _without(Iterable<TypeParameterElement> variables, bool isGreatest) {
    final closures = model.algebra.closures;
    var type = id;
    // Each of them can be in the bounds that others have, but not here.
    for (final v in variables) {
      type = isGreatest
          ? closures.greatestWithout(type, v.variable, 1)
          : closures.leastWithout(type, v.variable, 1);
    }
    return model.type(type);
  }

  /// A name that no other type has, whichever library declares its parts.
  late final String key = keyWithin(const []);

  /// The [key] where a type parameter counts from the last of [bound], the
  /// innermost, because their own names do not tell types apart. So a type with
  /// no others has one name, whatever is around it.
  /// [Function types](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2697-L2708)
  String keyWithin(List<TypeParameterElement> bound) =>
      bound.isEmpty || !isOpen ? _keyOf(const []) : _keyOf(bound);

  String _keyOf(List<TypeParameterElement> bound);

  String get _suffix => isNullable ? '?' : '';

  bool get isDartCoreObject => false;
  bool get isDartCoreNull => false;
  bool get isDartCoreInt => false;
  bool get isDartCoreDouble => false;
  bool get isDartCoreNum => false;
  bool get isDartCoreBool => false;
  bool get isDartCoreString => false;
  bool get isDartCoreList => false;
  bool get isDartCoreMap => false;
  bool get isDartCoreFunction => false;
  bool get isDartCoreRecord => false;
  bool get isDartAsyncFutureOr => false;
  bool get isDartAsyncFuture => false;

  /// Whether the values are the two or four numbers of `dart:typed_data` that
  /// an instruction takes at once.
  bool get isLanes => false;

  @override
  String toString() => model.program.texts.of(id);
}

String _keysOf(Iterable<DartType> types, List<TypeParameterElement> bound) =>
    types.map((t) => t.keyWithin(bound)).join(',');

final class DynamicType(super.model, super.id) extends DartType {
  @override
  String _keyOf(List<TypeParameterElement> bound) => 'dynamic';
}

final class VoidType(super.model, super.id) extends DartType {
  @override
  String _keyOf(List<TypeParameterElement> bound) => 'void';
}

final class NeverType(super.model, super.id) extends DartType {
  @override
  String _keyOf(List<TypeParameterElement> bound) => 'Never';
}

/// A class with its type arguments, `FutureOr` with its own, or `Null`.
final class InterfaceType(
  super.model,
  super.id,
  final InterfaceElement element,
  final List<DartType> typeArguments, {
  @override final bool isNullable = false,
}) extends DartType {
  @override
  late final InterfaceType plain = isNullable
      ? model.type(model.types.partOf(id)) as InterfaceType
      : this;

  /// This class with other type [arguments], and the `?` that this has.
  InterfaceType withArguments(List<DartType> arguments) =>
      element.instantiate(arguments, isNullable: isNullable);

  /// The type of [superclass] that every value of this has.
  InterfaceType? asInstanceOf(InterfaceElement superclass) {
    if (identical(superclass, element)) return plain;
    if (isDartCoreNull || isDartAsyncFutureOr) return null;
    final type = model.algebra.classes.supertypeOf(
      plain.id,
      superclass.classId,
    );
    return type == TypeId.none ? null : model.type(type) as InterfaceType;
  }

  InterfaceType _seen(InterfaceType type) =>
      substitute(type, element.typeParameters, typeArguments) as InterfaceType;

  late final InterfaceType? superclass = switch (element.supertype) {
    null => null,
    final type => _seen(type),
  };
  late final List<InterfaceType> mixins = [
    for (final type in element.mixins) _seen(type),
  ];
  late final List<InterfaceType> interfaces = [
    for (final type in element.interfaces) _seen(type),
  ];
  late final List<InterfaceType> allSupertypes = [
    for (final type in element.allSupertypes) _seen(type),
  ];

  bool _isCore(String name) => element.isCore(name);

  @override
  bool get isDartCoreObject => _isCore('Object');
  @override
  bool get isDartCoreNull => id == TypeId.nullType;
  @override
  bool get isDartCoreInt => _isCore('int');
  @override
  bool get isDartCoreDouble => _isCore('double');
  @override
  bool get isDartCoreNum => _isCore('num');
  @override
  bool get isDartCoreBool => _isCore('bool');
  @override
  bool get isDartCoreString => _isCore('String');
  @override
  bool get isDartCoreList => _isCore('List');
  @override
  bool get isDartCoreMap => _isCore('Map');
  @override
  bool get isDartCoreFunction => _isCore('Function');
  @override
  bool get isDartCoreRecord => _isCore('Record');
  @override
  late final bool isDartAsyncFutureOr = identical(
    element,
    model.futureOrElement,
  );
  @override
  bool get isDartAsyncFuture => identical(element, model.futureElement);
  @override
  bool get isLanes => element.isLanes;

  @override
  String _keyOf(List<TypeParameterElement> bound) {
    final InterfaceElement(:name, :library) = element;
    // Two libraries can have private classes of one name.
    final isKnown = library.isInSdk && !name.startsWith('_');
    final version = model.versions['${library.uri} $name'] ?? '';
    final from = isKnown ? '' : '@${library.uri}$version';
    final arguments = typeArguments.isEmpty
        ? ''
        : '<${_keysOf(typeArguments, bound)}>';
    return '$name$from$arguments$_suffix';
  }

  late final InterfaceType objectShape = objectShapeOf(this);
  late final InterfaceType staticShape = staticShapeOf(this);
}

/// A field of a record.
typedef RecordField = ({String? name, DartType type});

final class RecordType(
  super.model,
  super.id, {
  @override final bool isNullable = false,
}) extends DartType {
  /// How many values it has where those of the records in it count for these.
  late final int width = fields.fold(
    0,
    (n, t) => n + (t is RecordType ? t.width : 1),
  );

  @override
  late final RecordType plain = isNullable
      ? model.type(model.types.partOf(id)) as RecordType
      : this;

  late final List<RecordField> positionalFields = isNullable
      ? plain.positionalFields
      : [
          for (var i = 0; i < model.types.positionalFields(id); i++)
            (name: null, type: model.type(model.types.typeAt(id, i))),
        ];
  late final List<RecordField> namedFields = isNullable
      ? plain.namedFields
      : ([
          for (var i = 0; i < model.types.namedFields(id); i++)
            if (model.types.namedField(id, i) case final field)
              (name: model.text(field.name), type: model.type(field.type)),
        ]..sort((a, b) => a.name!.compareTo(b.name!)));

  /// The types of all fields, those with names at the end.
  late final List<DartType> fields = [
    for (final f in positionalFields) f.type,
    for (final f in namedFields) f.type,
  ];

  @override
  String _keyOf(List<TypeParameterElement> bound) {
    final positional = positionalFields.map((f) => f.type.keyWithin(bound));
    final named = namedFields.map(
      (f) => '${f.name}:${f.type.keyWithin(bound)}',
    );
    return '(${positional.join(',')};${named.join(',')})$_suffix';
  }
}

final class FunctionType(
  super.model,
  super.id, {
  @override final bool isNullable = false,
}) extends DartType {
  @override
  late final FunctionType plain = isNullable
      ? model.type(model.types.partOf(id)) as FunctionType
      : this;

  FunctionShape get _shape => model.types.shapeOf(plain.id);

  late final (VariableId, List<TypeId>) _opened = _shape.variableCount == 0
      ? (const VariableId(0), const [])
      : model.program.opened(plain.id);

  /// The type parameters of the functions, by which the other parts name them.
  late final List<TypeParameterElement> typeParameters = [
    for (final type in _opened.$2) model.variable(model.types.variableOf(type)),
  ];

  DartType _part(TypeId part) => model.type(model.types.open(part, _opened.$2));

  late final DartType returnType = _part(_shape.result);

  /// The parameters, those with names at the end by these.
  late final List<Parameter> formalParameters = [
    for (var i = 0; i < _shape.positionalCount; i++)
      Parameter(
        null,
        _part(_shape.positional(i)),
        isRequired: i < _shape.required,
      ),
    ...[
      for (var i = 0; i < _shape.namedCount; i++)
        if (_shape.named(i) case final own)
          Parameter(
            model.text(own.name),
            _part(own.type),
            isNamed: true,
            isRequired: own.isRequired,
          ),
    ]..sort((a, b) => a.name!.compareTo(b.name!)),
  ];

  /// This function with [types] in the place of its type parameters.
  FunctionType instantiate(List<DartType> types) => types.isEmpty
      ? this
      : model.type(
          model.types.instantiate(plain.id, [for (final t in types) t.id]),
        ) as FunctionType;

  @override
  String _keyOf(List<TypeParameterElement> bound) {
    final all = [...bound, ...typeParameters];
    final bounds = typeParameters.map((p) => p.bound.keyWithin(all));
    final parameters = formalParameters.map(
      (p) => [?p.name, if (p.isRequired) '!', p.type.keyWithin(all)].join(' '),
    );
    return '${returnType.keyWithin(all)} Function'
        '<${bounds.join(',')}>(${parameters.join(',')})$_suffix';
  }
}

/// A type parameter, which a test can have [narrowed] to a type.
final class TypeParameterType(
  super.model,
  super.id,
  final TypeParameterElement element, {
  final DartType? narrowed,
  @override final bool isNullable = false,
}) extends DartType {
  @override
  bool get isAny => element.isAny;

  @override
  late final TypeParameterType plain = isNullable
      ? model.type(model.types.partOf(id)) as TypeParameterType
      : this;

  @override
  String _keyOf(List<TypeParameterElement> bound) {
    final at = bound.lastIndexOf(element);
    if (at >= 0) return '${bound.length - 1 - at}$_suffix';
    return narrowed == null
        ? '${element.name}$_suffix'
        : '(${element.name} & $narrowed)$_suffix';
  }
}

/// A parameter of a function type, or one that a function declares.
base class Parameter(
  final String? name,
  final DartType type, {
  final bool isNamed = false,
  final bool isRequired = false,
}) {
  bool get isPositional => !isNamed;
  bool get isRequiredPositional => !isNamed && isRequired;
  bool get isOptionalPositional => !isNamed && !isRequired;
}

/// [type] with each of [parameters] replaced by the one of [arguments] at the
/// same place.
DartType substitute(
  DartType type,
  List<TypeParameterElement> parameters,
  List<DartType> arguments,
) {
  if (parameters.isEmpty || !type.model.types.isOpen(type.id)) return type;
  return type.model.replace(type, {
    for (final (i, type) in arguments.indexed) parameters[i].variable: type.id,
  });
}
