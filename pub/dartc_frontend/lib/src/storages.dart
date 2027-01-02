part of '../dartc_frontend.dart';

/// The slots of `primitives.dart` for values of one type. A slot has a word
/// for each lane of [held].
final class _Storage(final _Kind item, final _Kind held) implements _Kind {
  static _Storage? of(_Kind? item) => switch (item) {
    final item? => switch (_heldAs(item)) {
      final held? => _Storage(item, held),
      null => null,
    },
    null => null,
  };

  /// The collector may take any word of traced storage for a reference. So a
  /// record with both kinds of lanes keeps each field as a general word, or is
  /// one object if it can be null.
  static _Kind? _heldAs(_Kind item) {
    if (item is _Pointer) return item;
    if (item is! _Record) return _representable(item) ? item : null;
    final fields = [for (final f in item.fields) ?_heldAs(f)];
    if (fields.length != item.fields.length) return null;
    final held = _Record(
      item.positional,
      item.names,
      fields,
      nullable: item.nullable,
    );
    final traced = held.lanes.where((lane) => lane.traced).length;
    if (traced == 0 || traced == held.lanes.length) return held;
    return item.nullable ? _Value.managed : held.general;
  }

  bool get traced => held.lanes.first.traced;

  /// Whether a slot is null before it is written, which the words then say.
  /// The collector reads a slot that holds a reference at any time.
  bool get cleared =>
      traced ||
      switch (held) {
        _Value.optionalBoolean => true,
        _Numbers(:final none) => none,
        _Record(:final nullable) => nullable,
        _ => false,
      };

  _Elements get elements => traced
      ? .references
      : held == _Value.boolean
      ? .bytes
      : .words;

  @override
  List<Lane> get lanes => const [.pointer];

  @override
  late final String key = 'Storage<${item.key}>';

  @override
  bool operator ==(Object other) => other is _Storage && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// How a storage holds its words. The collector may take any word of traced
/// storage for a reference, so raw scalars stay out of it.
enum _Elements() {
  references,
  words,
  bytes,
}

extension on _Builder {
  /// Runs [body] for each index below [count]. No variable changes in it.
  void _eachIndex(ValueId count, void Function(ValueId) body) {
    final head = _block(1), step = _block(), done = _block();
    final i = head.parameters.single;
    _current.end = Jump(Edge(head.id, [_literal(0)]));
    _current = head;
    head.end = Branch(_define(IntLess(i, count)), Edge(step.id), Edge(done.id));
    _current = step;
    body(i);
    _current.end = Jump(Edge(head.id, [_define(IntAdd(i, _literal(1)))]));
    _current = done;
  }

  /// Storage of [slots] slots, each null if [kind] can be.
  /// If [copied], all slots are written before anything reads one.
  ValueId _newStorage(_Storage kind, ValueId slots, {bool copied = false}) {
    final length = _wordsOf(kind, slots), cleared = kind.cleared && !copied;
    return _define(switch (kind.elements) {
      .references => NewArray(
        sources._references,
        length,
        reference: true,
        cleared: cleared,
      ),
      .words => NewArray(
        sources._words,
        length,
        reference: false,
        cleared: cleared,
      ),
      .bytes => NewByteList(
        sources._byteList,
        length,
        storage: .unlessEscaping,
        cleared: cleared,
      ),
    });
  }

  /// References beyond the [used] slots are null at once, as the collector
  /// reads them.
  ValueId _growStorage(
    _Storage kind,
    ValueId storage,
    ValueId slots,
    ValueId used,
    ValueId releases,
  ) {
    final length = _wordsOf(kind, slots), kept = _wordsOf(kind, used);
    final (tag, bytes) = switch (kind.elements) {
      .references => (sources._references, null),
      .words => (sources._words, 8),
      .bytes => (sources._byteList, 1),
    };
    final grown = _define(
      GrowArray(storage, length, kept, releases, classTag: tag, bytes: bytes),
    );
    if (kind.cleared && !kind.traced) {
      _clearSlots(kind, grown, used, _define(IntSubtract(slots, used)));
    }
    return grown;
  }

  ValueId _readWord(_Elements elements, ValueId storage, ValueId index) =>
      _define(
        elements == .bytes
            ? ReadByte(storage, index)
            : ReadElement(storage, index, reference: elements == .references),
      );

  void _writeWord(
    _Elements elements,
    ValueId storage,
    ValueId index,
    ValueId v,
  ) => _define(
    elements == .bytes
        ? WriteByte(storage, index, v)
        : WriteElement(storage, index, v, reference: elements == .references),
  );

  /// The number of words that [slots] slots take, or where one starts.
  ValueId _wordsOf(_Storage kind, ValueId slots) {
    final width = kind.held.lanes.length;
    return width == 1 ? slots : _define(IntMultiply(slots, _literal(width)));
  }

