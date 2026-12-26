import 'kind.dart';
import 'tree.dart';

/// Calls [see] with each node that is directly in [node], in the order in which
/// a program runs them.
void eachPart(Tree tree, Node node, void Function(Node part) see) =>
    _Parts(tree, node, see).see();

/// Where the text of [node] starts, which can be before its token.
int startOf(Tree tree, Node node) {
  var start = tree.start(node);
  eachPart(tree, node, (part) {
    final other = startOf(tree, part);
    if (other < start) start = other;
  });
  return start;
}

final class _Parts(
  final Tree _tree,
  final Node _node,
  final void Function(Node part) _see,
) {
  late final Node _left = _tree.leftNode(_node);
  late final Node _right = _tree.rightNode(_node);
  late final Place _lefts = _tree.leftPlace(_node);
  late final Place _rights = _tree.rightPlace(_node);

  void _some(Node part) {
    if (!part.isNone) _see(part);
  }

  void _all(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      _see(_tree.itemNode(list, i));
    }
  }

  /// Those of the record behind the left or the right number of the node.
  void _at(Place record, int index) => _some(_tree.nodeAt(record, index));
  void _allAt(Place record, int index) => _all(_tree.placeAt(record, index));

  void see() {
    final kind = _tree.kind(_node);
    if (kind.index >= Kind.typeParameter.index &&
        kind.index <= Kind.unit.index) {
      return _seeDeclaration(kind);
    }
    if (kind.index >= Kind.noBody.index && kind.index < Kind.orPattern.index) {
      return _seeStatement(kind);
    }
    switch (kind) {
      case .none ||
          .name ||
          .integer ||
          .floating ||
          .string ||
          .symbol ||
          .shorthand ||
          .namePattern:
        break;
      case .interpolation:
        for (var i = 1; i < _tree.count(_lefts); i += 2) {
          _see(_tree.itemNode(_lefts, i));
        }
      case .adjacentStrings || .record || .recordType || .recordPattern:
        _all(_lefts);
      case .list || .setOrMap || .listPattern || .mapPattern:
        _all(_lefts);
        _all(_rights);
      case .cascade ||
          .nullCascade ||
          .switchExpression ||
          .instantiate ||
          .objectPattern:
        _see(_left);
        _all(_rights);
      case .create || .call:
        _see(_left);
        _seeArguments(_rights);
      case .conditional:
        _see(_left);
        _at(_rights, 0);
        _at(_rights, 1);
      case .named || .fieldPattern:
        _see(_right);
      case .property || .nullProperty || .constructorName:
        _see(_left);
      case .namedType || .prefixedType:
        _all(_rights);
      case .functionType:
        _some(_left);
        _allAt(_rights, 0);
        _allAt(_rights, 1);
      case .variablePattern:
        _at(_rights, 1);
      default:
        _some(_left);
        _some(_right);
    }
  }

  void _seeArguments(Place arguments) {
    _allAt(arguments, 0);
    _allAt(arguments, 1);
  }

  void _seeDeclaration(Kind kind) {
    switch (kind) {
      case .typeParameter || .variable:
        _some(_right);
      case .parameter:
        _at(_rights, 1);
        _at(_rights, 2);
      case .variables:
        _at(_lefts, 1);
        _all(_rights);
      case .function:
        final parts = FunctionParts(_rights);
        _some(parts.result(_tree));
        _all(parts.typeParameters(_tree));
        _all(parts.parameters(_tree));
        _some(parts.body(_tree));
      case .constructor:
        final parts = ConstructorParts(_rights);
        _all(parts.parameters(_tree));
        _all(parts.initializers(_tree));
        _some(parts.target(_tree));
        _some(parts.body(_tree));
      case .primaryBody:
        _all(_lefts);
        _see(_right);
      case .classLike || .mixin || .extension || .extensionType || .enumeration:
        final parts = ClassParts(_rights);
        _all(parts.typeParameters(_tree));
        _some(parts.superclass(_tree));
        _all(parts.mixins(_tree));
        _all(parts.on(_tree));
        _all(parts.interfaces(_tree));
        _some(parts.primary(_tree));
        _all(parts.constants(_tree));
        _all(parts.members(_tree));
      case .enumConstant:
        _seeArguments(_tree.placeAt(_rights, 1));
      case .alias:
        _allAt(_rights, 0);
        _at(_rights, 1);
      case .import || .export:
        _see(_left);
        _all(ImportParts(_rights).configurations(_tree));
        _all(ImportParts(_rights).combinators(_tree));
      case .packagePath:
        break;
      case .configuration:
        _at(_rights, 0);
        _at(_rights, 1);
      case .part || .partOf:
        _some(_left);
      case .unit:
        _all(_lefts);
        _all(_rights);
      default:
        break;
    }
  }

  void _seeStatement(Kind kind) {
    switch (kind) {
      case .noBody ||
          .skippedBody ||
          .empty ||
          .defaultHead ||
          .label ||
          .breaking ||
          .continuing ||
          .rethrowing:
        break;
      case .superInitializer || .thisInitializer:
        _seeArguments(_rights);
      case .fieldInitializer || .labeled:
        _see(_right);
      case .block:
        _all(_lefts);
      case .branch:
        _see(_left);
        _at(_rights, 0);
        _at(_rights, 1);
      case .forLoop:
        _at(_lefts, 0);
        _at(_lefts, 1);
        _see(_right);
        _allAt(_lefts, 2);
      case .forIn || .awaitForIn:
        _at(_lefts, 1);
        _at(_lefts, 0);
        _see(_right);
      case .loopVariable:
        _at(_lefts, 1);
      case .switchStatement:
        _see(_left);
        _all(_rights);
      case .switchMember:
        _all(_lefts);
        _all(_rights);
      case .tryStatement:
        _see(_left);
        _allAt(_rights, 1);
        _at(_rights, 0);
      case .catchClause:
        _at(_lefts, 0);
        _at(_lefts, 1);
        _at(_lefts, 2);
        _see(_right);
      default:
        _some(_left);
        _some(_right);
    }
  }
}
