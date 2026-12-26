part of '../inference.dart';

/// Where `break` and `continue` go to.
final class _Jumps(
  final _Jumps? around, {

  /// Whether this is a loop, which `continue` can mean.
  final bool isLoop = false,

  /// Whether `break` without a label means this.
  final bool isPlain = true,
  final Set<NameId> labels = const {},
}) {
  final breaks = <FlowState>[];
  final continues = <FlowState>[];
}

extension on Inference {
  void _statements(Place list) {
    for (var i = 0; i < _tree.count(list); i++) {
      _statement(_tree.itemNode(list, i));
    }
  }

  void _inferUnused(Node node) {
    _unused = node;
    _infer(node, TypeId.unknown);
  }

  void _statement(Node node) {
    if (_skipped.isNotEmpty && _skipped.contains(node)) return _skip(node);
    try {
      _inferStatement(node);
    } on ProgramFailure {
      if (failed.isNone) failed = node;
      rethrow;
    }
  }

  /// Goes on behind [node], of which only is known what it declares. Nothing
  /// that is wrong because of that is to be found: its variables can be all.
  void _skip(Node node) {
    _function.isPartial = true;
    final start = _tree.start(node);
    _locals.each((part, local) {
      if (part.index > node.index || _tree.start(part) < start) return;
      if (_locals.nodeOf(local) == part) {
        body.setType(part, TypeId.dynamicType);
        _flow.declare(local, TypeId.dynamicType, isInitialized: true);
      } else if (!_flow.isAssigned(local)) {
        // It can be read from here on, and given its first value as well.
        _flow.assign(local, TypeId.dynamicType, isUnassigned: true);
      }
    });
    final leaves = switch (_tree.kind(node)) {
      .returning || .breaking || .continuing || .rethrowing => true,
      .expressionStatement => _tree.kind(_tree.leftNode(node)) == .throwing,
      _ => false,
    };
    if (leaves) _flow.now = _flow.now.unreachable;
  }

  void _inferStatement(Node node) {
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    _annotationsOf(node);
    switch (_tree.kind(node)) {
      case .block:
        _statements(_tree.leftPlace(node));
      case .expressionStatement:
        _inferUnused(left);
      case .empty || .noBody:
        break;
      case .variables:
        _variables(node);
      case .declareFinal || .declareVar:
        _declarePattern(
          left,
          right,
          isFinal: _tree.kind(node) == .declareFinal,
        );
      case .function:
        body.setType(node, _functionAt(node, TypeId.unknown));
      case .branch:
        _branch(node, _statement);
      case .whileLoop || .doLoop || .forLoop || .forIn || .awaitForIn:
        _loop(node, _statement);
      case .switchStatement:
        _switchStatement(node, const {});
      case .labeled:
        _labeled(node, {});
      case .returning:
        _return(node);
      case .breaking:
        _jump(node, isBreak: true);
      case .continuing:
        _jump(node, isBreak: false);
      case .rethrowing:
        _flow.now = _flow.now.unreachable;
      case .yielding || .yieldingAll:
        _yield(left, isAll: _tree.kind(node) == .yieldingAll);
      case .asserting:
        _assert(left, right);
      case .tryStatement:
        _try(node);
      default:
        _fail(node, 'expected a statement');
    }
    _flow.forgetCondition();
  }

  /// Not all programs look at the [condition], so what is known afterwards holds
  /// with and without that.
  void _assert(Node condition, Node message) {
    final before = _flow.now;
    _flow.now = before.split;
    _inferAs(condition, _bool);
    final passed = _flow.ifTrue;
    if (!message.isNone) {
      _flow.now = _flow.ifFalse;
      _flow.forgetCondition();
      _use(message, TypeId.unknown);
    }
    _flow.now = _flow.join(before, passed.unsplit);
  }

  void _labeled(Node node, Set<NameId> labels) {
    final own = {...labels, _tree.leftName(node)};
    final statement = _tree.rightNode(node);
    switch (_tree.kind(statement)) {
      case .labeled:
        _labeled(statement, own);
      case .whileLoop || .doLoop || .forLoop || .forIn || .awaitForIn:
        _loop(statement, _statement, own);
      case .switchStatement:
        _switchStatement(statement, own);
      default:
        final jumps = _Jumps(_jumps, isPlain: false, labels: own);
        _jumps = jumps;
        _flow.now = _flow.now.split;
        _statement(statement);
        _flow.now = _joined(jumps.breaks, _flow.now).unsplit;
        _jumps = jumps.around;
    }
  }

  /// What is known behind [now] or one of the jumps from [states].
  FlowState _joined(List<FlowState> states, FlowState now) => [
    now,
    for (final state in states) state.unsplitTo(now),
  ].reduce(_flow.join);

  void _jump(Node node, {required bool isBreak}) {
    final label = _tree.leftName(node);
    for (var target = _jumps; target != null; target = target.around) {
      final isMeant = label != .none
          ? target.labels.contains(label)
          : isBreak
          ? target.isPlain
          : target.isLoop;
      if (!isMeant) continue;
      (isBreak ? target.breaks : target.continues).add(_flow.now);
      break;
    }
    _flow.now = _flow.now.unreachable;
  }

