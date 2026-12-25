import 'package:dartc_syntax/dartc_syntax.dart';

import 'failure.dart';
import 'tables.dart';

/// The number of a variable or a function inside of a body.
extension type const LocalId(int index) {
  static const none = LocalId(-1);
}

enum LocalKind() {
  variable,
  parameter,
  function,
  pattern,
}

/// Which part of a list belongs to a node.
typedef _Range = ({int start, int end});

/// What is in a loop, a closure, a `switch` or a `try` block.
final class Region._(
  /// The first variable that is declared in it.
  final LocalId first,
  final _Range _written,
  final _Range _captured,
  final _Range _read,
);

/// The variables and functions inside of one member, and what each name means
/// that is one of them.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L988-L1200)
final class Locals() {
  final _declared = <({NameId name, Node node, LocalKind kind})>[];

  /// The local that each node means or declares, with 1 added.
  final _meanings = NodeColumn();
  final _regions = <int, Region>{};

  /// The locals that are assigned to, that closures assign to around them, and
  /// that are read, in the order of the source.
  final _writes = <LocalId>[];
  final _captures = <LocalId>[];
  final _reads = <LocalId>[];

  int get length => _declared.length;

  NameId name(LocalId local) => _declared[local.index].name;
  Node nodeOf(LocalId local) => _declared[local.index].node;
  LocalKind kind(LocalId local) => _declared[local.index].kind;

  LocalId meaning(Node node) => LocalId(_meanings[node] - 1);

  /// The nodes of all locals, by their numbers.
  List<Node> get nodes => [for (final local in _declared) local.node];

  /// Calls [see] with each node that means or declares a local.
  void each(void Function(Node node, LocalId local) see) =>
      _meanings.each((node, value) => see(node, LocalId(value - 1)));

  Region region(Node node) => _regions[node.index]!;

  Set<LocalId> writtenIn(Region region) => _in(_writes, region._written);
  Set<LocalId> capturedIn(Region region) => _in(_captures, region._captured);

  /// The variables from around a closure that it assigns to.
  Set<LocalId> writtenAround(Region closure) =>
      _before(closure.first, writtenIn(closure));

  /// The variables from around a closure that it reads.
  Set<LocalId> readAround(Region closure) =>
      _before(closure.first, _in(_reads, closure._read));

  late final Set<LocalId> written = {..._writes};
  late final Set<LocalId> captured = {..._captures};

  static Set<LocalId> _in(List<LocalId> list, _Range range) => {
    for (var i = range.start; i < range.end; i++) list[i],
  };

  static Set<LocalId> _before(LocalId first, Set<LocalId> locals) => {
    for (final local in locals)
      if (local.index < first.index) local,
  };

  LocalId _declare(NameId name, Node node, LocalKind kind) {
    final local = LocalId(_declared.length);
    _declared.add((name: name, node: node, kind: kind));
    _mean(node, local);
    return local;
  }

  void _mean(Node node, LocalId local) => _meanings[node] = local.index + 1;
}

