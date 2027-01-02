part of '../dartc_frontend.dart';

/// The tags that classes get while the program is built.
///
/// A class that the program declares has a small number from the start. How many
/// there are of the others, of generic classes, of those of the libraries and
/// of functions, is only known at the end, so each family of them has a row of
/// its own until then, with room for more. [settle] closes the gaps. It moves
/// each row as a whole and keeps their order. So code can use the distance
/// between two tags of one family and compare a tag with the ends of a range
/// before that.
///
/// A table of functions has a place for each tag from its first to its last,
/// and other tables lie in what it leaves free. The classes that one table has
/// are mostly those of few families, so rows leave few gaps in the tables.
base class _Tags(var int _free) {
  static const _row = 32;

  /// Whether [tag] is a small number, which stays as it is.
  static bool isNumber(int tag) => tag >> _row == 0;

  /// Whether [tag] is one of a function.
  static bool isFunction(int tag) => tag >> _row >= _Tagged.function.firstRow;

  /// Whether [tag] is one of the lists of the libraries.
  static bool isList(int tag) {
    final row = tag >> _row;
    return row >= _Tagged.list.firstRow && row < _Tagged.function.firstRow;
  }

  final _families = <(_Tagged, Object), int>{};

  /// How many tags each row has, by its number.
  final _counts = <int, int>{};

  /// The first tag of each row, by its number, once all are known.
  final _starts = <int, int>{};

  /// The next tag of [family], or the next small number without one, for what
  /// has this [name]. The families are in the order of [_Tagged], so that few
  /// ranges have all lists and one has all functions.
  int take(Object name, [Object? family, _Tagged tagged = .generic]) {
    assert(_starts.isEmpty);
    assert(_families.length < _Tagged.map.firstRow - 1);
    if (family == null) return _free++;
    final row = _families[(tagged, family)] ??=
        tagged.firstRow + _families.length;
    final count = _counts[row] ?? 0;
    _counts[row] = count + 1;
    return (row << _row) + count;
  }

  /// The row after each one, for as many as there were at the last use.
  var _after = const <int, int>{};

  /// The number after [tag]. Behind the last tag of a row that is the first of
  /// the next one.
  int _next(int tag) {
    final row = tag >> _row, count = row == 0 ? _free : _counts[row]!;
    if (tag + 1 - (row << _row) < count) return tag + 1;
    if (_after.length <= _counts.length) {
      final rows = [0, ..._counts.keys.toList()..sort(), 1 << 30];
      _after = {for (final (i, row) in rows.skip(1).indexed) rows[i]: row};
    }
    return _after[row]! << _row;
  }

  /// Whether no range can go on from [last] to [end].
  bool _endsBetween(int last, int end) => false;

  /// The fewest ranges that have all of [tags] and others only if [free].
  List<(int, int)> ranges(Iterable<int> tags, [bool Function(int)? free]) {
    final result = <(int, int)>[];
    bool isFree(int last, int end) {
      if (_endsBetween(last, end)) return false;
      for (var tag = _next(last); tag < end; tag = _next(tag)) {
        if (free == null || !free(tag)) return false;
      }
      return true;
    }

    for (final tag in tags.toList()..sort()) {
      if (result.lastOrNull case (final first, final last)
          when isFree(last, tag)) {
        result.last = (first, tag);
      } else {
        result.add((tag, tag));
      }
    }
    return result;
  }

  /// How many tags there are so far from [first] to [last].
  int count(int first, int last) {
    final from = first >> _row, to = last >> _row;
    if (from == to) return last - first + 1;
    int before(int tag) => tag - (tag >> _row << _row);
    var between = from == 0 ? _free : _counts[from]!;
    _counts.forEach((row, count) {
      if (row > from && row < to) between += count;
    });
    return between - before(first) + before(last) + 1;
  }

  /// Gives all tags their numbers, now that no more come.
  void settle() {
    var first = _free;
    for (final row in _counts.keys.toList()..sort()) {
      _starts[row] = first;
      first += _counts[row]!;
    }
  }

  /// The number of [tag]. That behind the last tag of a row gives the number
  /// behind it too.
  int operator [](int tag) => switch (tag >> _row) {
    0 => tag,
    final row => _starts[row]! + tag - (row << _row),
  };
}

/// What has the tags of a family: classes without type parameters, others, or
/// functions. The others are maps, those that are neither maps nor iterables,
/// iterables and, last, the lists of the libraries. Whether an object is one of
/// those lists is the most frequent type test, and one range answers it. No
/// program has so many families that the rows of one kind reach those of the
/// next.
enum _Tagged(final int firstRow) {
  plain(1),
  map(1 << 17),
  generic(3 << 17),
  iterable(1 << 19),
  list(3 << 18),
  function(1 << 20),
}

