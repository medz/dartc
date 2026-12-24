part of '../allocation.dart';

/// The calls of a function in the order of its code, as runs of those with the
/// same handler.
final class HandlerRuns<Handler extends Object>() {
  final _runs = <(int, Handler?)>[];
  var _last = 0, _before = 0;

  int get _end => _runs.lastOrNull?.$1 ?? 0;

  /// Notes a call that returns to [offset].
  void returned(int offset) {
    _before = _last;
    _last = offset;
  }

  /// Gives the last call a [handler].
  void caught(Handler handler) {
    if (_before > _end) _runs.add((_before, null));
    _runs.add((_last, handler));
  }

  /// Where the last call of each run returns, with the handler if there is
  /// one. A function without handlers has no runs.
  List<(int, Handler?)> finish() {
    if (_runs.isNotEmpty && _last > _end) _runs.add((_last, null));
    return _runs;
  }
}

/// The registers in [saved] in the order in which a throw loads those that a
/// frame saved. Most frames save a few of the first. So the second one, the
/// third, the fifth and so on first ask whether the frame may be done.
Iterable<({int index, bool mayEnd})> restoreOrder(int saved) sync* {
  var count = 0;
  for (var i = 0; i < saved.bitLength; i++) {
    if (saved >> i & 1 == 0) continue;
    yield (index: i, mayEnd: count > 0 && count & count - 1 == 0);
    count++;
  }
}

Set<BlockId> _onlyCaught(LirFunction function) {
  final handlers = <BlockId>{}, others = <BlockId>{};
  for (final BasicBlock(:end) in function.blocks) {
    if (end case Catch(:final next, :final handler)) {
      handlers.add(handler.block);
      others.add(next.block);
    } else {
      others.addAll(end.edges.map((e) => e.block));
    }
  }
  return handlers.difference(others);
}

extension Throwing on RegisterAllocation {
  /// Whether [call] with [id] is a throw that this function does not catch. Its
  /// search can start at the caller if the saved registers are back before.
  bool throwsOutward(ValueId id, CallDirect call) =>
      call.target == throwObject && stops.contains(id);
}
