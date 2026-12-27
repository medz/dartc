part of '../dartc_optimize.dart';

extension UnusedFunctions on LeafInliner {
  /// What a call to [id] runs now, or null for a function of the runtime.
  MirFunction? bodyOf(Declaration id) =>
      _unused[id]?.open(_packed.operations) ?? _bodies[id];

  /// Whether nothing calls [id] any longer.
  bool isUnused(Declaration id) => _unused.containsKey(id);

  void _putAway(Declaration id, MirFunction body) {
    _unused[id] = _packed.pack(body);
    _bodies[id] = MirFunction(id, const []);
    _fitted.remove(_leaves.remove(id));
    _opens.remove(id);
  }

  /// Installs [body] and gives back the body whose calls are still counted.
  /// Putting a function away has already released its calls.
  MirFunction? _install(MirFunction body) {
    final id = body.declaration, old = _bodies[id]!;
    _bodies[id] = body;
    _leaves.remove(id);
    _opens.remove(id);
    return _unused.remove(id) == null ? old : null;
  }

  /// Replaces the body of a function. One that nothing names any longer takes
  /// its own calls with it.
  void _replace(MirFunction body) {
    // Count the original functions before installing the first replacement.
    final uses = _uses, old = _install(body.atRest);
    if (identical(old, body)) return;
    for (final target in this._calls(body)) {
      uses[target] = (uses[target] ?? 0) + 1;
    }
    if (old == null) return;
    final released = this._calls(old);
    while (released.isNotEmpty) {
      final target = released.removeLast();
      final left = uses[target] = uses[target]! - 1;
      if (left == 0 && !roots.contains(target)) {
        if (bodyOf(target) case final unused?) {
          released.addAll(this._calls(unused));
          _putAway(target, unused);
        }
      }
    }
  }
}
