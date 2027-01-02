part of '../dartc_frontend.dart';

/// An object for records of one shape, whose tag tells the [kind] of each
/// field. An int or a double that a static type tells is a field as it is. Any
/// other field has a general word.
///
/// So records of one shape can be in unlike boxes: `('a', 1)` in one with an
/// int, and in one with two general words where it was made as an
/// `(Object, Object)`. They are equal and have the same types.
final class _RecordBox(final _Record kind, final int tag) {
  /// Takes what one of the last program had.
  void merge(_Record record, List<int> values) {
    made ??= record;
    if (made != record) made = kind;
    for (final (i, value) in values.indexed) {
      _values[i] |= value;
    }
  }

  /// What the fields have at every construction, widened to the storage
  /// representation when two constructions disagree.
  _Record? made;

  /// The possible values of each field, as in [_possible].
  final List<int> _values = List.filled(kind.fields.length, 0);

  /// Two bits for the kind of each field, from the lowest on.
  int get kinds {
    var bits = 0;
    for (var i = kind.fields.length - 1; i >= 0; i--) {
      bits =
          bits << 2 |
          switch (kind.fields[i]) {
            _Value.integer => 2,
            _Value.floating => 3,
            _ => 1,
          };
    }
    return bits;
  }

  /// Whether a record of the kind [other], of the same shape, can be in one.
  bool holds(_Record other) {
    if (made == null) return false;
    for (var i = 0; i < _values.length; i++) {
      if (_values[i] & _possible(other.fields[i]) == 0) return false;
    }
    return true;
  }

  /// One bit each for int, double and every other value including null.
  static int _possible(_Kind field) => switch (field) {
    _Value.integer => 1,
    _Value.floating => 2,
    _Numbers() =>
      (field.integer ? 1 : 0) | (field.floating ? 2 : 0) | (field.none ? 4 : 0),
    _Value.managed => 7,
    _ => 4,
  };

  /// The program puts a record of the kind [record] in one.
  void add(_Record record) {
    made ??= record;
    if (made != record) made = kind;
    for (var i = 0; i < _values.length; i++) {
      _values[i] |= _possible(record.fields[i]);
    }
  }
}

/// One if a record of some kind can only be in a box of its own. That is known when
/// the program makes no more of them, as the tags get their numbers. Until then
/// nothing may fold this. Zero leads to code for every box.
final class _SoleBox._(final (String, String) _keys) extends IntLiteral {
  this : super(0);
  new(_RecordBox own, _Record kind) : this._((own.kind.key, kind.key));

  @override
  bool operator ==(Object other) => other is _SoleBox && other._keys == _keys;
  @override
  int get hashCode => _keys.hashCode;
}

/// Records as general words.
extension on _Builder {
  /// A record as an object.
  _Typed _box(_Typed value) {
    final box = sources._makeBox(value.kind as _Record);
    return _packedRecord(box, _as(value, box.kind));
  }

  _Typed _packedRecord(_RecordBox box, _Typed record) {
    final fields = box.kind.fields;
    final object = _define(
      NewInstance(box.tag, fields.length, storage: .unlessEscaping),
    );
    for (final (i, field) in fields.indexed) {
      final word = record.lanes[i];
      _define(WriteField(object, i, word, reference: field == _Value.managed));
    }
    return .of(_Value.managed, object);
  }

  /// The fields of the record in [value], an object with the tag of [box].
  _Typed _fieldsIn(ValueId value, _RecordBox box) {
    final fields = box.kind.fields;
    return _record(
      box.kind,
      (i) => .of(
        fields[i],
        _define(
          ReadField(
            value,
            i,
            reference: fields[i] == _Value.managed,
            size: fields.length,
          ),
        ),
      ),
    );
  }

