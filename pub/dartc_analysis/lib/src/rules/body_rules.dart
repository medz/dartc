import 'package:dartc_syntax/dartc_syntax.dart';

import '../libraries.dart';

/// What a statement can jump to: a loop, a switch or what has a label.
final class _Target(
  final _Target? around, {
  final bool isLoop = false,
  final bool isSwitch = false,
  final Set<NameId> labels = const {},

  /// The labels of the cases of a switch, which `continue` can name.
  final Set<NameId> cases = const {},
});

/// What a function allows inside of it.
final class const Around({
  /// How the function runs.
  final Modifiers modifiers = .none,
  final bool hasThis = false,
  final bool hasSuper = false,

  /// Whether the parameters can set fields.
  final bool setsFields = false,

  /// Whether the parameters can declare fields.
  final bool declaresFields = false,

  /// Whether a parameter can be covariant.
  final bool isInstance = false,
  final bool isConstructor = false,
}) {
  Around withoutThis() => Around(modifiers: modifiers);
}

/// Finds what the source of a body or a header alone shows to be wrong.
final class BodyRules(final Names _names, final SourceFile _file) {
  Tree get _tree => _file.tree;

  late Around _around;
  _Target? _targets;
  var _isInCatch = false;

  /// Whether the first value of a late variable is around.
  var _isLate = false;

  void check(Node node, Around around) {
    if (node.isNone) return;
    _enter(around);
    _see(node);
  }

  /// Checks what is directly in [node].
  void checkParts(Node node, Around around) {
    _enter(around);
    _parts(node);
  }

  /// What was looked at before may have failed in the middle.
  void _enter(Around around) {
    _around = around;
    _targets = null;
    _isInCatch = _isLate = false;
  }

  List<Node> _all(Place list) => [
    for (var i = 0; i < _tree.count(list); i++) _tree.itemNode(list, i),
  ];

  void _see(Node node) {
    final kind = _tree.kind(node);
    switch (kind) {
      case .thisExpression when !_around.hasThis:
        _file.failAt(node, "no 'this' here");
      case .superExpression when !_around.hasSuper:
        _file.failAt(node, "no 'super' here");
      case .function:
        return _seeFunction(node);
      case .functionType:
        final parts = _tree.rightPlace(node);
        checkTypeParameters(_tree.placeAt(parts, 0));
        _checkTypes(_tree.placeAt(parts, 1));
      case .forLoop || .forIn || .awaitForIn || .whileLoop || .doLoop:
        if (kind != .whileLoop && kind != .doLoop) {
          _checkLoop(_tree.nodeAt(_tree.leftPlace(node), 0));
        }
        if (kind == .awaitForIn && !_around.modifiers.has(.isAsync)) {
          _file.failAt(node, "'await' needs an async function");
        }
        return _within(_Target(_targets, isLoop: true), node);
      case .labeled:
        return _seeLabeled(node);
      case .variables
          when _tree.modifiersAt(_tree.leftPlace(node), 0).has(.late):
        final isLate = _isLate;
        _isLate = true;
        _parts(node);
        _isLate = isLate;
        return;
      case .awaiting when _isLate:
        _file.failAt(
          node,
          "'await' is not allowed in the initializer of a late variable",
        );
      case .switchStatement:
        final cases = <NameId>{};
        for (final member in _all(_tree.rightPlace(node))) {
          for (final head in _all(_tree.leftPlace(member))) {
            if (_tree.kind(head) == .label &&
                !cases.add(_tree.leftName(head))) {
              _file.failAt(head, 'duplicate label');
            }
          }
        }
        return _within(_Target(_targets, isSwitch: true, cases: cases), node);
      case .breaking || .continuing:
        _checkJump(node, isBreak: kind == .breaking);
      case .rethrowing when !_isInCatch:
        _file.failAt(node, "'rethrow' is only allowed in a catch clause");
      case .catchClause:
        final isInCatch = _isInCatch;
        _isInCatch = true;
        _parts(node);
        _isInCatch = isInCatch;
        return;
      case .returning when !_tree.leftNode(node).isNone:
        if (_around.modifiers.has(.generator) || _around.isConstructor) {
          _file.failAt(node, 'cannot return a value here');
        }
      case .yielding || .yieldingAll when !_around.modifiers.has(.generator):
        _file.failAt(node, "'yield' needs a generator function");
      default:
    }
    _parts(node);
  }

  void _parts(Node node) => eachPart(_tree, node, _see);

  void _checkLoop(Node first) {
    final isVariable = switch (_tree.kind(first)) {
      .variables || .loopVariable => true,
      _ => false,
    };
    if (isVariable && _tree.modifiersAt(_tree.leftPlace(first), 0).has(.late)) {
      _file.failAt(first, 'a loop variable cannot be late');
    }
  }

  void _within(_Target target, Node node) {
    _targets = target;
    _parts(node);
    _targets = target.around;
  }