  // Variables.

  void _variables(Node node) {
    final parts = _tree.leftPlace(node), type = _tree.nodeAt(parts, 1);
    final modifiers = _tree.modifiersAt(parts, 0);
    final isLate = modifiers.has(.late), isConstant = modifiers.has(.isConst);
    final written = type.isNone ? null : _reader.read(type);
    for (final variable in _all(_tree.rightPlace(node))) {
      final value = _tree.rightNode(variable),
          local = _locals.meaning(variable);
      body.setMeaning(variable, Meaning.of(.local, local.index));
      if (value.isNone) {
        final type = written ?? TypeId.dynamicType;
        body.setType(variable, type);
        _flow.declare(local, type, isInitialized: false, modifiers: modifiers);
        continue;
      }
      late _Answer? answer;
      final initial = isLate
          ? _later(variable, (_) => _initial(value, written))
          : _inConstant(() => _initial(value, written), isConstant: isConstant);
      answer = isLate ? null : _answer;
      _flow.forgetCondition();
      final declared = written ?? _variableType(initial);
      body.setType(variable, declared);
      _flow.declare(local, declared, isInitialized: true, modifiers: modifiers);
      _initialize(local, initial, declared);
      if (isLate) continue;
      _keepCondition(local, answer);
    }
  }

  TypeId _initial(Node value, TypeId? written) => written == null
      ? _infer(value, TypeId.unknown)
      : _inferAs(value, written);

  /// Tells the type of the first value of a variable.
  void _initialize(LocalId local, TypeId initial, TypeId declared) {
    if (_types.kind(initial) == .promoted && initial != declared) {
      _promote(local.index, initial, declared);
    } else {
      _flow.initialize(local, initial);
    }
  }

  /// The type of a variable without one whose first value has [initial].
  TypeId _variableType(TypeId initial) => switch (_types.kind(initial)) {
    .nullType => TypeId.dynamicType,
    .promoted => _types.variable(_types.variableOf(initial)),
    _ => initial,
  };

  // Branches.

  /// `if`, where [see] looks at what is in it.
  void _branch(Node node, void Function(Node) see) {
    final condition = _tree.leftNode(node), parts = _tree.rightPlace(node);
    final then = _tree.nodeAt(parts, 0), otherwise = _tree.nodeAt(parts, 1);
    _flow.now = _flow.now.split;
    final FlowState whenFalse;
    if (_tree.kind(condition) == .caseCondition) {
      whenFalse = _caseCondition(condition);
    } else {
      _inferAs(condition, _bool);
      whenFalse = _flow.ifFalse;
      _flow.now = _flow.ifTrue;
    }
    _flow.forgetCondition();
    see(then);
    final after = _flow.now;
    _flow.now = whenFalse;
    _flow.forgetCondition();
    if (!otherwise.isNone) see(otherwise);
    _flow.now = _flow.join(after, _flow.now).unsplit;
  }

  // Exceptions.

  void _try(Node node) {
    final block = _tree.leftNode(node), parts = _tree.rightPlace(node);
    final last = _tree.nodeAt(parts, 0), clauses = _tree.placeAt(parts, 1);
    final before = _flow.now;
    if (clauses == .none) {
      _statement(block);
    } else {
      _tryCatch(block, clauses);
    }
    if (last.isNone) return;
    final afterTry = _flow.now;
    final region = _locals.region(node);
    _flow.now = _flow.join(
      afterTry,
      _flow.unsure(
        before,
        _locals.writtenIn(region),
        _locals.capturedIn(region),
      ),
    );
    _statement(last);
    _flow.now = _flow.attachFinally(
      afterTry,
      _flow.now,
      _locals.writtenIn(_locals.region(last)),
    );
  }

  void _tryCatch(Node block, Place clauses) {
    final before = _flow.now, region = _locals.region(block);
    final unsure = _flow.unsure(
      before,
      _locals.writtenIn(region),
      _locals.capturedIn(region),
    );
    _flow.now = before.split;
    _statement(block);
    var after = _flow.now;
    for (final clause in _all(clauses)) {
      final parts = _tree.leftPlace(clause), type = _tree.nodeAt(parts, 0);
      _flow.now = unsure.split;
      final caught = type.isNone
          ? _program.headers.objectType
          : _reader.read(type);
      if (!type.isNone) body.setType(type, caught);
      _declareCaught(_tree.nodeAt(parts, 1), caught);
      _declareCaught(_tree.nodeAt(parts, 2), _core('StackTrace'));
      _statement(_tree.rightNode(clause));
      after = _flow.join(after, _flow.now);
    }
    _flow.now = after.unsplit;
  }

  void _declareCaught(Node name, TypeId type) {
    if (name.isNone) return;
    body.setType(name, type);
    _flow.declare(
      _locals.meaning(name),
      type,
      isInitialized: true,
      modifiers: .isFinal,
    );
  }
}