  /// A single layout lets the caller read just the fields it uses. With
  /// several, duplicating a read of a pair is small enough to save a call.
  _Typed _unbox(ValueId value, _Record kind) {
    final own = sources._boxOf(kind);
    final only = _define(sources._soleBox(own, kind));
    final matches = kind.lanes.length > 2
        ? _literal(0)
        : _define(WordEquals(_define(ClassTag(value)), _tagNumber(own.tag)));
    return _choose(
      _define(IntOr(only, matches)),
      () => _as(_fieldsIn(value, own), kind),
      () => _unboxed(value, kind),
    );
  }

  /// As [_unbox] where [value] is mostly in another box.
  _Typed _unboxed(ValueId value, _Record kind) => _defer(
    Declaration(library: 'dartc:members', name: 'record as ${kind.key}'),
    [.of(_Value.managed, value)],
    kind,
    (f, words) => f._perBox(
      words.single.word,
      f.sources._boxesOf(kind),
      (record, _) => f._as(record, kind),
    ),
  );

  /// What [each] gives for the record in [value], which is in one of [boxes].
  _Typed _perBox(
    ValueId value,
    List<_RecordBox> boxes,
    _Typed Function(_Typed record, _RecordBox box) each,
  ) => boxes.isEmpty
      ? _unreachable()
      : _selectByTag(
          [for (final box in boxes) (box.tag, box)],
          () => _define(ClassTag(value)),
          (box, _, _) => each(_fieldsIn(value, box), box),
        );

  /// Tags of one layout can be apart. Join their paths after the last test
  /// so all jumps to the code that reads those words go forward.
  Never _byLayout(
    ValueId tag,
    List<(int, _RecordBox)> layouts,
    _Typed Function(_RecordBox box) each,
  ) {
    final paths = <_RecordBox, _Paths>{};
    _normal(
      () => _selectByTag(layouts, () => tag, (box, _, _) {
        (paths[box] ??= []).add((_current, const []));
        throw const _Abrupt();
      }),
    );
    for (final entry in paths.entries) {
      _joinPaths(const [], entry.value);
      _normal(() => _exit(each(entry.key)));
    }
    throw const _Abrupt();
  }

  /// Whether the general word [value] is a record of [type]. Where all
  /// constructions agree, the tag can tell this even for reference fields.
  ValueId _isBoxed(ValueId value, RecordType type) => _deferFor(
    [type],
    (types) => Declaration(
      library: 'dartc:types',
      name: 'record is ${types.single.key}',
    ),
    [.of(_Value.managed, value)],
    _Value.boolean,
    (f, words, types) =>
        f._isInBox(words.single.word, types.single as RecordType),
  ).word;

  _Typed _isInBox(ValueId value, RecordType type) {
    final kind = _declared(type) as _Record;
    final accepted = [if (type.isNullable) _tags.none];
    final asked = <_RecordBox>[];
    for (final box in sources._boxesOf(kind)) {
      final made = sources._madeAs(box);
      final known = type.isOpen ? null : sources._onlyType(made, false);
      if (known != null) {
        if (model.isSubtypeOf(known, type)) accepted.add(box.tag);
      } else if (_recordFits(made, type)) {
        accepted.add(box.tag);
      } else {
        asked.add(box);
      }
    }
    final tag = _define(ValueTag(value, _tags));
    _onTag(tag, [for (final box in asked) box.tag], () {
      _exit(
        _perBox(value, asked, (record, _) => _boolean(_hasType(record, type))),
      );
    });
    return accepted.isEmpty ? _flag(false) : _boolean(_isAmong(tag, accepted));
  }

