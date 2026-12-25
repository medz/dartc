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

  void _become(MirFunction body) {
    _unused.remove(body.declaration);
    _bodies[body.declaration] = body;
  }

  /// Replaces the body of a function. One that nothing names any longer takes
  /// its own calls with it.
  void _replace(MirFunction body) {
    // The counts include the calls of the old body, so they come first.
    final id = body.declaration, old = bodyOf(id)!, uses = _uses;
    _become(body.atRest);
    _leaves.remove(id);
    _opens.remove(id);
    for (final target in this._calls(body)) {
      uses[target] = (uses[target] ?? 0) + 1;
    }
    final released = [...this._calls(old)];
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
