part of '../dartc_frontend.dart';

/// An object for records of one shape, whose tag tells the [kind] of each
/// field. An int or a double that a static type tells is a field as it is. Any
/// other field has a general word.
///
/// So records of one shape can be in unlike boxes: `('a', 1)` in one with an
/// int, and in one with two general words where it was made as an
/// `(Object, Object)`. They are equal and have the same types.
final class _RecordBox(final _Record kind, final int tag) {
  /// Whether the program makes any.
  bool isMade = false;

  /// The numbers that each field with a general word can have.
  final List<_Numbers> _general = [
    for (final _ in kind.fields) const _Numbers(),
  ];

  /// Two bits for the kind of each field, from the lowest on.
  int get kinds => kind.fields.reversed.fold(
    0,
    (bits, field) =>
        bits << 2 |
        switch (field) {
          _Value.integer => 2,
          _Value.floating => 3,
          _ => 1,
        },
  );

  /// Whether a record of the kind [other], of the same shape, can be in one.
  bool holds(_Record other) {
    if (!isMade) return false;
    for (final (i, own) in kind.fields.indexed) {
      final wanted = other.fields[i];
      final fits = switch ((own, wanted)) {
        (_Value.managed, _Value.integer) => _general[i].integer,
        (_Value.managed, _Value.floating) => _general[i].floating,
        (_Value.managed, _) => true,
        (_Value.integer, _) => _isNumber(wanted, integer: true),
        (_, _) => _isNumber(wanted, integer: false),
      };
      if (!fits) return false;
    }
    return true;
  }

  /// Whether a value of [kind] can be an int, or else a double. Each kind that
  /// cannot has to be named here.
  static bool _isNumber(_Kind kind, {required bool integer}) => switch (kind) {
    _Value.integer => integer,
    _Value.floating => !integer,
    _Numbers() => integer ? kind.integer : kind.floating,
    _Value.boolean ||
    _Value.optionalBoolean ||
    _Value.string ||
    _Value.optionalString ||
    _Value.nullValue ||
    _Instances() ||
    _Functions() ||
    _Record() => false,
    _ => true,
  };

  /// The program puts a record of the kind [made] in one.
  void add(_Record made) {
    isMade = true;
    for (final (i, field) in made.fields.indexed) {
      _general[i] = _general[i].union(
        field == _Value.managed
            ? const _Numbers(integer: true, floating: true)
            : _numbers(field) ?? const _Numbers(),
      );
    }
  }
}

/// One if a record of [kind] can only be in the box [own]. That is known when
/// the program makes no more of them, as the tags get their numbers. Until then
/// nothing may fold this. Zero leads to code for every box.
final class _SoleBox(final _RecordBox own, final _Record kind)
    extends IntLiteral {
  this : super(0);
}

/// Records as general words.
extension on _Builder {
  /// A record as an object.
  _Typed _box(_Typed value) {
    final box = sources._makeBox(value.kind as _Record);
    final record = _as(value, box.kind), fields = box.kind.fields;
    final object = _define(
      NewInstance(box.tag, fields.length, storage: .unlessEscaping),
    );
    for (final (i, field) in fields.indexed) {
      final word = _fieldOf(record, i).word;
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

  /// The record in [value], which the static types know as one of [kind]. It is
  /// mostly in the box that such a record gets.
  _Typed _unbox(ValueId value, _Record kind) {
    final own = sources._boxOf(kind);
    return _choose(
      _define(
        IntOr(
          _define(_SoleBox(own, kind)),
          _define(WordEquals(_define(ClassTag(value)), _tagNumber(own.tag))),
        ),
      ),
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

  /// Whether the general word [value] is a record of [type].
  ValueId _isBoxed(ValueId value, RecordType type) {
    final kind = _declared(type) as _Record, own = sources._boxOf(kind);
    final tag = _define(ValueTag(value, _tags));
    ValueId present() => _choose(
      _define(WordEquals(tag, _tagNumber(own.tag))),
      () => _boolean(_hasType(_fieldsIn(value, own), type)),
      () => _choose(
        _define(_isZero(_define(_SoleBox(own, kind)))),
        () => _deferFor(
          [type],
          (types) => Declaration(
            library: 'dartc:types',
            name: 'record is ${types.single.key}',
          ),
          [.of(_Value.managed, value)],
          _Value.boolean,
          (f, words, types) =>
              f._isInOther(words.single.word, own, types.single),
        ),
        () => _flag(false),
      ),
    ).word;
    return model.isNullable(type)
        ? _choose(
            _define(IsNull(value)),
            () => _flag(true),
            () => _boolean(present()),
          ).word
        : present();
  }

  /// Whether [value] is a record of [type] in another box than [own].
  _Typed _isInOther(ValueId value, _RecordBox own, DartType type) {
    final boxes = [
      for (final box in sources._boxesOf(own.kind))
        if (box != own) box,
    ];
    final tag = _define(ValueTag(value, _tags));
    _onTag(tag, [for (final box in boxes) box.tag], () {
      _exit(
        _perBox(value, boxes, (record, _) => _boolean(_hasType(record, type))),
      );
    });
    return _flag(false);
  }

  /// Whether [left] and [right] are equal, of which one is the [record] of
  /// [kind] and the other a general value, mostly such a record too.
  ValueId _withBoxed(_Typed left, _Typed right, _Typed record, _Record kind) {
    final own = sources._boxOf(kind), isLeft = identical(record, left);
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
      () => _boolean(
        _generalCall(_equalsGeneral, [
          _toGeneral(left).word,
          _toGeneral(right).word,
        ]),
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
      )),
    );
  }

  _RecordBox _makeBox(_Record kind) => _boxOf(kind)..add(kind);

  /// All boxes that the program makes.
  List<_RecordBox> get _madeBoxes => _ask(
    () => [
      for (final box in _boxes.values)
        if (box.isMade) box,
    ],
  );

  /// The tag of each box, with the boxes that one arm is for: those of its
  /// shape if [byShape], and else only this one.
  List<(int, List<_RecordBox>)> _boxesByTag({required bool byShape}) {
    final shapes = <String, List<_RecordBox>>{};
    for (final box in _madeBoxes) {
      (shapes[box.kind.shape] ??= []).add(box);
    }
    return [
      for (final own in shapes.values)
        for (final box in own) (box.tag, byShape ? own : [box]),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
  }

  /// The boxes that can have a record of [kind].
  List<_RecordBox> _boxesOf(_Record kind) => _ask(
    () => [
      for (final box in _boxes.values)
        if (box.kind.shape == kind.shape && box.holds(kind)) box,
    ],
  );
}
