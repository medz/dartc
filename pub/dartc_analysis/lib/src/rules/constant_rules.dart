import 'package:dartc_syntax/dartc_syntax.dart';

import '../constants/constant_expressions.dart';
import '../constants/constructor_run.dart';
import '../declarations.dart';
import '../ids.dart';
import '../program.dart';
import '../typed_body.dart';
import 'constructor_source.dart';

/// Finds expressions that have to be constant and are not.
final class ConstantRules(final Program _program) {
  Declarations get _declarations => _program.declarations;

  /// Checks the declaration [id], whose code has the types in [body].
  void check(DeclarationId id, TypedBody body) {
    final tree = _declarations.fileOf(id).tree, kind = _declarations.kind(id);
    final modifiers = _declarations.modifiers(id);
    if (kind == .constant || kind == .variable && modifiers.has(.isConst)) {
      _program.constants.of(id);
      return;
    }
    // The constructor has the default value of a field in the header.
    if (kind == .variable &&
        tree.kind(_declarations.nodeOf(id)) == .parameter) {
      return;
    }
    _Finder(tree, body, _expressionsOf(id, body)).see(_declarations.nodeOf(id));
    if (kind == .constructor && !modifiers.has(.factory)) {
      final type = _program.headers.thisType(_declarations.ownerOf(id));
      ConstructorRun(_program.constants, type, id, const {}).checkDefaults();
    }
    if (kind == .constructor && _program.members.isConstant(id)) {
      _checkConstructor(id, body);
    } else if (kind == .variable &&
        _program.members.isField(id) &&
        !modifiers.has(.late) &&
        _makesConstants(_declarations.ownerOf(id))) {
      final value = tree.rightNode(_declarations.nodeOf(id));
      if (!value.isNone) {
        _expressionsOf(id, body, isOpen: true).valueOf(value);
      }
    }
  }

  ConstantExpressions _expressionsOf(
    DeclarationId id,
    TypedBody body, {
    bool isOpen = false,
  }) => ConstantExpressions(_program.constants, id, body, isOpen: isOpen);

  bool _makesConstants(DeclarationId type) => _declarations
      .inside(type)
      .any(
        (id) =>
            _declarations.kind(id) == .constructor &&
            !_declarations.modifiers(id).has(.factory) &&
            _program.members.isConstant(id),
      );

  /// Checks that what a constant constructor does before its body is
  /// potentially constant.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4793-L4882)
  void _checkConstructor(DeclarationId id, TypedBody body) {
    final own = ConstructorSource(_program, id), tree = own.tree;
    if (!own.isGenerative) return;
    final expressions = _expressionsOf(id, body, isOpen: true);
    for (final node in own.initializers) {
      switch (tree.kind(node)) {
        case .fieldInitializer:
          expressions.valueOf(tree.rightNode(node));
        case .superInitializer || .thisInitializer:
          expressions.given(Arguments(tree.rightPlace(node)).values(tree));
        case .asserting:
          expressions.assertion(node);
        default:
          break;
      }
    }
  }
}

/// Finds the places in a body where a constant has to be.
final class _Finder(
  final Tree _tree,
  final TypedBody _body,
  final ConstantExpressions _expressions,
) {
  /// Whether the names of a pattern are variables.
  bool _binds = false;

  void see(Node node) {
    final left = _tree.leftNode(node);
    _annotationsOf(node);
    switch (_tree.kind(node)) {
      case .constant:
        _expressions.inContext(left);
      case .forIn || .awaitForIn:
        _annotationsOf(_tree.nodeAt(_tree.leftPlace(node), 0));
        eachPart(_tree, node, see);
      case .variables
          when _tree.modifiersAt(_tree.leftPlace(node), 0).has(.isConst):
        _variables(_tree.rightPlace(node));
      case .parameter:
        final value = ParameterParts(_tree.rightPlace(node)).byDefault(_tree);
        if (!value.isNone) _expressions.inContext(value);
      case .constantPattern:
        _expressions.inContext(left);
      case .equalPattern ||
          .notEqualPattern ||
          .lessPattern ||
          .greaterPattern ||
          .lessEqualPattern ||
          .greaterEqualPattern:
        _expressions.valueOf(left);
      case .entryPattern:
        _expressions.inContext(left);
        see(_tree.rightNode(node));
      case .declareFinal || .declareVar || .assignPattern:
        final around = _binds;
        _binds = true;
        see(left);
        _binds = around;
        if (!_tree.rightNode(node).isNone) see(_tree.rightNode(node));
      case .namePattern when !_binds:
        if (_body.meaning(node) != Meaning.none) _expressions.inContext(node);
      default:
        eachPart(_tree, node, see);
    }
  }

  List<Node> _all(Place list) => [
    for (var i = 0; i < _tree.count(list); i++) _tree.itemNode(list, i),
  ];

  /// The annotations of the declaration itself are not in the body.
  void _annotationsOf(Node node) {
    for (final annotation in _all(_tree.annotations(node))) {
      final isInBody =
          _body.type(annotation) != TypeId.none ||
          _body.meaning(annotation) != Meaning.none;
      if (isInBody) _expressions.inContext(annotation);
    }
  }

  void _variables(Place list) {
    for (final node in _all(list)) {
      final value = _tree.rightNode(node);
      if (value.isNone) continue;
      final local = _body.meaning(node).local;
      _expressions.locals[local] = _expressions.inContext(value);
      _expressions.constantLocals.add(local);
    }
  }
}
