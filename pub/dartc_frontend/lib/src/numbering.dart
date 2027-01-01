part of '../dartc_frontend.dart';

/// What the translations of a program that changes have in common: the numbers
/// of its classes, constants, tables and operations. So a function that did not
/// change becomes the same again, and its code can stay.
///
/// It tells nothing about the program. What has another name after a change, or
/// the name that something else had, only costs time.
final class Numbering({required final bool keepsLines}) {
  /// What has to share its code.
  final shared = SharedCode();

  late final _packs = PackedForms(keepsLines: keepsLines);
  final _tags = _LastingTags();
  final _constants = _Constants();
  final _tables = <TableOp<Object>, Declaration>{};

  /// The operations of [_packs] with the numbers of the tags.
  final _settled = <MirOp>[];
  var _functions = <Declaration, BuiltFunction>{};

  /// See [Model.versions], and what they were at the last [mark].
  var _versions = <String, String>{}, _oldVersions = const <String, String>{};

  /// The last program, if the next one can go on from it.
  _Stored? _stored;

  /// Takes [bodies], which are new, and the operations that only they have.
  List<BuiltFunction> _add(LibraryMir sources, List<BuiltFunction> bodies) {
    final operations = _packs.operations;
    for (var i = _settled.length; i < operations.length; i++) {
      final op = operations[i];
      _settled.add(sources._settled(op));
    }
    return [
      for (final body in bodies)
        switch (_functions[body.code.declaration]) {
          final old? when old.code.isSame(body.code) => old,
          _ => body,
        },
    ];
  }

  /// The program after the last one that [mark] took, and its functions.
  _Stored? _nextStored;
  Map<Declaration, BuiltFunction>? _next;

  /// Whether the next program can come from the marked one and what it touches.
  bool _goesOn = true;

  /// Whether the last program changed what the marked one has, which then does
  /// not come back.
  bool isOther = false;

  /// How many functions the last program had translated, and whether these were
  /// all.
  int translated = 0;
  bool isWhole = true;

  /// How much there was of each at the last [mark].
  ({int operations, int constants, int tables})? _marked;

  /// The constants with symbols that stand for other data in each program.
  Iterable<String> get reserved => _constants._reserved;

  /// Has the next programs go on from this one.
  void mark() {
    if (_next case final next?) _functions = next;
    if (_nextStored case final next?) _stored = next;
    _next = _nextStored = null;
    _goesOn = true;
    isOther = false;
    _oldVersions = {..._versions};
    _tags.mark();
    _marked = (
      operations: _packs.operations.length,
      constants: _constants._keys.length,
      tables: _tables.length,
    );
  }

  /// Takes back all since the last [mark], so that the next program gets what
  /// it would have got right after that.
  void reset() {
    final (:operations, :constants, :tables) = _marked!;
    _next = _nextStored = null;
    _goesOn = true;
    _versions = {..._oldVersions};
    _tags.reset();
    _packs.shorten(operations);
    if (_settled.length > operations) _settled.length = operations;
    _shorten(_constants._keys, constants);
    _constants._reserved.removeWhere(
      (s) => int.parse(s.split(".").last) >= constants,
    );
    _shorten(_tables, tables);
  }

  /// How many operations and constants the first program had.
  int _first = 0;

  /// Whether much of what this holds can be of programs that are gone.
  bool get isWorn => _count > 2 * _first + (1 << 14);
  int get _count => _settled.length + _constants._keys.length;

  /// The [bodies] of the program of [sources], whose tags have their numbers.
  /// One that is the same as before is the object that it was.
  List<BuiltFunction> _settle(LibraryMir sources, List<BuiltFunction> bodies) {
    final operations = _packs.operations, changed = <MirOp>{};
    for (final (i, op) in operations.indexed) {
      if (i == _settled.length) {
        _settled.add(sources._settled(op));
      } else if (_tags.moved || op is _SoleBox) {
        final old = _settled[i], now = sources._settled(op);
        if (old is IntLiteral && now is IntLiteral && now.value == old.value) {
          continue;
        }
        if (identical(old, now)) continue;
        _settled[i] = now;
        changed.add(op);
      }
    }
    isOther = _tags.moved || changed.isNotEmpty;
    if (_first == 0) _first = _count;
    // Seldom any.
    bool isChanged(PackedFunction function) =>
        changed.isNotEmpty &&
        function
            .open(operations)
            .blocks
            .any(
              (b) => b.definitions.any(
                (d) => changed.contains(operations[_packs.placeOf(d.$2)]),
              ),
            );
    return [
      ...(_next = {
        for (final body in bodies)
          body.code.declaration: switch (_functions[body.code.declaration]) {
            final old?
                when old.code.isSame(body.code) && !isChanged(body.code) =>
              old,
            _ => body,
          },
      }).values,
    ];
  }
}

