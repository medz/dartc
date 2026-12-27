part of '../dartc_optimize.dart';

/// The places that one operation can change together: those of a field by its
/// number, all elements, all spans, all classes, or all lengths of Strings,
/// which nothing changes.
extension type const _PlaceKind(int number) {
  new of(_Place place)
    : this(
        place.field ??
            (place.span != null
                ? spans.number
                : place.index != null
                ? elements.number
                : classes.number),
      );

  static const elements = _PlaceKind(-1), spans = _PlaceKind(-2);
  static const classes = _PlaceKind(-3), lengths = _PlaceKind(-4);

  /// The kind of the place that [op] reads, or stores a known value in.
  static _PlaceKind? used(MirOp op) => switch (op) {
    ReadField(weak: true) => null,
    ReadField(:final field) || WriteField(:final field) => _PlaceKind(field),
    ReadElement() || WriteElement() => elements,
    ReadSpan() => spans,
    ClassTag() => classes,
    StringLength() => lengths,
    _ => null,
  };
}

/// What the places of one kind hold.
final class _Found(
  final Object owner,
  final Map<_Place, (ValueId, int)> places, {

  /// The time after which none of them was found.
  var int newest = -1,
});

/// What places hold at one point. Each fact has the value and a number that
/// grows with the time it was found. Points share all facts, and then those of
/// a kind, until one of them changes these.
final class _Known([_Known? before]) {
  Map<_PlaceKind, _Found> _facts = before?._facts ?? {};

  /// A point owns the facts it wrote since it last shared them.
  /// Sharing ends that ownership for both points.
  Object? _owner = before == null ? Object() : null;

  this {
    before?._owner = null;
  }

  ValueId? operator [](_Place place) =>
      _facts[_PlaceKind.of(place)]?.places[place]?.$1;

  Object _separate() {
    if (_owner case final owner?) return owner;
    _facts = {..._facts};
    return _owner = Object();
  }

  /// The facts of [kind], for this point alone.
  _Found _own(_PlaceKind kind) {
    final owner = _separate(), before = _facts[kind];
    if (before != null && identical(before.owner, owner)) return before;
    return _facts[kind] = _Found(owner, {
      ...?before?.places,
    }, newest: before?.newest ?? -1);
  }

  void set(_Place place, ValueId value, int time) {
    final facts = _own(_PlaceKind.of(place));
    facts.places.update(
      place,
      (before) => (value, before.$2),
      ifAbsent: () => (value, time),
    );
    facts.newest = time;
  }

  void _filter(_PlaceKind kind, bool Function(_Place, ValueId) stays) {
    final facts = _facts[kind];
    if (facts == null ||
        facts.places.entries.every((e) => stays(e.key, e.value.$1))) {
      return;
    }
    final owner = _separate();
    if (!identical(facts.owner, owner)) {
      _facts[kind] = _Found(owner, {
        for (final MapEntry(key: place, value: fact) in facts.places.entries)
          if (stays(place, fact.$1)) place: fact,
      }, newest: facts.newest);
    } else {
      facts.places.removeWhere((place, fact) => !stays(place, fact.$1));
    }
  }

  /// Drops what [op] can change. Fields known before an object was [made]
  /// belong to other objects.
  void pass(MirOp op, _Loops loops, ValueTable<int> made) {
    if (_facts.isEmpty) return;
    final Effects(:calls, :writes) = op.effects;
    if (!calls && writes.isEmpty) return;
    if (op case WriteField(:final field, :final receiver)) {
      final when = made[receiver];
      if (when != null && (_facts[_PlaceKind(field)]?.newest ?? -1) < when) {
        return;
      }
    }
    if (calls && (op is! StaticCall || op.writes == null)) {
      // A clock read cannot change a field. Keeping fields of new objects
      // known can eliminate them without extending unrelated live ranges.
      if (op case StaticCall(target: monotonicTime || wallTime)) {
        for (final kind in _facts.keys) {
          _filter(kind, (p, _) => p.field != null && made.containsKey(p.owner));
        }
        return;
      }
      _facts = {};
      _owner ??= Object();
      return;
    }
    final changes = _Changes(loops)..add(op);
    for (final kind in changes.kinds) {
      _filter(kind, (place, _) => changes.keeps(place));
    }
  }

  /// Drops what [changes] can change and what [others] do not all agree on.
  void join(List<_Known?> others, _Changes? changes) {
    if (changes == null && others.every((o) => identical(o?._facts, _facts))) {
      return;
    }
    for (final MapEntry(key: kind, value: facts) in _facts.entries) {
      final changed = changes?.reaches(kind) ?? false;
      if (!changed && others.every((o) => identical(o?._facts[kind], facts))) {
        continue;
      }
      _filter(
        kind,
        (place, v) =>
            (!changed || changes!.keeps(place)) &&
            others.every((o) => o?[place] == v),
      );
    }
  }

  /// The fields that a loop with [changes] can change
  /// while all the ways to it know them, in the order in which they were found.
  Iterable<_Place> carried(List<_Known?> others, _Changes changes) {
    final found = [
      for (final MapEntry(key: kind, value: facts) in _facts.entries)
        // A field is tracked only if this function also reads it.
        if (kind.number >= 0 && changes.reaches(kind))
          for (final MapEntry(key: place, value: (_, time))
              in facts.places.entries)
            if (!changes.keeps(place) && others.every((o) => o?[place] != null))
              (place, time),
    ];
    return (found..sort((a, b) => a.$2 - b.$2)).map((fact) => fact.$1);
  }
}
