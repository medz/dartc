import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

import 'binding.dart';
import 'constant.dart';
import 'elements.dart';
import 'source.dart';
import 'types.dart';

/// A program as objects that keep the answers to what is asked more than once.
/// Only what the translation reaches is made.
final class Model(final Program program) {
  Types get types => program.types;
  Declarations get declarations => program.declarations;
  Headers get headers => program.headers;
  Members get members => program.members;
  Algebra get algebra => program.algebra;

  String text(NameId name) => program.names.text(name);

  /// The line and the column of a place in [file], from 1 on.
  (int, int) lineOf(SourceFile file, int offset) {
    final (:line, :column) = positionIn(file.tree.source, offset);
    return (line, column);
  }

  /// The library that was asked for, whose [entryPoint] runs.
  late final LibraryElement root = library(program.libraries.root);

  /// What starts the program: the function `main` that [root] declares or
  /// exports.
  /// [Scripts](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20940-L20990)
  TopLevelFunctionElement? get entryPoint {
    for (final id in program.scopes.givenBy(root.file)) {
      if (text(declarations.name(id)) != 'main') continue;
      if (elementOf(id) case final TopLevelFunctionElement main) return main;
    }
    return null;
  }

  /// Where errors name [element].
  (SourceFile, int) placeOf(Element element) {
    final id = switch (element) {
      InstanceElement(:final id) ||
      DeclaredFunction(:final id) ||
      PropertyInducingElement(:final id) ||
      TypeAliasElement(:final id) => id,
      _ => throw ArgumentError.value(element),
    };
    final file = declarations.fileOf(id);
    return (file, file.tree.start(declarations.nodeOf(id)));
  }

  // Types.

  final _types = <DartType?>[];

  DartType type(TypeId id) {
    if (id.index >= _types.length) {
      _types.length = types.length;
    }
    return _types[id.index] ??= _made(id, id, isNullable: false);
  }

  /// The type [id], which is [of] or that with a `?` behind it.
  DartType _made(TypeId id, TypeId of, {required bool isNullable}) =>
      switch (types.kind(of)) {
        .dynamicType => DynamicType(this, id),
        .voidType => VoidType(this, id),
        .never => NeverType(this, id),
        .nullType => InterfaceType(
          this,
          id,
          _class(headers.nullClass),
          const [],
        ),
        .interface => InterfaceType(this, id, _class(types.classOf(of)), [
          for (final argument in types.arguments(of)) type(argument),
        ], isNullable: isNullable),
        .futureOr => InterfaceType(this, id, futureOrElement, [
          type(types.partOf(of)),
        ], isNullable: isNullable),
        .nullable =>
          types.partOf(of) == TypeId.never
              ? nullType
              : _made(id, types.partOf(of), isNullable: true),
        .function => FunctionType(this, id, isNullable: isNullable),
        .record => RecordType(this, id, isNullable: isNullable),
        .variable => TypeParameterType(
          this,
          id,
          variable(types.variableOf(of)),
          isNullable: isNullable,
        ),
        .promoted => TypeParameterType(
          this,
          id,
          variable(types.variableOf(of)),
          narrowed: type(types.promotionOf(of)),
          isNullable: isNullable,
        ),
        .none || .unknown || .bound => throw StateError(
          'No value has the type ${program.texts.of(id)}.',
        ),
      };

  final _variables = <VariableId, TypeParameterElement>{};

  TypeParameterElement variable(VariableId id) =>
      _variables[id] ??= TypeParameterElement(this, id);

  /// The type parameters that [owner], which is [id], has itself.
  List<TypeParameterElement> variablesOf(DeclarationId id, Element owner) {
    if (id.isNone) return const [];
    final (first, count) = headers.variablesOf(id);
    return [
      for (var i = 0; i < count; i++)
        variable(VariableId(first.index + i))..owner = owner,
    ];
  }

  /// A type that is a subtype of nothing but `Object?` and itself, which no
  /// program can name.
  late final DartType someType = freshVariable('_').type;

  late final DartType dynamicType = type(.dynamicType);
  late final DartType voidType = type(.voidType);
  late final DartType neverType = type(.never);
  late final nullType = type(.nullType) as InterfaceType;
  late final objectType = type(headers.objectType) as InterfaceType;
  late final objectQuestionType = type(headers.objectOrNull) as InterfaceType;
  late final InterfaceType intType = _core('int');
  late final InterfaceType doubleType = _core('double');
  late final InterfaceType numType = _core('num');
  late final InterfaceType boolType = _core('bool');
  late final InterfaceType stringType = _core('String');
  late final InterfaceType symbolType = _core('Symbol');
  late final InterfaceType typeType = _core('Type');
  late final InterfaceType functionClass = _core('Function');
  late final InterfaceType recordClass = _core('Record');
  late final InterfaceType enumType = _core('Enum');
  late final InterfaceElement iterableElement = coreElement('Iterable');
  late final InterfaceElement listElement = coreElement('List');
  late final InterfaceElement mapElement = coreElement('Map');
  late final InterfaceElement setElement = coreElement('Set');
  late final InterfaceElement futureElement = _class(headers.future);
  late final InterfaceElement futureOrElement = _class(headers.futureOr);
  late final InterfaceElement streamElement = _class(
    program.asyncClass('Stream'),
  );