/// The number of a class tag, or of the one behind a range, less that of
/// [from].
final class _TagNumber(super.value, final int from) extends IntLiteral {
  @override
  bool operator ==(Object other) =>
      other is _TagNumber && other.value == value && other.from == from;
  @override
  int get hashCode => Object.hash(value, from);
}

extension on LibraryMir {
  /// Puts the numbers of the tags in all that the program has beside its code.
  void _settleTags() {
    _tags.settle();
    _coverTypes();
    _numberTags();
  }

  /// Gives what the program has the numbers of its tags.
  void _numberTags() {
    final edges = Map.of(layouts);
    layouts.clear();
    edges.forEach((tag, own) => layouts[_tags[tag]] = own);
    _constants.data.updateAll(
      (_, c) => (tag: _tags[c.tag], text: c.text, fields: c.fields),
    );
  }

  /// [op] with the numbers of the tags.
  MirOp _settled(MirOp op) => switch (op) {
    _TagNumber(:final value, :final from) => IntLiteral(
      _tags[value] - _tags[from],
    ),
    // The next program can have more.
    _SoleBox() when numbering != null => IntLiteral(0),
    _SoleBox() => IntLiteral(switch (_soleBoxes[op]) {
      (final own, final kind) =>
        _boxesOf(kind).every((box) => box == own) ? 1 : 0,
      // Only an earlier program has it.
      null => 0,
    }),
    NewInstance(:final classTag?) when _tags[classTag] != classTag =>
      NewInstance(
        _tags[classTag],
        op.fields,
        storage: op.storage,
        traced: op.traced,
      ),
    ClassTag(:final receiver, :final usual?) => ClassTag(
      receiver,
      usual: _tags[usual],
    ),
    FunctionTable(:final places, :final targets) => FunctionTable(
      places.map((tag) => _tags[tag]),
      targets,
    ),
    ConstantTable(:final places, :final targets) => ConstantTable(
      places.map((tag) => _tags[tag]),
      targets,
    ),
    _ => op,
  };
}

extension on LibraryMir {
  /// The tag of objects with [edges], which is [tag] or else a new one.
  int _traced(
    InstanceEdges edges, {
    int borrowed = 0,
    int? tag,
    Object name = 'box',
  }) {
    final id = tag ?? _tags.take(name);
    layouts[id] = edges;
    _borrowed[id] = borrowed;
    return id;
  }

  /// The general tags, which the program has from now on.
  GeneralTags get _generalTags {
    if (_general case final tags?) return tags;
    const GeneralTags tags = (
      none: nullTag,
      boolean: boolTag,
      integer: intTag,
      floating: doubleTag,
      narrow: narrowTag,
      wide: wideTag,
    );
    const plain = (strong: <int>[], weak: null);
    layouts[tags.integer] = plain;
    layouts[tags.floating] = plain;
    return _general = tags;
  }
}

extension on _Builder {
  /// Selects among [cases] by tag, in whose order they are. An [arm] is for all
  /// neighbours that share an answer, from one place up to another. Only a split needs the tag, and
  /// without a case there is no object.
  _Typed _selectByTag<T>(
    List<(int tag, T answer)> cases,
    ValueId Function() readTag,
    _Typed Function(T answer, int from, int to) arm,
  ) {
    if (cases.isEmpty) _unreachable();
    assert(cases.indexed.skip(1).every((c) => cases[c.$1 - 1].$1 <= c.$2.$1));
    final starts = [
      for (var i = 0; i < cases.length; i++)
        if (i == 0 || cases[i - 1].$2 != cases[i].$2) i,
      cases.length,
    ];
    ValueId? tag;
    if (sources.isSeparate && sources._asked == null && starts.length > 2) {
      // Only the end tells the order of the tags.
      return _selectByEach(cases, readTag(), arm);
    }
    _Typed select(int lo, int hi) {
      final from = starts[lo];
      if (hi == lo + 1) return arm(cases[from].$2, from, starts[hi]);
      final mid = (lo + hi) ~/ 2;
      final test = _define(
        IntLess(tag ??= readTag(), _tagNumber(cases[starts[mid]].$1)),
      );
      return _choose(test, () => select(lo, mid), () => select(mid, hi));
    }

    return select(0, starts.length - 1);
  }

  /// As [_selectByTag] with a comparison for each of [cases].
  _Typed _selectByEach<T>(
    List<(int tag, T answer)> cases,
    ValueId tag,
    _Typed Function(T answer, int from, int to) arm, [
    int from = 0,
  ]) {
    final (own, answer) = cases[from];
    if (from == cases.length - 1) return arm(answer, from, from + 1);
    return _choose(
      _define(WordEquals(tag, _tagNumber(own))),
      () => arm(answer, from, from + 1),
      () => _selectByEach(cases, tag, arm, from + 1),
    );
  }
}