  /// Whether [left] and [right] are equal, of which one is the [record] of
  /// [kind] and the other a general value, mostly such a record too.
  ValueId _withBoxed(_Typed left, _Typed right, _Typed record, _Record kind) {
    final own = sources._makeBox(kind), isLeft = identical(record, left);
    final general = isLeft ? right.word : left.word;
    final tag = _define(ValueTag(general, _tags));
    return _choose(
      _define(WordEquals(tag, _tagNumber(own.tag))),
      () {
        final held = _fieldsIn(general, own);
        return _boolean(
          isLeft
              ? _sameFields(record, held, _equality)
              : _sameFields(held, record, _equality),
        );
      },
      // Unlike tags can still compare equal. Share the boxing and dispatch
      // for the uncommon case, keeping the receiver of operator == on the left.
      () => _defer(
        Declaration(
          library: 'dartc:members',
          name: isLeft ? '${own.kind.key} == any' : 'any == ${own.kind.key}',
        ),
        [.of(_Value.managed, general), _as(record, own.kind)],
        _Value.boolean,
        (f, args) {
          // A different tag needs a box only for another representation of
          // this shape, or for a receiver that defines its own equality.
          final boxes = f.sources._madeBoxes;
          if ((isLeft || f._comparing.isEmpty) &&
              !boxes.any((b) => b != own && b.kind.shape == own.kind.shape)) {
            return f._flag(false);
          }
          final other = args.first.word;
          final object = f._packedRecord(own, args.last).word;
          return f._boolean(
            f._generalCall(
              _equalsGeneral,
              isLeft ? [object, other] : [other, object],
            ),
          );
        },
      ),
    ).word;
  }
}

extension on LibraryMir {
  /// The box that a value of [kind] gets.
  _RecordBox _boxOf(_Record kind) {
    final held = _Record(kind.positional, kind.names, [
      for (final f in kind.fields)
        f == _Value.integer || f == _Value.floating ? f : _Value.managed,
    ]);
    return _boxes[held.key] ??= _RecordBox(
      held,
      _traced((
        strong: [
          for (final (i, f) in held.fields.indexed)
            if (f == _Value.managed) i,
        ],
        weak: null,
      ), name: held.key),
    );
  }

  _SoleBox _soleBox(_RecordBox own, _Record kind) {
    final op = _SoleBox(own, kind);
    _soleBoxes[op] = (own, kind);
    return op;
  }

  _RecordBox _makeBox(_Record kind) => _boxOf(kind)..add(kind);

  /// A later construction can change this answer without adding a box.
  _Record _madeAs(_RecordBox box) =>
      _ask(() => [box.made!], .boxes, box.kind.shape).single;

  /// All boxes that the program makes, in the order of their tags.
  List<_RecordBox> get _madeBoxes => _ask(
    () => _byTag([
      for (final box in _boxes.values)
        if (box.made != null) box,
    ]),
    .boxes,
  );

  /// The boxes that can have a record of [kind].
  List<_RecordBox> _boxesOf(_Record kind) => _ask(
    () => _byTag([
      for (final box in _boxes.values)
        if (box.kind.shape == kind.shape && box.holds(kind)) box,
    ]),
    .boxes,
    kind.shape,
  );

  static List<_RecordBox> _byTag(List<_RecordBox> boxes) =>
      boxes..sort((a, b) => a.tag.compareTo(b.tag));
}

/// Operations on the boxes that a single dispatch can see.
extension on List<_RecordBox> {
  /// The library can share one implementation if two bits per field fit.
  bool get _sharesRecords =>
      length > _few && every((box) => box.kind.fields.length <= 32);

  /// Hashing and comparisons of two records with the same tag only depend
  /// on how the fields are stored. Even distant tags can use the same code.
  List<(int, _RecordBox)> get _layoutsByTag {
    final layouts = <int, _RecordBox>{};
    return [
      for (final box in this)
        (
          box.tag,
          box.kind.fields.length > 32 ? box : layouts[box.kinds] ??= box,
        ),
    ];
  }

  /// All representations of each shape that the program makes.
  Iterable<List<_RecordBox>> get _byShape {
    final shapes = <String, List<_RecordBox>>{};
    for (final box in this) {
      (shapes[box.kind.shape] ??= []).add(box);
    }
    return shapes.values;
  }

  /// The tag of each box and all boxes of its shape.
  List<(int, List<_RecordBox>)> get _shapesByTag => [
    for (final own in _byShape)
      for (final box in own) (box.tag, own),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
}

extension on List<(int, _RecordBox)> {
  bool get _hasSeveralLayouts => any((entry) => entry.$2 != first.$2);
}