  _Typed _createStorage(_Storage kind, String? name, List<_Typed> args) {
    if (name == 'empty') {
      return .of(kind, _define(ConstantReference(sources._emptyStorage)));
    }
    if (name == 'of') {
      final from = _as(args.first, kind).word;
      final [start, count] = [
        for (final a in args.skip(1)) _as(a, _Value.integer).word,
      ];
      final slots = _newStorage(kind, count, copied: true);
      _copySlots(kind, slots, _literal(0), from, start, count);
      return .of(kind, slots);
    }
    final length = _as(args.single, _Value.integer).word;
    return .of(kind, _newStorage(kind, length));
  }

  /// A storage of the [values] alone. Nothing can run between the time when it
  /// is made and when all are in it, so it does not have to be cleared.
  _Typed _storageOf(_Storage kind, List<_Typed> values) {
    if (values.isEmpty) return _createStorage(kind, 'empty', const []);
    final words = [
      for (final value in values)
        ..._as(_as(value, kind.item), kind.held).lanes,
    ];
    final storage = _newStorage(kind, _literal(values.length), copied: true);
    for (final (i, word) in words.indexed) {
      _writeWord(kind.elements, storage, _literal(i), word);
    }
    return .of(kind, storage);
  }

  ValueId _slotCount(_Storage kind, ValueId storage) {
    final word = kind.elements == .words ? 8 : 1;
    final width = kind.held.lanes.length;
    if (width & (width - 1) == 0) {
      return _define(ElementCount(storage, bytes: word * width));
    }
    final count = _define(ElementCount(storage, bytes: word));
    return _define(IntQuotient(count, _literal(width)));
  }

  _Typed _readSlot(_Storage kind, ValueId storage, ValueId index) {
    final first = _wordsOf(kind, index);
    final held = _Typed(kind.held, [
      for (final (i, _) in kind.held.lanes.indexed)
        _readWord(kind.elements, storage, _laneAt(first, i)),
    ]);
    return _as(held, kind.item);
  }

  void _writeSlot(_Storage kind, ValueId storage, ValueId index, _Typed value) {
    final words = _as(_as(value, kind.item), kind.held).lanes;
    final first = _wordsOf(kind, index);
    for (final (i, word) in words.indexed) {
      _writeWord(kind.elements, storage, _laneAt(first, i), word);
    }
  }

  ValueId _laneAt(ValueId word, int lane) =>
      lane == 0 ? word : _define(IntAdd(word, _literal(lane)));

  _Place _slotPlace(_Storage kind, ValueId storage, ValueId index) => _Place(
    model.dynamicType,
    () => _readSlot(kind, storage, index),
    (value) => _writeSlot(kind, storage, index, value),
  );

  _Typed _storageCall(
    _Storage kind,
    ValueId self,
    String name,
    List<_Typed> args,
  ) {
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    switch (name) {
      case 'grow':
        return .of(
          kind,
          _growStorage(
            kind,
            self,
            word(0),
            word(1),
            _as(args[2], _Value.boolean).word,
          ),
        );
      case 'copy':
        final from = _as(args[1], kind).word;
        _copySlots(kind, self, word(0), from, word(2), word(3));
      case 'clear':
        final start = word(0);
        _clearSlots(kind, self, start, _define(IntSubtract(word(1), start)));
      case 'release':
        _define(
          StaticCall(releaseStorage, [
            self,
          ], signature: const CallSignature(references: {0})),
        );
      default:
        throw const _OutsideSlice();
    }
    return _null;
  }

  void _copySlots(
    _Storage kind,
    ValueId to,
    ValueId at,
    ValueId from,
    ValueId start,
    ValueId count,
  ) {
    if (kind.elements == .bytes) {
      return _move(_bytesOf(to), at, _bytesOf(from), start, count);
    }
    _define(
      MoveElements(
        to,
        _wordsOf(kind, at),
        from,
        _wordsOf(kind, start),
        _wordsOf(kind, count),
        reference: kind.traced,
      ),
    );
  }

  /// What cannot be null keeps nothing alive and is written before it is read
  /// again.
  void _clearSlots(
    _Storage kind,
    ValueId storage,
    ValueId start,
    ValueId count,
  ) {
    if (!kind.cleared) return;
    _define(
      ClearElements(storage, _wordsOf(kind, start), _wordsOf(kind, count)),
    );
  }

  _Span _bytesOf(ValueId storage) =>
      (owner: storage, address: _define(PayloadOf(storage)));

  /// The values of [value] as [to] keeps them. Storage for a subtype can keep
  /// them in another way, and then this is a copy. A reference is the same word
  /// for every type, but the fields of a record can be in one object.
  _Typed _asStorage(_Typed value, _Storage from, _Storage to) {
    bool references(_Storage kind) => kind.traced && kind.held is! _Record;
    if (from.held == to.held || references(from) && references(to)) {
      return value.as(to);
    }
    return _defer(
      Declaration(library: 'dartc:types', name: '${from.key} as ${to.key}'),
      [value],
      to,
      (f, words) {
        final own = words.single.word, count = f._slotCount(from, own);
        final copy = f._newStorage(to, count);
        f._eachIndex(
          count,
          (i) => f._writeSlot(to, copy, i, f._readSlot(from, own, i)),
        );
        return .of(to, copy);
      },
    );
  }
}
