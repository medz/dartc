part of '../inference.dart';

extension on Inference {
  /// Looks at a pattern and what is behind `when`, and returns what is known
  /// where they do not match. [_flow] has what is known where they do.
  FlowState _guarded(Node node, _Matched value) {
    final isGuarded = _tree.kind(node) == .guarded;
    _missed = null;
    _match(isGuarded ? _tree.leftNode(node) : node, value);
    if (isGuarded) {
      final own = _variablesIn(node).values.map(_locals.meaning).toSet();
      _flow.guarding.addAll(own);
      _inferAs(_tree.rightNode(node), _bool);
      _flow.guarding.removeAll(own);
      _miss(_flow.ifFalse);
      _flow.now = _flow.ifTrue;
      _flow.forgetCondition();
    }
    final missed = _missed ?? _flow.now.unreachable;
    _missed = null;
    return missed;
  }

  _Matched _matchedBy(Node value) {
    final type = _use(value, TypeId.unknown), slot = _slot;
    _flow.forgetCondition();
    final source = slot == Flow.self ? Flow.noSlot : slot;
    return _Matched(
      type,
      _flow.temporary(),
      source: source,
      version: _flow.version(source),
    );
  }

  FlowState _caseCondition(Node condition) {
    final around = _missed;
    final value = _matchedBy(_tree.leftNode(condition));
    final missed = _guarded(_tree.rightNode(condition), value);
    _missed = around;
    return missed;
  }

  TypeId _switchExpression(Node node, TypeId context) {
    final around = _missed;
    final value = _matchedBy(_tree.leftNode(node));
    _flow.now = _flow.now.split;
    final types = <TypeId>[];
    FlowState? after;
    for (final part in _all(_tree.rightPlace(node))) {
      final missed = _guarded(_tree.leftNode(part), value);
      types.add(_infer(_tree.rightNode(part), context));
      after = after == null ? _flow.now : _flow.join(after, _flow.now);
      _flow.now = missed;
      _flow.forgetCondition();
    }
    final cases = [
      for (final part in _all(_tree.rightPlace(node))) _tree.leftNode(part),
    ];
    if (!_haveAll(value.type, cases)) _failUncovered(node);
    _flow.now = (after ?? _flow.now.unreachable).unsplit;
    _missed = around;
    return types.isEmpty ? TypeId.never : _oneOf(types, context);
  }

  void _switchStatement(Node node, Set<NameId> labels) {
    final around = _missed;
    final value = _matchedBy(_tree.leftNode(node));
    final jumps = _Jumps(_jumps, labels: labels);
    _jumps = jumps;
    final start = _flow.now = _flow.now.split, region = _locals.region(node);
    var hasDefault = false;
    for (final member in _all(_tree.rightPlace(node))) {
      final heads = _all(_tree.leftPlace(member));
      FlowState? matched;
      var isLabeled = false;
      for (final head in heads) {
        switch (_tree.kind(head)) {
          case .caseHead:
            final missed = _guarded(_tree.leftNode(head), value);
            matched = matched == null
                ? _flow.now
                : _flow.join(matched, _flow.now);
            _flow.now = missed;
          case .defaultHead:
            hasDefault = true;
            matched = matched == null
                ? _flow.now
                : _flow.join(matched, _flow.now);
          default:
            isLabeled = true;
        }
      }
      _shareVariables(heads);
      final missed = _flow.now;
      _flow.now = matched!.split;
      if (isLabeled) {
        // It can also come here from another case.
        _flow.now = _flow.unsure(
          start.split,
          _locals.writtenIn(region),
          _locals.capturedIn(region),
        );
      }
      _statements(_tree.rightPlace(member));
      jumps.breaks.add(_flow.now);
      _flow.now = hasDefault ? missed.unreachable : missed;
    }
    if (!hasDefault &&
        _isAlwaysExhaustive(_exhaustiveness.erased(value.type))) {
      hasDefault = _haveAll(value.type, [
        for (final member in _all(_tree.rightPlace(node)))
          for (final head in _all(_tree.leftPlace(member)))
            if (_tree.kind(head) == .caseHead) _tree.leftNode(head),
      ]);
      // Before there were patterns, the others were only passed by.
      if (!hasDefault && _tree.version.hasPatterns) _failUncovered(node);
      if (hasDefault) body.setType(node, .never);
    }
    if (hasDefault) _flow.now = _flow.now.unreachable;
    final last = _flow.now.unsplitTo(start);
    _flow.now = _joined(jumps.breaks, last).unsplit;
    _jumps = jumps.around;
    _missed = around;
  }

  /// Whether the cases for a value of [type] have to be complete.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2499-L2515)
  bool _isAlwaysExhaustive(TypeId type) {
    final known = _program.lookup.interfaceOf(type);
    switch (_types.kind(known)) {
      case .nullType:
        return true;
      case .nullable || .futureOr:
        return _isAlwaysExhaustive(_types.partOf(known));
      case .record:
        for (var i = 0; i < _types.positionalFields(known); i++) {
          if (!_isAlwaysExhaustive(_types.typeAt(known, i))) return false;
        }
        for (var i = 0; i < _types.namedFields(known); i++) {
          if (!_isAlwaysExhaustive(_types.namedField(known, i).type)) {
            return false;
          }
        }
        return true;
      case .interface:
        final id = _types.classOf(known);
        final inside = _exhaustiveness.erased(known);
        if (inside != known) return _isAlwaysExhaustive(inside);
        return known == _bool ||
            _declarations.kind(id) == .enumeration ||
            _declarations.modifiers(id).has(.sealed);
      default:
        return false;
    }
  }
}
