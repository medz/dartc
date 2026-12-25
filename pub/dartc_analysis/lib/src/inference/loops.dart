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

  /// The type of the items in a [sequence], which [value] of [type] has to be.
  TypeId _itemOf(Node value, TypeId type, ClassId sequence) {
    if (_argumentsAs(type, sequence)?.single case final item?) return item;
    if (_subtypes.isBottom(type)) return TypeId.never;
    if (_types.kind(type) == .dynamicType) return TypeId.dynamicType;
    final name = _names.text(_declarations.name(sequence));
    _fail(value, "A '$name' is wanted here, and not a '${_text(type)}'.");
  }

  void _forIn(Node node, Node inside, _Jumps jumps, void Function(Node) see) {
    final parts = _tree.leftPlace(node), variable = _tree.nodeAt(parts, 0);
    final values = _tree.nodeAt(parts, 1), kind = _tree.kind(variable);
    final isAsync = _tree.kind(node) == .awaitForIn;
    final isPattern = kind == .declareFinal || kind == .declareVar;
    _annotationsOf(variable);
    TypeId? written;
    var modifiers = Modifiers.none;
    _Destination? target;
    if (kind == .loopVariable) {
      final type = _tree.nodeAt(_tree.leftPlace(variable), 1);
      modifiers = _tree.modifiersAt(_tree.leftPlace(variable), 0);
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
    final type = _use(values, _types.interface(sequence, [wanted]));
    final item = _itemOf(values, type, sequence);
    _flow.forgetCondition();
    final before = _enterLoop(node, jumps);
    if (target != null && _flow.isSetOnce(target.local)) {
      _fail(variable, 'This can only be set once.');
    }
    if (isPattern) {
      _bindPattern(
        _tree.leftNode(variable),
        item,
        isFinal: kind == .declareFinal,
      );
    } else if (target != null) {
      _write(target, _coerced(values, item, target.type));
    } else {
      final local = _locals.meaning(variable);
      final declared = written ?? _variableType(item);
      body.setType(variable, declared);
      _flow.declare(local, declared, isInitialized: true, modifiers: modifiers);
      _initialize(local, _coerced(values, item, declared), declared);
    }
    see(inside);
    // A variable around that the loop sets can have another type where a jump
    // leaves it.
    final after = _flow.join(_flow.now, before);
    _flow.now = _joined(jumps.breaks, after).unsplit;
    _flow.forgetCondition();
  }
}