  void _seeLabeled(Node node) {
    final labels = <NameId>{};
    var statement = node;
    while (_tree.kind(statement) == .labeled) {
      labels.add(_tree.leftName(statement));
      statement = _tree.rightNode(statement);
    }
    final isLoop = switch (_tree.kind(statement)) {
      .forLoop || .forIn || .awaitForIn || .whileLoop || .doLoop => true,
      _ => false,
    };
    final around = _targets;
    _targets = _Target(
      around,
      labels: labels,
      cases: isLoop ? labels : const {},
    );
    _see(statement);
    _targets = around;
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19555-L19609)
  void _checkJump(Node node, {required bool isBreak}) {
    final label = _tree.leftName(node);
    for (var target = _targets; target != null; target = target.around) {
      final isMeant = label == .none
          ? target.isLoop || isBreak && target.isSwitch
          : (isBreak ? target.labels : target.cases).contains(label);
      if (isMeant) return;
      // The label of a case hides those from around the switch.
      if (isBreak && target.isSwitch && target.cases.contains(label)) break;
    }
    _file.failAt(
      node,
      label == .none
          ? 'no loop or label to jump to'
          : "no label '${_names.text(label)}' around this",
    );
  }

  /// A function in a body.
  void _seeFunction(Node node) {
    final parts = FunctionParts(_tree.rightPlace(node));
    final around = _around, targets = _targets, isInCatch = _isInCatch;
    final isLate = _isLate;
    _around = Around(
      modifiers: parts.modifiers(_tree),
      hasThis: around.hasThis,
      hasSuper: around.hasSuper,
    );
    _targets = null;
    _isInCatch = false;
    _isLate = false;
    final body = parts.body(_tree);
    if (body.isNone || _tree.kind(body) == .noBody) {
      _file.failAt(node, 'missing function body');
    }
    checkTypeParameters(parts.typeParameters(_tree));
    checkParameters(parts.parameters(_tree), _around);
    _parts(node);
    _around = around;
    _targets = targets;
    _isInCatch = isInCatch;
    _isLate = isLate;
  }

  // Headers.

  void checkTypeParameters(Place list) {
    final names = <NameId>{};
    for (final node in _all(list)) {
      final name = _tree.leftName(node);
      if (name != .wildcard && !names.add(name)) {
        _file.failAt(node, 'name is already declared');
      }
    }
  }

  /// Checks the parameters in [list] of a function that is [around] them.
  void checkParameters(Place list, Around around) {
    final names = <NameId>{};
    for (final node in _all(list)) {
      final parts = ParameterParts(_tree.rightPlace(node));
      final modifiers = parts.modifiers(_tree), name = _tree.leftName(node);
      if (modifiers.has(Modifiers.isFinal | .isVar) && !around.declaresFields) {
        _file.failAt(node, 'only a primary constructor can declare fields');
      }
      if (modifiers.has(Modifiers.isThis | .isSuper) && !around.setsFields) {
        _file.failAt(node, "only a constructor can have 'this' parameters");
      }
      final isCovariant =
          around.isInstance || around.declaresFields && modifiers.has(.isVar);
      if (modifiers.has(.covariant) && !isCovariant) {
        _file.failAt(node, "'covariant' is only allowed on instance members");
      }
      if (modifiers.has(.isRequired) && !parts.byDefault(_tree).isNone) {
        _file.failAt(node, 'a required parameter cannot have a default value');
      }
      _checkName(node, name, modifiers);
      if (name == .wildcard) continue;
      final isKnown = !names.add(name);
      // The name that callers use has to be free, too.
      final isPrivate = modifiers.has(.named) && _names.isPrivate(name);
      if (isKnown ||
          isPrivate && !names.add(_names.add(_names.text(name).substring(1)))) {
        _file.failAt(node, 'name is already declared');
      }
    }
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.12/private-named-parameters/feature-specification.md#L395-L461)
  void _checkName(Node node, NameId name, Modifiers modifiers) {
    if (!modifiers.has(.named) || !_names.isPrivate(name)) return;
    final text = _names.text(name);
    final isPublic = text.length > 1 && RegExp(r'^_[A-Za-z$]').hasMatch(text);
    if (!modifiers.has(Modifiers.isThis | .isFinal | .isVar) || !isPublic) {
      _file.failAt(node, 'a named parameter cannot be private');
    }
  }

  /// Checks the parameters of the type of a function.
  void _checkTypes(Place list) {
    final names = <NameId>{};
    for (final node in _all(list)) {
      final parts = ParameterParts(_tree.rightPlace(node));
      final modifiers = parts.modifiers(_tree), name = _tree.leftName(node);
      if (!parts.byDefault(_tree).isNone) {
        _file.failAt(node, 'a function type cannot have default values');
      }
      final isNamed = modifiers.has(.named);
      if (isNamed && _names.isPrivate(name)) {
        _file.failAt(node, 'a named parameter cannot be private');
      }
      if (name != .none && name != .wildcard && !names.add(name)) {
        _file.failAt(node, 'name is already declared');
      }
    }
  }
}
