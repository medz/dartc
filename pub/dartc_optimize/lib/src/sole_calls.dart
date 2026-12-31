part of '../dartc_optimize.dart';

/// Functions that only one call enters, which can move there.
extension SoleCalls on LeafInliner {
  bool _isAlone(Declaration target) =>
      _uses[target] == 1 || parts.contains(target);

  /// Whether the call to [callee] is the only way into it, so that inlining
  /// moves the body and saves the call.
  bool _movable(StaticCall call, _Leaf callee) =>
      _isAlone(call.target) &&
      !roots.contains(call.target) &&
      !(callee.loops && (_counts[call.target]?.isCounted ?? false));

  /// Tells of a call in [function] whether the callee can move there. If
  /// many others call [function], it matters more that it needs no frame than
  /// that it is small enough for them to take in. That can still save them a
  /// new object. What chooses by a class stays apart until the loops are
  /// divided.
  bool Function(ValueId, StaticCall, _Leaf) _moves(
    MirFunction function, {
    required bool isLast,
  }) {
    final isShared = (_uses[function.declaration] ?? 0) >= 8;
    late final wraps = !isLast && _wraps(function);
    late final multiplies = _multiplies(function);
    late final divides =
        !isLast &&
        _tags != null &&
        !_seen.contains(function.declaration) &&
        _hasLoop(function);
    return (id, call, callee) =>
        _movable(call, callee) &&
        !(_usual(call.target) != null && divides) &&
        !((isLast || isShared) && callee.needsFrameIn(function, id)) &&
        !((!isShared || callee.makes) && wraps) &&
        (!callee.multiplies || multiplies);
  }

  /// Moves the functions into [body] that nothing else calls. This comes last,
  /// as a call can become the only one after others moved or went away, and as
  /// no function takes in [body] any more. What a loop of numbers calls stays as
  /// it is for threads to share.
  MirFunction inlineSole(MirFunction body, {required int maxValues}) {
    if (!body.has(.call)) return body;
    final alone =
        !_scalars.contains(body.declaration) && body.blocks.any(_callsAlone);
    if (!alone && !body.blocks.any(_endsUnknown)) return body;
    final known = _endFailures(_named(body));
    if (!alone) return known;
    return _endFailures(_inline(known, maxValues, _sole, isLast: true));
  }

  /// Whether [block] calls what never returns and was made before that was
  /// known, as functions that call each other are.
  bool _endsUnknown(BasicBlock<MirOp> block) =>
      block.has(.call) &&
      block.definitions.any(
        (d) => switch (d.$2) {
          StaticCall(:final target, fails: false) => _failing.contains(target),
          _ => false,
        },
      );

  /// The body for [call] if no other enters it or if it is less than a call. One
  /// that only fails stays, and so does one of numbers alone, whose own calls
  /// threads can share.
  _Leaf? _sole(StaticCall call) =>
      (_isAlone(call.target) || _isBare(call.target)) &&
          !_failing.contains(call.target) &&
          !_scalars.contains(call.target)
      ? _leaf(call.target)
      : null;

  /// Whether [target] does one thing at most. A function that calls others in a
  /// circle can end like that after its callers were finished.
  bool _isBare(Declaration target) => switch (bodyOf(target)?.blocks) {
    [BasicBlock(:final definitions, end: Return())] =>
      definitions.length <= 1 && definitions.every((d) => !d.$2.effects.calls),
    _ => false,
  };

  bool _callsAlone(BasicBlock<MirOp> block) =>
      !block.cold &&
      block.has(.call) &&
      block.definitions.any(
        (d) => switch (d.$2) {
          final StaticCall call when !block.catches(d.$1) => switch (_sole(
            call,
          )) {
            final callee? => _isBare(call.target) || _movable(call, callee),
            null => false,
          },
          _ => false,
        },
      );
}

/// Whether a target can have two bodies for [body], as fused products are not
/// in every processor. A function that has none keeps its one body.
bool _multiplies(MirFunction body) =>
    body.blocks.any((b) => b.definitions.any((d) => d.$2 is DoubleProduct));
