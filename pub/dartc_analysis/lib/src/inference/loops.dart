part of '../inference.dart';

extension on Inference {
  /// A loop, where [see] looks at what is in it.
  void _loop(
    Node node,
    void Function(Node) see, [
    Set<NameId> labels = const {},
  ]) {
    final jumps = _Jumps(_jumps, isLoop: true, labels: labels);
    final left = _tree.leftNode(node), right = _tree.rightNode(node);
    switch (_tree.kind(node)) {
      case .whileLoop:
        _while(node, left, right, jumps);
      case .doLoop:
        _do(node, left, right, jumps);
      case .forLoop:
        _for(node, right, jumps, see);
      default:
        _forIn(node, right, jumps, see);
    }
    _jumps = jumps.around;
  }

  /// Begins what runs more than once, and returns what is known there.
  FlowState _enterLoop(Node node, _Jumps jumps) {
    _jumps = jumps;
    final region = _locals.region(node);
    return _flow.now = _flow.unsure(
      _flow.now.split,
      _locals.writtenIn(region),
      _locals.capturedIn(region),
    );
  }

  void _condition(Node node) {
    _inferAs(node, _bool);
  }

  void _while(Node node, Node condition, Node statement, _Jumps jumps) {
    _enterLoop(node, jumps);
    _condition(condition);
    final whenFalse = _flow.ifFalse;
    _flow.now = _flow.ifTrue;
    _flow.forgetCondition();
    _statement(statement);
    _flow.now = _flow.inheritTested(
      _joined(jumps.breaks, whenFalse).unsplit,
      _flow.now,
    );
  }

  void _do(Node node, Node statement, Node condition, _Jumps jumps) {
    _enterLoop(node, jumps);
    _statement(statement);
    _flow.now = _joined(jumps.continues, _flow.now);
    _condition(condition);
    _flow.now = _joined(jumps.breaks, _flow.ifFalse).unsplit;
    _flow.forgetCondition();
  }

  void _for(Node node, Node inside, _Jumps jumps, void Function(Node) see) {
    final parts = _tree.leftPlace(node), first = _tree.nodeAt(parts, 0);
    final condition = _tree.nodeAt(parts, 1);
    if (!first.isNone) {
      _isStatement(first) ? _statement(first) : _infer(first, TypeId.unknown);
      _flow.forgetCondition();
    }
    final before = _enterLoop(node, jumps);
    var whenFalse = before.unreachable;
    if (!condition.isNone) {
      _condition(condition);
      whenFalse = _flow.ifFalse;
      _flow.now = _flow.ifTrue;
      _flow.forgetCondition();
    }
    see(inside);
    _flow.now = _joined(jumps.continues, _flow.now);
    for (final update in _all(_tree.placeAt(parts, 2))) {
      _inferUnused(update);
    }
    _flow.now = _flow.inheritTested(
      _joined(jumps.breaks, whenFalse).unsplit,
      _flow.now,
    );
    _flow.forgetCondition();
  }

  bool _isStatement(Node node) => switch (_tree.kind(node)) {
    .variables || .declareFinal || .declareVar => true,
    _ => false,
  };

  void _forIn(Node node, Node inside, _Jumps jumps, void Function(Node) see) {
    final parts = _tree.leftPlace(node), variable = _tree.nodeAt(parts, 0);
    final values = _tree.nodeAt(parts, 1), kind = _tree.kind(variable);
    final isAsync = _tree.kind(node) == .awaitForIn;
    final isPattern = kind == .declareFinal || kind == .declareVar;
    TypeId? written;
    _Destination? target;
    if (kind == .loopVariable) {
      final type = _tree.nodeAt(_tree.leftPlace(variable), 1);
      if (!type.isNone) written = _reader.read(type);
    } else if (!isPattern) {
      target = _destination(variable, reads: false);
    }
    final wanted = isPattern
        ? _patternContext(_tree.leftNode(variable))
        : written ?? (target == null ? TypeId.unknown : _wanted(target));
    final sequence = isAsync
        ? _program.asyncClass('Stream')
        : _program.coreClass('Iterable');
    final type = _infer(values, _types.interface(sequence, [wanted]));
    final item =
        _argumentsAs(type, sequence)?.single ??
        (_subtypes.isBottom(type) ? TypeId.never : TypeId.dynamicType);
    _flow.forgetCondition();
    final before = _enterLoop(node, jumps);
    if (isPattern) {
      _bindPattern(_tree.leftNode(variable), item);
    } else if (target != null) {
      _write(target, _made(item, target.type));
    } else {
      final local = _locals.meaning(variable);
      final declared = written ?? _variableType(item);
      body.setType(variable, declared);
      _flow.declare(local, declared, isInitialized: true);
      _initialize(local, _made(item, declared), declared);
    }
    see(inside);
    // A variable around that the loop sets can have another type where a jump
    // leaves it.
    final after = _flow.join(_flow.now, before);
    _flow.now = _joined(jumps.breaks, after).unsplit;
    _flow.forgetCondition();
  }
}
