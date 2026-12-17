/// Collects the classes [C] a program creates and the selectors [S] it calls,
/// and finds every pair of them that can meet.
///
/// Both collections only grow and are bounded by the program, so taking
/// entries until there are none terminates.
final class World<C extends Object, S extends Object>(
  final Iterable<C> Function(C created) _superclassesOf,
) {
  final _classes = <C>{};

  /// Those of [_classes] that objects of each receiver can be of.
  final _subclasses = <C, List<C>>{};
  final _selectors = <C, Set<S>>{};
  final _found = <(C, S)>{};
  final _pending = <(C, S)>{};

  /// The classes with objects, in the order they were found.
  List<C> get classes => List.unmodifiable(_classes);

  /// Records that objects of class [created] can exist.
  void instantiate(C created) {
    if (!_classes.add(created)) return;
    for (final receiver in _superclassesOf(created)) {
      (_subclasses[receiver] ??= []).add(created);
      for (final selector in _selectors[receiver] ?? const {}) {
        _meet(created, selector);
      }
    }
  }

  /// Records a call of [selector] on objects of [receiver] or its subclasses.
  void call(S selector, C receiver) {
    if (!(_selectors[receiver] ??= {}).add(selector)) return;
    for (final created in _subclasses[receiver] ?? const []) {
      _meet(created, selector);
    }
  }

  void _meet(C created, S selector) {
    if (_found.add((created, selector))) _pending.add((created, selector));
  }

  /// The pairs found since the last time, each given once.
  Set<(C, S)> takeEntries() {
    final entries = Set.of(_pending);
    _pending.clear();
    return entries;
  }
}