  InterfaceElement coreElement(String name) => _class(program.coreClass(name));
  InterfaceType _core(String name) => coreElement(name).instantiate(const []);

  InterfaceType iterableType(DartType element) =>
      iterableElement.instantiate([element]);
  late final InterfaceType iterableDynamicType = iterableType(dynamicType);
  late final InterfaceType futureDynamicType = futureType(dynamicType);

  /// A type parameter that no program can name.
  TypeParameterElement freshVariable(String name) {
    final first = types.addVariables([program.names.add(name)]);
    types.setBound(first, headers.objectOrNull);
    return variable(first);
  }

  InterfaceType futureType(DartType value) =>
      futureElement.instantiate([value]);
  InterfaceType streamType(DartType event) =>
      streamElement.instantiate([event]);
  InterfaceType listType(DartType element) =>
      listElement.instantiate([element]);
  InterfaceType mapType(DartType key, DartType value) =>
      mapElement.instantiate([key, value]);

  /// The record type with fields of the types [positional] and [named].
  RecordType recordType(
    List<DartType> positional,
    Map<String, DartType> named,
  ) => type(
    types.record(
      [for (final t in positional) t.id],
      [
        for (final MapEntry(:key, :value) in named.entries)
          NamedType(program.names.add(key), value.id),
      ],
    ),
  ) as RecordType;

  /// The type of a function that takes values of the types [parameters] and
  /// gives a [result].
  FunctionType functionType(DartType result, List<DartType> parameters) => type(
    types.function(result.id, positional: [for (final p in parameters) p.id]),
  ) as FunctionType;

  bool isSubtypeOf(DartType a, DartType b) =>
      algebra.subtypes.isSubtype(a.id, b.id);

  /// Whether null is a value of [type].
  bool isNullable(DartType type) => algebra.subtypes.isNullable(type.id);

  /// Whether null is a value of no instance of [type].
  bool isNonNullable(DartType type) => isSubtypeOf(type, objectType);

  DartType leastUpperBound(DartType a, DartType b) =>
      type(algebra.bounds.up(a.id, b.id));

  /// [type] without null.
  DartType promoteToNonNull(DartType type) =>
      this.type(algebra.subtypes.nonNull(type.id));

  late final Bindings bindings = Bindings(this);
  late final Covariance covariance = Covariance(program);

  /// What tells the members of a value of [type].
  InterfaceType interfaceOf(DartType type) =>
      this.type(program.lookup.interfaceOf(type.id)) as InterfaceType;

  final _erased = <DartType, DartType>{};

  /// [type] with what each extension type in it is at run time.
  DartType erased(DartType type) =>
      _erased[type] ??= this.type(members.erased(type.id));

  final _normal = <DartType, DartType>{};

  /// The type that stands at run time for all types that mean the same as
  /// [type]. An extension type is its representation.
  /// [Normalization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/normalization.md#L32-L129)
  DartType normalize(DartType type) => _normal[type] ??= this.type(
    algebra.canonical.normalize(members.erased(type.id)),
  );

  /// [type] with others in the place of some type parameters.
  DartType replace(DartType type, Map<VariableId, TypeId> others) {
    TypeId of(TypeId type) {
      if (!types.isOpen(type)) return type;
      switch (types.kind(type)) {
        case .variable:
          return others[types.variableOf(type)] ?? type;
        case .promoted:
          // What was found out of the parameter says nothing of another type.
          final variable = types.variableOf(type);
          return others[variable] ??
              types.promoted(variable, of(types.promotionOf(type)));
        default:
          return types.mapParts(type, of);
      }
    }

    return this.type(of(type.id));
  }

  /// Which objects of a shape can have a type, and which shapes a static type
  /// has all of.
  final shapes = Pairs(), staticShapes = Pairs();

  // Declarations.

  late final List<Element?> _elements = List.filled(declarations.length, null);

  InterfaceElement _class(ClassId id) => elementOf(id)! as InterfaceElement;

  LibraryElement library(Library library) =>
      (_elements[library.id.index] ??= LibraryElement(this, library))
          as LibraryElement;

  LibraryElement libraryOf(DeclarationId id) =>
      library(declarations.libraryOf(id));

  late final List<LibraryElement> libraries = [
    for (final file in program.libraries.all) library(file),
  ];

  /// What declares [id], or null if nothing does.
  Element? elementOf(DeclarationId id) =>
      _elements[id.index] ??= switch (declarations.kind(id)) {
        .none => null,
        .library => libraryOf(id),
        .classLike => ClassElement(this, id),
        .mixin => MixinElement(this, id),
        .enumeration => EnumElement(this, id),
        .extensionType => ExtensionTypeElement(this, id),
        .extension => ExtensionElement(this, id),
        .alias => TypeAliasElement(this, id),
        .function => _function(id),
        .constructor => ConstructorElement(
          this,
          id,
          ownerOf(id) as InterfaceElement,
          declarations.name(id),
        ),
        .variable when _isInLibrary(id) => TopLevelVariableElement(this, id),
        .variable || .constant || .enumValues => FieldElement(this, id),
      };

