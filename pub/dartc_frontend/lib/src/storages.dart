part of '../dartc_frontend.dart';

/// The slots of `primitives.dart` for values of one type. A slot has a word
/// for each lane of [held].
final class _Storage(
  final InterfaceType type,
  final _Kind item,
  final _Kind held,
) implements _Kind {
  static _Storage? of(InterfaceType type, _Kind? item) => switch (item) {
    final item? => switch (_heldAs(item)) {
      final held? => _Storage(type, item, held),
      null => null,
    },
    null => null,
  };

  /// The collector may take any word of traced storage for a reference. So a
  /// record with both kinds of lanes keeps each field as a general word, or is
  /// one object if it can be null.
  static _Kind? _heldAs(_Kind item) {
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

  _Elements get elements => traced
      ? .references
      : held == _Value.boolean
      ? .bytes
      : .words;

  @override
  List<Lane> get lanes => const [.pointer];

  @override
  late final String key = 'Storage<${_typeKey(type.typeArguments.single)}>';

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

  /// Storage of [length] elements, each zero, false or null.
  ValueId _newStorage(_Elements elements, ValueId length) =>
      _define(switch (elements) {
        .references => NewArray(sources._references, length, reference: true),
        .words => NewArray(sources._words, length, reference: false),
        .bytes => NewByteList(
          sources._byteList,
          length,
          storage: .unlessEscaping,
        ),
      });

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
      // A header without a tag, since nothing asks for it, and no elements.
      final symbol = sources._constants.add(0, [_bits(0), _bits(0)]);
      return .of(kind, _define(ConstantReference(symbol)));
    }
    final length = _as(args.single, _Value.integer).word;
    return .of(kind, _newStorage(kind.elements, _wordsOf(kind, length)));
  }

  ValueId _slotCount(_Storage kind, ValueId storage) {
    final bytes = kind.elements == .words ? 8 : 1;
    final count = _define(ElementCount(storage, bytes: bytes));
    final width = kind.held.lanes.length;
    return width == 1 ? count : _define(IntQuotient(count, _literal(width)));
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
    kind.type.typeArguments.single,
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
      case 'isUnset':
        final first = _readWord(kind.elements, self, _wordsOf(kind, word(0)));
        return _boolean(_define(IsNull(first)));
      case 'copy':
        final from = _as(args[1], kind).word;
        _copySlots(kind, self, word(0), from, word(2), word(3));
      case 'clear':
        final start = word(0);
        _clearSlots(kind, self, start, _define(IntSubtract(word(1), start)));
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

  /// Only a reference keeps something alive. No slot that a list gives up is
  /// read before it is written again.
  void _clearSlots(
    _Storage kind,
    ValueId storage,
    ValueId start,
    ValueId count,
  ) {
    if (kind.elements == .bytes) {
      final end = _define(IntAdd(start, count));
      return _fill(_bytesOf(storage), start, end, _literal(0));
    }
    _define(
      ClearElements(storage, _wordsOf(kind, start), _wordsOf(kind, count)),
    );
  }

  _Span _bytesOf(ValueId storage) =>
      (owner: storage, address: _define(PayloadOf(storage)));

  /// The values of [value] as [to] keeps them. Storage for a subtype can keep
  /// them in another way, and then this is a copy.
  _Typed _asStorage(_Typed value, _Storage from, _Storage to) {
    if (from.held == to.held || from.traced && to.traced) return value.as(to);
    final count = _slotCount(from, value.word);
    final copy = _newStorage(to.elements, _wordsOf(to, count));
    _eachIndex(
      count,
      (i) => _writeSlot(to, copy, i, _readSlot(from, value.word, i)),
    );
    return .of(to, copy);
  }
}