/// Takes out of [map] all that came after its first [length] entries.
void _shorten<K, V>(Map<K, V> map, int length) {
  if (map.length == length) return;
  map.keys.skip(length).toList().forEach(map.remove);
}

/// The tags of a program that changes. What has the same name as before gets
/// the same number, and there is room for more.
final class _LastingTags() extends _Tags {
  this : super(_Objects.firstTag);

  /// The tags by name, and those that this program has.
  final _named = <String, int>{};
  final _live = <int>{};

  /// The tags of the classes that the program declares without type parameters,
  /// and those of them that it has no more. All of them are known before code
  /// tests any, so no range has to leave the others out.
  final _classes = <int>{}, _gone = <int>{};

  /// The other tags in each row that nothing has any more.
  final _unused = <int, List<int>>{};

  /// The end of the room that each row has.
  final _ends = <int, int>{};

  /// The room that is left for new rows of each kind, from the first tag to the
  /// second.
  final _spare = <_Tagged, int>{}, _spareEnds = <_Tagged, int>{};

  /// Whether the last [settle] gave other numbers to tags that had some.
  bool moved = false;

  /// What there was at the last [mark].
  ({
    int free,
    int named,
    int families,
    Set<int> live,
    Set<int> classes,
    Set<int> gone,
    Map<int, int> counts,
    Map<int, List<int>> unused,
    Map<int, int> starts,
    Map<int, int> ends,
    Map<_Tagged, int> spare,
  })?
  _marked;

  Set<int> _others = const {};

  void mark() {
    _live.addAll(_others);
    _others = const {};
    _marked = (
      free: _free,
      named: _named.length,
      families: _families.length,
      live: {..._live},
      classes: {..._classes},
      gone: {..._gone},
      counts: {..._counts},
      unused: _unused.map((row, tags) => MapEntry(row, [...tags])),
      starts: {..._starts},
      ends: {..._ends},
      spare: {..._spare},
    );
  }

  /// Whether there was [tag] at the last [mark].
  bool isKnown(int tag) {
    final row = tag >> _Tags._row, old = _marked!;
    return tag - (row << _Tags._row) <
        (row == 0 ? old.free : old.counts[row] ?? 0);
  }

  void reset() {
    final old = _marked!;
    _free = old.free;
    _shorten(_named, old.named);
    _shorten(_families, old.families);
    _others = const {};
    _after = const {};
    void renew<K, V>(Map<K, V> map, Map<K, V> old) => map
      ..clear()
      ..addAll(old);
    for (final (set, old) in [
      (_live, old.live),
      (_classes, old.classes),
      (_gone, old.gone),
    ]) {
      set
        ..clear()
        ..addAll(old);
    }
    renew(_counts, old.counts);
    renew(_unused, old.unused.map((row, tags) => MapEntry(row, [...tags])));
    renew(_starts, old.starts);
    renew(_ends, old.ends);
    renew(_spare, old.spare);
  }

  /// Starts what is new in the same program.
  void beginPart() {
    _others = _marked!.live;
    _live.clear();
  }

  /// Starts another program.
  void begin() {
    if (_marked != null) return _live.clear();
    _named.removeWhere((_, tag) {
      if (_live.contains(tag)) return false;
      if (_classes.contains(tag)) {
        _gone.add(tag);
      } else {
        (_unused[tag >> _Tags._row] ??= []).add(tag);
      }
      return true;
    });
    _live.clear();
  }

