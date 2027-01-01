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

  /// The last program, if the next one can go on from it.
  _Stored? _stored;

  /// Takes [bodies], which are new, and the operations that only they have.
  List<BuiltFunction> _add(LibraryMir sources, List<BuiltFunction> bodies) {
    final operations = _packs.operations;
    for (var i = _settled.length; i < operations.length; i++) {
      final op = operations[i];
      if (op is _SoleBox) throw NeedsWhole('records');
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

  void _endPart({required bool isDone}) {
    _tags.endPart();
    if (!isDone) _stored = null;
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
      ...(_functions = {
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

  Set<int> _others = const {};

  /// Starts what is new in the same program.
  void beginPart() {
    _others = {..._live};
    _live.clear();
  }

  void endPart() {
    _live.addAll(_others);
    _others = const {};
  }

  /// Starts another program.
  void begin() {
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
    final row = text == null
        ? 0
        : _families[(tagged, text)] ??= tagged.firstRow + _families.length;
    return _take('${tagged.index} ${_textOf(name)}', () {
      if (_unused[row] case [..., final last] && final unused) {
        unused.removeLast();
        return last;
      }
      if (row == 0) return _free++;
      final count = _counts[row] ?? 0;
      _counts[row] = count + 1;
      return (row << _Tags._row) + count;
    });
  }

  /// The tag of [e], which the program declares without type parameters.
  int ofClass(InterfaceElement e) => _take(_textOf(e), () {
    final tag = _gone.isEmpty ? _free++ : _gone.first;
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
    InterfaceElement() => '${name.library.uri} ${name.name}',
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
      final first = _spare[kind]!, next = first + _roomFor(count);
      if (next > _spareEnds[kind]!) return false;
      _starts[row] = first;
      _ends[row] = next;
      _spare[kind] = next;
    }
    return true;
  }
}