  bool _isInLibrary(DeclarationId id) =>
      !declarations.kind(declarations.ownerOf(id)).hasMembers;

  Element _function(DeclarationId id) {
    final modifiers = declarations.modifiers(id);
    if (modifiers.has(.getter)) return GetterElement(this, id);
    if (modifiers.has(.setter)) return SetterElement(this, id);
    return _isInLibrary(id)
        ? TopLevelFunctionElement(this, id)
        : MethodElement(this, id);
  }

  Element ownerOf(DeclarationId id) => elementOf(declarations.ownerOf(id))!;

  /// The function that reads or calls [id], or that sets it.
  ExecutableElement memberOf(DeclarationId id, Slot slot) =>
      switch (elementOf(id)) {
        final PropertyInducingElement variable =>
          slot == .set ? variable.setter! : variable.getter,
        final ExecutableElement function => function,
        final other => throw StateError('$other is no function.'),
      };

  /// The parameters in the [list] of [owner], whose types are in [shape] with
  /// its type parameters as [arguments].
  List<FormalParameterElement> parametersIn(
    ExecutableElement owner,
    Tree tree,
    Place list,
    FunctionShape shape,
    List<TypeId> arguments,
  ) {
    var position = 0;
    FormalParameterElement parameter(Node node) {
      final modifiers = ParameterParts(tree.rightPlace(node)).modifiers(tree);
      final isNamed = modifiers.has(.named);
      final name = _argumentName(tree.leftName(node), modifiers);
      final type = isNamed
          ? shape.named(shape.indexOf(name)).type
          : shape.positional(position++);
      return FormalParameterElement(
        owner,
        node,
        text(name),
        this.type(types.open(type, arguments)),
        isNamed: isNamed,
        isRequired: isNamed
            ? modifiers.has(.isRequired)
            : !modifiers.has(.optional),
        modifiers: modifiers,
      );
    }

    return [
      for (var i = 0; i < tree.count(list); i++)
        parameter(tree.itemNode(list, i)),
    ];
  }

  /// The name of a private variable that a parameter sets is public to calls.
  NameId _argumentName(NameId name, Modifiers modifiers) {
    final sets = modifiers.has(Modifiers.isThis | .isFinal | .isVar);
    return sets && program.names.isPrivate(name)
        ? program.names.add(text(name).substring(1))
        : name;
  }

  final _annotations = <DeclarationId, List<Constant>>{};

  /// The annotations in front of [id].
  List<Constant> annotationsOf(DeclarationId id) => _annotations[id] ??= () {
    if (id.isNone) return const <Constant>[];
    final file = declarations.fileOf(id), tree = file.tree;
    if (!tree.hasAnnotations) return const <Constant>[];
    var node = declarations.nodeOf(id);
    if (tree.kind(node) == .variable) node = _listOf(tree, node);
    return annotationsIn(file, declarations.ownerOf(id), node);
  }();

  /// The annotations in front of [node], which is directly in [owner].
  List<Constant> annotationsIn(
    SourceFile file,
    DeclarationId owner,
    Node node,
  ) {
    final tree = file.tree, list = tree.annotations(node);
    if (list == .none) return const [];
    final body = Inference(
      program,
      owner,
      source: file,
    ).inferAnnotations([list]);
    final expressions = ConstantExpressions(
      program.constants,
      owner,
      body,
      source: file,
    );
    return [
      for (var i = 0; i < tree.count(list); i++)
        constant(expressions.inContext(tree.itemNode(list, i))),
    ];
  }

  /// What declares [variable] together with those beside it.
  Node _listOf(Tree tree, Node variable) {
    for (var i = variable.index + 1; ; i++) {
      final node = Node(i);
      if (tree.kind(node) != .variables) continue;
      final list = tree.rightPlace(node);
      for (var j = 0; j < tree.count(list); j++) {
        if (tree.itemNode(list, j) == variable) return node;
      }
    }
  }

  final _constants = <ConstantId, Constant>{};

  Constant constant(ConstantId id) => _constants[id] ??= Constant(this, id);

  // Sources.

  final _sources = <DeclarationId, Source>{};

  /// The source of [id], which is [root].
  Source sourceOf(DeclarationId id, Element root) => _sources[id] ??= Source(
    this,
    declarations.fileOf(id),
    program.constants.bodyOf(id),
    root,
  );
}

/// The answers to a question about two types.
final class Pairs() {
  final _known = PairTable();

  bool of(DartType a, DartType b, bool Function() ask) {
    final known = _known.of(a.id.index, b.id.index);
    if (known != 0) return known == 2;
    final answer = ask();
    _known.set(a.id.index, b.id.index, answer ? 2 : 1);
    return answer;
  }
}
