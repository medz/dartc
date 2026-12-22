part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _instance(ValueId id, InstanceOp op) => switch (op) {
    NewInstance() => _newInstance(id, op),
    NewChain() => _chain(id, op),
    ConstantReference(:final symbol) => DataAddress(symbol),
    KeepAlive(:final value) => RetainReference(value),
    IdentityHash(:final receiver) => identityHash(receiver, _add),
    ClassTag(:final receiver) => LoadWord(receiver, heapFormat.tagWidth),
    ReadField(:final receiver, :final field, :final reference) => _load(
      receiver,
      heapFormat.offsetOf(field),
      reference,
    ),
    WriteField() => _writeField(id, op),
  };

  Null _writeField(ValueId id, WriteField op) {
    final WriteField(:receiver, :field, :value, :reference) = op;
    _definitions.add((
      id,
      StoreWord(receiver, value, .word, heapFormat.offsetOf(field)),
    ));
    if (reference) _named(receiver, value);
  }

  /// [receiver] now names the object [value].
  void _named(ValueId receiver, ValueId value) {
    if (_frames == null &&
        !_inFrame.contains(receiver) &&
        _covered.add(receiver)) {
      _remember(receiver, value);
    }
  }

  Null _newInstance(ValueId id, NewInstance op) {
    final NewInstance(classTag: tag, :fields, :storage) = op;
    if (storage == .heap) {
      _unwritten[id] = {for (var i = 0; i < fields; i++) i};
      if (_frames == null) return _allocate(id, tag!, fields);
      _definitions.add((id, _space(heapFormat.allocationSize(fields))));
    } else {
      final traced = op.traced;
      _definitions.add((
        id,
        StackSpace(
          heapFormat.offsetOf(fields),
          traced: [for (final f in traced) heapFormat.offsetOf(f)],
        ),
      ));
      if (traced.isNotEmpty) {
        _unwritten[id] = {...traced};
        _inFrame.add(id);
      }
    }
    if (needsClassTags && tag != null) {
      _add(StoreWord(id, _number(tag), .word));
    }
    return null;
  }

  Null _allocate(ValueId id, int tag, int fields) {
    final share = _shares[id];
    if (share == null) {
      _reserve(id, tag, _number(heapFormat.allocationSize(fields)));
    } else if (share.offset == 0) {
      _reserve(id, tag, _number(share.bytes));
      _allocation = null;
    } else {
      _definitions.add((id, ObjectAddress(share.first, _number(share.offset))));
      _add(StoreWord(id, _number(tag), .word));
      _covered.add(id);
    }
  }
}
