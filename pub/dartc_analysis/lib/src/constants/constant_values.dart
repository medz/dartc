import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../failure.dart';
import '../ids.dart';
import '../inference.dart';
import '../program.dart';
import '../rewriting.dart';
import '../typed_body.dart';
import '../types.dart';
import 'constant_expressions.dart';
import 'constant_operators.dart';
import 'constants.dart';
import 'constructor_run.dart';

/// The arguments that a constructor is called with.
typedef Given = ({List<ConstantId> positional, Map<NameId, ConstantId> named});

/// Finds the values of constant variables, and makes constant instances.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12468-L12560)
final class ConstantValues(final Program program) {
  final constants = Constants();
  late final operators = ConstantOperators(constants);

  Declarations get _declarations => program.declarations;
  Types get _types => program.types;

  // Declarations.

  final _known = <DeclarationId, ConstantId>{};
  final _failures = <DeclarationId, ProgramFailure>{};
  final _inWork = <DeclarationId>{};

  /// The value of the constant variable or the value of an enum [id].
  ConstantId of(DeclarationId id) {
    if (_known[id] case final known?) return known;
    if (_failures[id] case final failure?) throw failure;
    if (!_inWork.add(id)) {
      _declarations.fail(id, 'value depends on itself');
    }
    try {
      return _known[id] = switch (_declarations.kind(id)) {
        .constant => _enumValue(id, bodyOf(id)),
        .enumValues => _enumValues(id),
        _ => _variable(id, bodyOf(id)),
      };
    } on ProgramFailure catch (failure) {
      _failures[id] = failure;
      rethrow;
    } finally {
      _inWork.remove(id);
    }
  }

  ConstantId _variable(DeclarationId id, TypedBody body) {
    final tree = _declarations.fileOf(id).tree;
    final value = tree.rightNode(_declarations.nodeOf(id));
    if (value.isNone) _declarations.fail(id, 'a constant needs a value');
    return ConstantExpressions(this, id, body, isContext: true).valueOf(value);
  }

  ConstantId _enumValue(DeclarationId id, TypedBody body) {
    final node = _declarations.nodeOf(id);
    final tree = _declarations.fileOf(id).tree;
    final arguments = Arguments(tree.placeAt(tree.rightPlace(node), 1));
    return ConstantExpressions(this, id, body, isContext: true).create(
      node,
      arguments.place == .none ? .none : arguments.values(tree),
      enumValue: id,
    );
  }

  ConstantId _enumValues(DeclarationId id) =>
      constants.collection(.list, program.members.typeOf(id), [
        for (final value in _declarations.inside(_declarations.ownerOf(id)))
          if (_declarations.kind(value) == .constant) of(value),
      ]);

  final _bodies = <DeclarationId, TypedBody>{};

  /// What is known of the code of the constructor or the variable [id].
  TypedBody bodyOf(DeclarationId id) {
    try {
      return _bodies[id] ??= Inference(program, id).infer();
    } on ProgramFailure catch (failure) {
      _inBodies.add(failure);
      rethrow;
    }
  }

  final _inBodies = <ProgramFailure>{};

  /// Whether [failure] is one of the code itself, whatever its values are.
  bool isInBody(ProgramFailure failure) => _inBodies.contains(failure);

  // Types.

  /// The type that the constant [value] has when the program runs.
  TypeId typeOf(ConstantId value) {
    switch (constants.kind(value)) {
      case .nullValue:
        return TypeId.nullType;
      case .trueValue || .falseValue:
        return _core('bool');
      case .integer:
        return _core('int');
      case .floating:
        return _core('double');
      case .text:
        return _core('String');
      case .symbol:
        return _core('Symbol');
      case .type:
        return _core('Type');
      case .record:
        final fields = constants.fieldsOf(value);
        final types = [for (final value in fields.values) typeOf(value)];
        final positional = types.length - fields.names.length;
        return _types.record(types.sublist(0, positional), [
          for (final (index, name) in fields.names.indexed)
            NamedType(name, types[positional + index]),
        ]);
      case .function:
        final id = constants.declarationOf(value);
        final type = program.members.typeOf(id);
        final arguments = constants.argumentsOf(value);
        return arguments.isEmpty ? type : _types.instantiate(type, arguments);
      case .constructor:
        return _tornOff(value);
      default:
        return constants.typeOf(value);
    }
  }

  TypeId _core(String name) => _types.interface(program.coreClass(name));

  TypeId _tornOff(ConstantId value) {
    final type = constants.typeOf(value), owner = _types.classOf(type);
    final own = program.members.constructorType(
      owner,
      constants.nameOf(value),
      _declarations.libraryOf(owner),
    );
    final (first, count) = program.headers.variablesOf(owner);
    return constants.isOpen(value)
        ? _types.generalize(own, first, count)
        : _types.substitute(own, first, _types.arguments(type));
  }

  /// Whether the `==` of [value] is the one of objects, and finds the same
  /// answer as `identical`.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3676-L3740)
  bool hasPrimitiveEquality(ConstantId value) {
    switch (constants.kind(value)) {
      case .floating:
        return false;
      case .record:
        return constants.fieldsOf(value).values.every(hasPrimitiveEquality);
      case .instance || .enumValue:
        final type = _types.classOf(constants.typeOf(value));
        final library = _declarations.libraryOf(type);
        for (final name in const ['==', 'hashCode']) {
          final key = _declarations.keyOf(
            program.names.add(name),
            library,
            .get,
          );
          final id = program.members.findImplementation(type, key);
          if (_declarations.ownerOf(id) != program.headers.object) return false;
        }
        return true;
      default:
        return true;
    }
  }