  @override
  int take(Object name, [Object? family, _Tagged tagged = .generic]) {
    final Object? text = family == null ? null : _textOf(family);
    final row = text == null ? 0 : _rowOf(tagged, text);
    return _take('${tagged.index} ${_textOf(name)}', () {
      if (_unused[row] case [..., final last] && final unused
          when _marked == null) {
        unused.removeLast();
        return last;
      }
      if (row == 0) return _free++;
      final count = _counts[row] ?? 0;
      _counts[row] = count + 1;
      return (row << _Tags._row) + count;
    });
  }

  /// The row of a family. What is new since the last [mark] has rows of its own
  /// at the end of all, which no range in code that stays goes over.
  int _rowOf(_Tagged tagged, Object text) {
    int add(Object text) =>
        _families[(tagged, text)] ??= tagged.firstRow + _families.length;
    final old = _marked?.families;
    if (old == null) return add(text);
    final row = _families[(tagged, text)];
    return row != null && row - tagged.firstRow < old
        ? add((text, old))
        : add(text);
  }

  // New rows of a kind come between it and the next one.
  @override
  bool _endsBetween(int last, int end) {
    final row = last >> _Tags._row, next = end >> _Tags._row;
    return row != next && (row == 0 || _kindOf(row) != _kindOf(next));
  }

  /// The tag of [e], which the program declares without type parameters.
  int ofClass(InterfaceElement e) => _take(_textOf(e), () {
    // Code that stays can take one that is gone for one of its own.
    final tag = _gone.isEmpty || _marked != null ? _free++ : _gone.first;
    _gone.remove(tag);
    _classes.add(tag);
    return tag;
  });

  /// The tag of [name], or the one that [add] gives. Several things can have
  /// one name, and come in the same order as before in most cases.
  int _take(String name, int Function() add) {
    while (true) {
      final known = _named[name];
      if (known == null) break;
      if (_live.add(known)) return known;
      stderr.writeln('TWICE $name');
      name += "'";
    }
    final tag = _named[name] = add();
    _live.add(tag);
    return tag;
  }

  static String _textOf(Object name) => switch (name) {
    InterfaceElement(:final library, name: final own, :final model) =>
      switch ('${library.uri} $own') {
        final name => '$name${model.versions[name] ?? ''}',
      },
    // Most closures come after others whose lines change.
    (final _Routine code, final _Kind? bound, final DartType type) =>
      '${code.declaration} ${bound?.key} ${type.key}',
    final DartType type => type.key,
    _ => '$name',
  };

  @override
  int _next(int tag) {
    do {
      tag = super._next(tag);
    } while (_gone.contains(tag));
    return tag;
  }

  @override
  void settle() {
    moved = false;
    if (_starts.isNotEmpty && _fits()) return;
    moved = _starts.isNotEmpty;
    _starts.clear();
    _ends.clear();
    final rows = _counts.keys.toList()..sort();
    var at = _starts[0] = 0;
    at = _ends[0] = _roomFor(_free);
    for (final kind in _Tagged.values) {
      for (final row in rows) {
        if (_kindOf(row) != kind) continue;
        _starts[row] = at;
        at = _ends[row] = at + _roomFor(_counts[row]!);
      }
      _spare[kind] = at;
      _spareEnds[kind] = at += 1024;
    }
  }

  static int _roomFor(int count) => count + count ~/ 2 + 16;
  static _Tagged _kindOf(int row) =>
      _Tagged.values.lastWhere((kind) => kind.firstRow <= row);

  /// Whether all have room, which each new row gets here.
  bool _fits() {
    if (_free > _ends[0]!) return false;
    for (final row in _counts.keys.toList()..sort()) {
      final count = _counts[row]!;
      if (_ends[row] case final end?) {
        if (_starts[row]! + count > end) return false;
        continue;
      }
      final kind = _kindOf(row);
      // Ranges of tags need the rows of a kind in order.
      if (_ends.keys.any((r) => r > row && _kindOf(r) == kind)) return false;
      final first = _spare[kind]!;
      final next = first + (_marked == null ? _roomFor(count) : count + 2);
      if (next > _spareEnds[kind]!) return false;
      _starts[row] = first;
      _ends[row] = next;
      _spare[kind] = next;
    }
    return true;
  }
}
