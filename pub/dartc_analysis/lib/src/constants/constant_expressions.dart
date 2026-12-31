import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../failure.dart';
import '../ids.dart';
import '../libraries.dart';
import '../literals.dart';
import '../locals.dart';
import '../numbers.dart';
import '../program.dart';
import '../rewriting.dart';
import '../typed_body.dart';
import '../types.dart';
import 'constant_values.dart';
import 'constants.dart';

part 'constant_collections.dart';
part 'constant_names.dart';

/// Finds the values of the constant expressions in one body. A value that
/// depends on a parameter without a value is unknown, and so an expression is
/// also found not to be potentially constant.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L8627-L8962)
final class ConstantExpressions(
  final ConstantValues _values,
  final DeclarationId _owner,
  final TypedBody _body, {
  final SourceFile? _source,

  /// The type of the instance that the body belongs to.
  final TypeId _type = .none,

  /// The values of the parameters in the header of the class around.
  Map<Node, ConstantId> parameters = const {},

  /// Whether collections and instances are constants without a word.
  var bool _isContext = false,

  /// Whether the parameters have no values yet, as in a constructor that is not
  /// called.
  final bool _isOpen = false,
}) {
  this {
    for (final MapEntry(key: node, :value) in parameters.entries) {
      locals[_body.meaning(node).local] = value;
    }
  }

  /// The values of parameters, and of constants in the body.
  final locals = <LocalId, ConstantId>{};
  final constantLocals = <LocalId>{};

  Program get _program => _values.program;
  Declarations get _declarations => _program.declarations;
  Types get _types => _program.types;
  Constants get _constants => _values.constants;
  late final Library _library = _declarations.libraryOf(_owner);
  late final SourceFile _file = _source ?? _declarations.fileOf(_owner);
  late final Tree _tree = _file.tree;
  late final _numbers = NumberReader(_tree.source);

  /// Whether the value is not needed, so that it does not have to be there.
  bool _isPotential = false;

  Never _fail(Node node, String message) => _file.failAt(node, message);

  Never _failFor(Node node) => _fail(node, 'not a constant expression');

  /// What [value] is, which an operator made that has no answer for others.
  ConstantId _made(Node node, ConstantId value) {
    if (value != .none) return value;
    return _isPotential ? .unknown : _failFor(node);
  }

  /// The value of [node], where a constant has to be. If it [isMade], it is of
  /// a constructor that gives a constant also with `new`.
  ConstantId inContext(Node node, {bool isMade = false}) {
    final around = _isContext;
    _isContext = true;
    try {
      return isMade && _tree.kind(node) == .create
          ? create(node, Arguments(_tree.rightPlace(node)).values(_tree))
          : valueOf(node);
    } finally {
      _isContext = around;
    }
  }

  /// Looks at an expression whose value is not used, which has to be
  /// potentially constant.
  void _potentially(Node node) {
    final around = _isPotential;
    _isPotential = true;
    try {
      valueOf(node);
    } finally {
      _isPotential = around;
    }
  }

  ConstantId valueOf(Node node) {
    final value = _specialized(node, _valueOf(node));
    final wanted = _body.coerced(node);
    if (wanted == TypeId.none || value == .unknown) return value;
    return _cast(node, value, wanted);
  }

  /// Requires that [value] has the type [wanted].
  ConstantId _cast(Node node, ConstantId value, TypeId wanted) {
    final isInstance = _isInstance(value, wanted);
    if (isInstance == null) return .unknown;
    if (isInstance) return value;
    if (_isPotential) return .unknown;
    final text = _program.texts.of(_inside(wanted));
    _fail(node, 'constant is not of type $text');
  }

  /// Whether [value] has the [type], or null if that is not known.
  bool? _isInstance(ConstantId value, TypeId type) {
    final own = _program.members.erased(_inside(type));
    if (value == .unknown || _types.isOpen(own)) return null;
    return _program.algebra.subtypes.isSubtype(_values.typeOf(value), own);
  }

  /// The default [value] of the parameter above [parameter], which has it too if
  /// its own type admits that.
  /// [Super parameters](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.17/super-parameters/feature-specification.md#L85-L88)
  ConstantId inherited(Node parameter, ConstantId value) {
    final type = _body.type(parameter), subtypes = _program.algebra.subtypes;
    // A value of an extension type is the one that it stands for.
    final erased = _program.members.erased(type);
    if (subtypes.isSubtype(_values.typeOf(value), erased)) return value;
    if (!subtypes.isSubtype(.nullType, type)) {
      final text = _program.texts.of(type);
      _fail(parameter, 'type $text needs a default value');
    }
    return .nullValue;
  }

  /// A [type] in the body with the type arguments of the instance.
  TypeId _inside(TypeId type) => _type == .none
      ? type
      : _types.substitute(
          type,
          _program.headers.variablesOf(_types.classOf(_type)).$1,
          _types.arguments(_type),
        );

  ConstantId _valueOf(Node node) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    final kind = _tree.kind(node);
    switch (kind) {
      case .nullLiteral:
        return .nullValue;
      case .trueLiteral:
        return .trueValue;
      case .falseLiteral:
        return .falseValue;
      case .integer:
        return _integer(node);
      case .floating:
        return _constants.floating(_numbers.floating(_tree.start(node)));
      case .string:
        return _constants.text(stringOf(_tree, node)!);
      case .adjacentStrings:
        return _texts([
          for (var i = 0; i < _tree.count(_tree.leftPlace(node)); i++)
            valueOf(_tree.itemNode(_tree.leftPlace(node), i)),
        ]);
      case .interpolation:
        return _interpolation(node);
      case .symbol:
        final name = _tree.leftName(node);
        // Several names are that of a library, which is never private.
        final isPrivate =
            _program.names.isPrivate(name) &&
            !_program.names.text(name).contains('.');
        return _constants.symbol(name, isPrivate ? _library.index + 1 : 0);
      case .parenthesized:
        return valueOf(left);
      case .constant:
        return inContext(left);
      case .list || .setOrMap:
        return _collection(node);
      case .record:
        return _record(node);
      case .instantiate:
        return _instantiated(node, left);
      case .name || .namePattern || .shorthand || .constructorName:
        return _name(node);
      case .property || .nullProperty:
        return _property(node, left);
      case .call:
        return _call(node, left);
      case .create:
        // Not `const`, a class or `@`, but `new` is there.
        if (_tree.source[_tree.start(node)] == 0x6e) _failFor(node);
        return create(node, Arguments(_tree.rightPlace(node)).values(_tree));
      default:
        return _operator(node, kind, left, right);
    }
  }

  /// Whether an operator at [node] is one of an extension or an extension type.
  bool _isExtended(Node node) {
    final Meaning(:kind, :declaration) = _body.meaning(node);
    if (kind == .extension) return true;
    if (kind != .instance) return false;
    final owner = _declarations.ownerOf(declaration);
    return _declarations.kind(owner) == .extensionType;
  }

  /// Fails for code of the program that an operator or `length` at [node]
  /// [calls], unless the value of a parameter could have been here. It is
  /// potentially constant then, but no constant.
  bool _allows(Node node, {required bool calls}) {
    if (calls && !_isOpen && !_isPotential) _failFor(node);
    return calls;
  }

  ConstantId _operator(Node node, Kind kind, Node left, Node right) {
    final isExtended = _allows(node, calls: _isExtended(node));
    switch (kind) {
      case .negate when _tree.kind(left) == .integer:
        return _integer(left, isNegated: true);
      case .negate || .complement || .not:
        final value = valueOf(left);
        if (value == .unknown || isExtended) return .unknown;
        return _made(node, _values.operators.prefixed(kind, value));
      case .conditional:
        final first = _tree.nodeAt(_tree.rightPlace(node), 0);
        final second = _tree.nodeAt(_tree.rightPlace(node), 1);
        return _choice(node, valueOf(left), first, second);
      case .both:
        return _choice(
          node,
          valueOf(left),
          right,
          null,
          otherwise: .falseValue,
        );
      case .either:
        return _choice(node, valueOf(left), null, right, otherwise: .trueValue);
      case .ifNull:
        final value = valueOf(left);
        if (value == .nullValue) return valueOf(right);
        _potentially(right);
        return value;
      case .equal || .notEqual:
        final isEqual = _areEqual(node, valueOf(left), valueOf(right));
        if (isEqual == .unknown || kind == .equal) return isEqual;
        return .ofBool(isEqual == .falseValue);
      case .isType || .isNotType:
        final isInstance = _isInstance(valueOf(left), _body.type(right));
        return isInstance == null
            ? .unknown
            : .ofBool(isInstance == (kind == .isType));
      case .asType:
        return _cast(node, valueOf(left), _body.type(right));
      case _ when _program.operators.containsKey(kind):
        final a = valueOf(left), b = valueOf(right);
        if (a == .unknown || b == .unknown || isExtended) return .unknown;
        return _made(node, _values.operators.between(kind, a, b));
      default:
        _failFor(node);
    }
  }

  /// The value of [whenTrue] or that of [whenFalse], by the [condition]. One
  /// that is not there has the value [otherwise].
  ConstantId _choice(
    Node node,
    ConstantId condition,
    Node? whenTrue,
    Node? whenFalse, {
    ConstantId otherwise = .none,
  }) {
    final chosen = condition == .trueValue ? whenTrue : whenFalse;
    final other = condition == .trueValue ? whenFalse : whenTrue;
    if (condition != .trueValue && condition != .falseValue) {
      if (whenTrue != null) _potentially(whenTrue);
      if (whenFalse != null) _potentially(whenFalse);
      return condition == .unknown ? condition : _made(node, .none);
    }
    if (other != null) _potentially(other);
    return chosen == null ? otherwise : valueOf(chosen);
  }

  ConstantId _areEqual(Node node, ConstantId left, ConstantId right) {
    if (left == .unknown || right == .unknown) return .unknown;
    final canCompare =
        right == .nullValue ||
        _constants.kind(left) == .floating ||
        _values.hasPrimitiveEquality(left);
    if (!canCompare) {
      return _isPotential
          ? .unknown
          : _fail(node, "a constant cannot call an '==' of the program");
    }
    return .ofBool(_values.operators.areEqual(left, right));
  }

  // Literals.

  ConstantId _integer(Node node, {bool isNegated = false}) {
    final start = _tree.start(node);
    final number = _program.types.kind(_body.type(node)) == .interface
        ? _types.classOf(_body.type(node))
        : ClassId.none;
    if (number == _program.coreClass('double')) {
      final value = _numbers.whole(start);
      if (value == null) _fail(node, NumberReader.tooPrecise);
      return _constants.floating(isNegated ? -value : value);
    }
    final value = _numbers.integer(start, isNegated: isNegated);
    if (value == null) _fail(node, NumberReader.tooLarge);
    return _constants.integer(value);
  }

  ConstantId _interpolation(Node node) {
    final parts = _tree.leftPlace(node), texts = textsAround(_tree, node);
    final values = <ConstantId>[_constants.text(texts.first)];
    for (var i = 1; i < _tree.count(parts); i += 2) {
      final part = _tree.itemNode(parts, i), value = valueOf(part);
      if (value != .unknown && _values.operators.textOf(value) == null) {
        if (!_isPotential) _failFor(part);
        values.add(.unknown);
      } else {
        values.add(value);
      }
      values.add(_constants.text(texts[i ~/ 2 + 1]));
    }
    return _texts(values);
  }

  ConstantId _texts(List<ConstantId> values) {
    if (values.contains(ConstantId.unknown)) return .unknown;
    return _constants.text(
      [for (final value in values) _values.operators.textOf(value)!].join(),
    );
  }

  /// Requires that the condition of an `assert` in a constructor holds.
  void assertion(Node node) {
    final value = valueOf(_tree.leftNode(node)),
        message = _tree.rightNode(node);
    if (!message.isNone) _potentially(message);
    if (value == .trueValue || value == .unknown) return;
    _fail(node, 'assertion failed');
  }
}