  // Instances.

  /// How many constructors wait for the arguments of the ones above them.
  int _depth = 0;

  /// The constant that the constructor [id] makes, which is an instance of
  /// [type] if it is not that of a factory. A class can have a constructor
  /// without a declaration.
  ConstantId create(
    TypeId type,
    DeclarationId id,
    Given given, {
    DeclarationId enumValue = .none,
  }) {
    final owner = _types.classOf(type);
    if (id != .none && _declarations.modifiers(id).has(.factory)) {
      return _made(type, id, given);
    }
    if (++_depth > 500) {
      _depth = 0;
      _declarations.fail(owner, 'value depends on itself');
    }
    final fields = <DeclarationId, ConstantId>{};
    run(type, id, given, fields);
    _depth--;
    if (_declarations.kind(owner) == .extensionType) return fields.values.first;
    final ordered = fields.keys.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    return constants.instance(type, [
      for (final field in ordered) ...[field.index, fields[field]!.index],
    ], enumValue);
  }

  /// Sets the [fields] of a new instance as the constructor [id] of [type]
  /// does.
  void run(
    TypeId type,
    DeclarationId id,
    Given given,
    Map<DeclarationId, ConstantId> fields,
  ) {
    var own = type;
    // A class that applies mixins has the constructors of the one above.
    while (id != .none && _types.classOf(own) != _declarations.ownerOf(id)) {
      own = above(own);
    }
    if (id == .none) {
      initialize(own, fields, const {});
      if (hasAbove(own)) run(above(own), unnamedAbove(own), given, fields);
      return;
    }
    ConstructorRun(this, own, id, fields).run(given);
  }

  /// Whether the instances of [type] have fields of a class above.
  bool hasAbove(TypeId type) {
    final owner = _types.classOf(type);
    return _declarations.kind(owner) == .classLike &&
        owner != program.headers.object;
  }

  /// The superclass of [type] with its type arguments.
  TypeId above(TypeId type) {
    final owner = _types.classOf(type);
    return _types.substitute(
      program.headers.superclassOf(owner),
      program.headers.variablesOf(owner).$1,
      _types.arguments(type),
    );
  }

  /// The constructor above [type] that is called without a word of it.
  DeclarationId unnamedAbove(TypeId type) {
    final above = _types.classOf(this.above(type));
    return program.members.runConstructorOf(
      above,
      .unnamed,
      _declarations.libraryOf(above),
    );
  }

  /// Sets the fields of [type] that have a value where they are declared. The
  /// [parameters] in the header of the class are known there.
  void initialize(
    TypeId type,
    Map<DeclarationId, ConstantId> fields,
    Map<Node, ConstantId> parameters,
  ) {
    for (final id in _declarations.inside(_types.classOf(type))) {
      if (!program.members.isField(id)) continue;
      final tree = _declarations.fileOf(id).tree;
      final node = _declarations.nodeOf(id), value = tree.rightNode(node);
      if (tree.kind(node) != .variable) continue;
      if (value.isNone) {
        if (!_declarations.modifiers(id).has(.isFinal)) {
          fields[id] = .nullValue;
        }
        continue;
      }
      if (_declarations.modifiers(id).has(.late)) continue;
      fields[id] = ConstantExpressions(
        this,
        id,
        bodyOf(id),
        type: type,
        parameters: parameters,
      ).valueOf(value);
    }
  }

  // Factories.

  /// What the factory [id] of [type] returns, which stands for another
  /// constructor or is one of the language.
  ConstantId _made(TypeId type, DeclarationId id, Given given) {
    if (_declarations.modifiers(id).has(.external)) {
      return _ofEnvironment(id, given);
    }
    final tree = _declarations.fileOf(id).tree;
    final parts = ConstructorParts(tree.rightPlace(_declarations.nodeOf(id)));
    final target = parts.target(tree), owner = _declarations.ownerOf(id);
    if (_types.classOf(type) == program.coreClass('Symbol')) {
      final name = constants.textOf(given.positional.single);
      return constants.symbol(program.names.add(name));
    }
    if (target.isNone) {
      _declarations.fail(id, 'a constant cannot run a function body');
    }
    final body = bodyOf(id);
    final made = _types.substitute(
      _types.shapeOf(body.type(target)).result,
      program.headers.variablesOf(owner).$1,
      _types.arguments(type),
    );
    return create(made, body.meaning(target).declaration, given);
  }

  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12468-L12560)
  ConstantId _ofEnvironment(DeclarationId id, Given given) {
    final owner = _types.interface(ClassId(_declarations.ownerOf(id).index));
    final name = program.names.text(_declarations.name(id));
    if (given.positional.isEmpty ||
        constants.kind(given.positional.first) != .text) {
      _declarations.fail(id, 'expected the name of the environment value');
    }
    final found = program.sources.environment(
      constants.textOf(given.positional.first),
    );
    if (name == 'hasEnvironment') return .ofBool(found != null);
    final other = given.named[program.names.add('defaultValue')];
    final value = switch (found) {
      null => null,
      _ when owner == _core('String') => constants.text(found),
      'true' when owner == _core('bool') => ConstantId.trueValue,
      'false' when owner == _core('bool') => ConstantId.falseValue,
      _ when owner == _core('int') => switch (int.tryParse(found)) {
        null => null,
        final number => constants.integer(number),
      },
      _ => null,
    };
    if (value != null) return value;
    if (other != null) return other;
    if (owner == _core('String')) return constants.text('');
    return owner == _core('bool') ? .falseValue : constants.integer(0);
  }
}