/// Finds the locals in parts of one member.
final class LocalBinder(
  final Tree _tree,
  final Locals _locals, {
  required final Uri source,
}) {
  /// The names that are in scope, the innermost at the end.
  final _scope = <_Declared>[];

  /// Where the scope begins that is being filled.
  int _start = 0;

  T within<T>(T Function() bind) {
    final start = _start, length = _scope.length;
    _start = length;
    final result = bind();
    _scope.length = length;
    _start = start;
    return result;
  }

  LocalId declare(NameId name, Node node, LocalKind kind) {
    final local = _locals._declare(name, node, kind);
    if (name == .wildcard || name == .none) return local;
    for (var i = _start; i < _scope.length; i++) {
      if (_scope[i].name == name) {
        throw ProgramFailure(
          source,
          _tree.start(node),
          'This name is already declared here.',
        );
      }
    }
    _scope.add(_Declared(name, local));
    return local;
  }

  LocalId find(NameId name) {
    for (var i = _scope.length - 1; i >= 0; i--) {
      if (_scope[i].name == name) return _scope[i].local;
    }
    return .none;
  }

  void _region(Node node, void Function() bind) {
    final Locals(:_writes, :_captures, :_reads, :length) = _locals;
    final written = _writes.length, captured = _captures.length;
    final read = _reads.length;
    bind();
    _locals._regions[node.index] = Region._(
      LocalId(length),
      (start: written, end: _writes.length),
      (start: captured, end: _captures.length),
      (start: read, end: _reads.length),
    );
  }

  /// Binds what runs later than the code around, at the [node].
  void _closure(Node node, void Function() bind) {
    _region(node, bind);
    _locals._captures.addAll(_locals.writtenAround(_locals.region(node)));
  }

  void bindAll(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      bind(_tree.itemNode(list, i));
    }
  }

  void _maybe(Node node) {
    if (!node.isNone) bind(node);
  }

  void _write(Node target) {
    final local = find(_tree.leftName(target));
    if (local == .none) return;
    _locals._mean(target, local);
    _locals._writes.add(local);
  }

  void bind(Node node) {
    final kind = _tree.kind(node);
    switch (kind) {
      case .name:
        final local = find(_tree.leftName(node));
        if (local != .none) {
          _locals._mean(node, local);
          _locals._reads.add(local);
        }
      case .function:
        // One with a name is declared by the block around.
        _annotationsOf(node);
        _closure(node, () => _function(FunctionParts(_tree.rightPlace(node))));
      case .create:
        _className(_tree.leftNode(node));
        _arguments(node);
      case .named:
        bind(_tree.rightNode(node));
      case .switchExpression:
        bind(_tree.leftNode(node));
        _switchCases(_tree.rightPlace(node));
      case .branch || .conditional:
        _branch(node);
      case .assignPattern:
        _pattern(_tree.leftNode(node), .assigns);
        bind(_tree.rightNode(node));
      case .list || .setOrMap:
        bindAll(_tree.rightPlace(node));
      case _ when kind.isAssignment || kind.isIncrement:
        _assignment(node, kind);
      case _ when kind.isAnnotation:
        break;
      case _ when kind.index >= Kind.noBody.index || kind == .variables:
        _bindStatement(node, kind);
      default:
        eachPart(_tree, node, bind);
    }
  }

  /// Binds the names in the annotations of a declaration in a body.
  void _annotationsOf(Node node) {
    final list = _tree.annotations(node);
    for (var i = 0; i < _tree.count(list); i++) {
      final annotation = _tree.itemNode(list, i);
      final isCalled = _tree.kind(annotation) == .create;
      _className(isCalled ? _tree.leftNode(annotation) : annotation);
      if (isCalled) _arguments(annotation);
    }
  }

  void _arguments(Node call) =>
      bindAll(Arguments(_tree.rightPlace(call)).values(_tree));

  /// Binds what is in front of the name of a constructor.
  void _className(Node constructor) {
    if (_tree.kind(constructor) != .constructorName) return;
    final type = _tree.leftNode(constructor);
    final local = find(
      _tree.kind(type) == .prefixedType
          ? NameId(_tree.field(_tree.leftPlace(type), 0))
          : _tree.leftName(type),
    );
    if (local != .none) _locals._mean(type, local);
  }

  void _assignment(Node node, Kind kind) {
    final target = _tree.leftNode(node);
    // Those that do not only set the variable read it before.
    if (kind != .assign || _tree.kind(target) != .name) bind(target);
    if (!kind.isIncrement) bind(_tree.rightNode(node));
    if (_tree.kind(target) == .name) _write(target);
  }

  void bindParameters(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      final node = _tree.itemNode(list, i);
      declare(_tree.leftName(node), node, .parameter);
    }
  }

  /// Declares those parameters in [list] that the body of a constructor knows,
  /// again. The others stand for fields there.
  void bindOwnParameters(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      final node = _tree.itemNode(list, i);
      final parts = ParameterParts(_tree.rightPlace(node));
      final name = _tree.leftName(node);
      if (parts.modifiers(_tree).has(_ofFields) || name == .wildcard) continue;
      _scope.add(_Declared(name, _locals.meaning(node)));
    }
  }

  static final _ofFields = Modifiers.isThis | .isSuper | .isFinal | .isVar;

  void bindDefaults(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      final parts = ParameterParts(_tree.rightPlace(_tree.itemNode(list, i)));
      _maybe(parts.byDefault(_tree));
    }
  }

  void _function(FunctionParts parts) {
    final parameters = parts.parameters(_tree);
    for (var i = 0; i < _tree.count(parameters); i++) {
      _annotationsOf(_tree.itemNode(parameters, i));
    }
    bindDefaults(parameters);
    within(() {
      bindParameters(parameters);
      bind(parts.body(_tree));
    });
  }

  // Statements.

  void _bindStatement(Node node, Kind kind) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    final leftParts = _tree.leftPlace(node), rights = _tree.rightPlace(node);
    switch (kind) {
      case .block:
        within(() => _statements(leftParts));
      case .variables:
        _annotationsOf(node);
        _variables(node);
      case .declareFinal || .declareVar:
        _annotationsOf(node);
        _maybe(right);
        _pattern(left, .isDeclared);
      case .labeled:
        bind(right);
      case .whileLoop:
        _region(node, () {
          bind(left);
          _alone(right);
        });
      case .doLoop:
        _region(node, () {
          _alone(left);
          bind(right);
        });
      case .forLoop:
        within(() => _forLoop(node, leftParts, right));
      case .forIn || .awaitForIn:
        _forIn(node, leftParts, right);
      case .switchStatement:
        bind(left);
        _region(node, () => _switchMembers(rights));
      case .tryStatement:
        _region(left, () => bind(left));
        final last = _tree.nodeAt(rights, 0);
        final clauses = _tree.placeAt(rights, 1);
        // What is written in the clauses counts for the last block, too.
        _region(node, () {
          bind(left);
          bindAll(clauses);
        });
        if (!last.isNone) _region(last, () => bind(last));
      case .catchClause:
        within(() {
          for (final name in [
            _tree.nodeAt(leftParts, 1),
            _tree.nodeAt(leftParts, 2),
          ]) {
            if (!name.isNone) declare(_tree.leftName(name), name, .variable);
          }
          bind(right);
        });
      default:
        eachPart(_tree, node, bind);
    }
  }

  /// Statements that are in one scope. What they declare is known in all of
  /// them, though not to be used before.
  void _statements(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      _declareIn(_tree.itemNode(list, i));
    }
    bindAll(list);
  }

  void _declareIn(Node statement) {
    switch (_tree.kind(statement)) {
      case .function:
        declare(_tree.leftName(statement), statement, .function);
      case .variables:
        final list = _tree.rightPlace(statement);
        for (var i = 0; i < _tree.count(list); i++) {
          final variable = _tree.itemNode(list, i);
          declare(_tree.leftName(variable), variable, .variable);
        }
      case .declareFinal || .declareVar:
        _pattern(_tree.leftNode(statement), .declares);
      case .labeled:
        _declareIn(_tree.rightNode(statement));
      default:
        break;
    }
  }

  /// The body of a loop or a branch, which has its own scope also if it is no
  /// block.
  void _alone(Node statement) => within(() {
    _declareIn(statement);
    bind(statement);
  });

  void _variables(Node node) {
    final isLate = _tree.modifiersAt(_tree.leftPlace(node), 0).has(.late);
    final list = _tree.rightPlace(node);
    for (var i = 0; i < _tree.count(list); i++) {
      final variable = _tree.itemNode(list, i);
      final value = _tree.rightNode(variable);
      if (value.isNone) continue;
      isLate ? _closure(variable, () => bind(value)) : bind(value);
    }
  }

  void _branch(Node node) {
    final condition = _tree.leftNode(node), parts = _tree.rightPlace(node);
    final then = _tree.nodeAt(parts, 0), otherwise = _tree.nodeAt(parts, 1);
    if (_tree.kind(condition) == .caseCondition) {
      bind(_tree.leftNode(condition));
      within(() {
        _guarded(_tree.rightNode(condition));
        _alone(then);
      });
    } else {
      bind(condition);
      _alone(then);
    }
    if (!otherwise.isNone) _alone(otherwise);
  }

  void _forLoop(Node node, Place parts, Node body) {
    final first = _tree.nodeAt(parts, 0), condition = _tree.nodeAt(parts, 1);
    if (!first.isNone) {
      _declareIn(first);
      bind(first);
    }
    _region(node, () {
      _maybe(condition);
      _alone(body);
      bindAll(_tree.placeAt(parts, 2));
    });
  }

  void _forIn(Node node, Place parts, Node body) {
    final first = _tree.nodeAt(parts, 0);
    _annotationsOf(first);
    bind(_tree.nodeAt(parts, 1));
    within(() {
      switch (_tree.kind(first)) {
        case .loopVariable:
          declare(_tree.rightName(first), first, .variable);
        case .declareFinal || .declareVar:
          _pattern(_tree.leftNode(first), .declares);
          _pattern(_tree.leftNode(first), .isDeclared);
        case .name:
          _write(first);
        default:
          bind(first);
      }
      _region(node, () => _alone(body));
    });
  }

  // Patterns.

  void _guarded(Node node) {
    final isGuarded = _tree.kind(node) == .guarded;
    final pattern = isGuarded ? _tree.leftNode(node) : node;
    _pattern(pattern, .matches);
    if (isGuarded) bind(_tree.rightNode(node));
  }

  void _switchCases(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      final node = _tree.itemNode(list, i);
      within(() {
        _guarded(_tree.leftNode(node));
        bind(_tree.rightNode(node));
      });
    }
  }

  void _switchMembers(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      final member = _tree.itemNode(list, i);
      final heads = _tree.leftPlace(member);
      within(() {
        for (var j = 0; j < _tree.count(heads); j++) {
          final head = _tree.itemNode(heads, j);
          // The variables of the same name in all heads are one to the
          // statements.
          if (_tree.kind(head) != .caseHead) continue;
          _repeats = _scope.length > _start;
          _guarded(_tree.leftNode(head));
          _repeats = false;
        }
        within(() => _statements(_tree.rightPlace(member)));
      });
    }
  }

  /// Whether the variables of a pattern can be there already, because it is one
  /// of some that a value can match.
  bool _repeats = false;

  void _pattern(Node node, _PatternUse use) {
    void each(Place list) {
      for (var i = 0; i < _tree.count(list); i++) {
        _pattern(_tree.itemNode(list, i), use);
      }
    }

    switch (_tree.kind(node)) {
      case .namePattern when use == .matches:
        final local = find(_tree.leftName(node));
        if (local != .none) _locals._mean(node, local);
      case .namePattern when use == .assigns:
        _write(node);
      case .variablePattern || .namePattern:
        if (use != .isDeclared) _declareInPattern(node);
      case .orPattern:
        _pattern(_tree.leftNode(node), use);
        final repeats = _repeats;
        _repeats = true;
        _pattern(_tree.rightNode(node), use);
        _repeats = repeats;
      case .andPattern:
        _pattern(_tree.leftNode(node), use);
        _pattern(_tree.rightNode(node), use);
      case .castPattern || .nullCheckPattern || .nullAssertPattern:
        _pattern(_tree.leftNode(node), use);
      case .restPattern:
        final rest = _tree.leftNode(node);
        if (!rest.isNone) _pattern(rest, use);
      case .fieldPattern:
        _pattern(_tree.rightNode(node), use);
      case .entryPattern:
        if (use != .declares) bind(_tree.leftNode(node));
        _pattern(_tree.rightNode(node), use);
      case .recordPattern:
        each(_tree.leftPlace(node));
      case .listPattern || .mapPattern || .objectPattern:
        each(_tree.rightPlace(node));
      default:
        // Constants.
        if (use != .declares) bind(_tree.leftNode(node));
    }
  }

  void _declareInPattern(Node node) {
    final name = _tree.leftName(node);
    if (_repeats && name != .wildcard) {
      for (var i = _start; i < _scope.length; i++) {
        if (_scope[i].name == name) {
          return _locals._mean(node, _scope[i].local);
        }
      }
    }
    declare(name, node, .pattern);
  }
}

/// What a name in a pattern stands for.
enum _PatternUse() {
  /// A new variable.
  declares,

  /// One that the block around has declared.
  isDeclared,

  /// A variable to be set.
  assigns,

  /// A constant.
  matches,
}

/// A name in a scope, and what it means there.
final class const _Declared(final NameId name, final LocalId local);
