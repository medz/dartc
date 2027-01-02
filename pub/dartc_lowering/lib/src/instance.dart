part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _instance(ValueId id, InstanceOp op) => switch (op) {
    NewInstance() => _newInstance(id, op),
    NewChain() => _chain(id, op),
    ConstantReference(:final symbol) => DataAddress(symbol),
    KeepAlive(:final value) => RetainReference(value),
    IdentityHash(:final receiver) => identityHash(
      receiver,
      _add,
      moves: hasHeap,
    ),
    CloneInstance(:final receiver) => CallDirect(
      cloneObject,
      [receiver],
      signature: const CallSignature(references: {0}, returnsReference: true),
      collects: true,
    ),
    ClassTag(:final receiver) => _readTag(id, receiver),
    ReadField(:final receiver, :final field, :final reference) => _load(
      receiver,
      heapFormat.offsetOf(field),
      reference,
    ),
    WriteField() => _writeField(id, op),
  };

  Null _writeField(ValueId id, WriteField op) {
    final WriteField(:receiver, :field, :value, :reference) = op;
    final offset = heapFormat.offsetOf(field);
    final store = _storeHalf(receiver, value, offset, isUpper: op.isUpper);
    _definitions.add((id, store));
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
      final bytes = heapFormat.allocationSize(fields);
      if (_frames == null) return _allocate(id, tag!, bytes);
      _definitions.add((id, _space(bytes)));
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

  /// Whether a call makes the object [id], which takes a third of the room and a
  /// few instructions more. That is where the program seldom comes, or calls
  /// something anyway, but not again and again.
  bool _isMadeByCall(ValueId id) {
    if (_ahead.renewed[id] != null) return false;
    if (_coldSource) return true;
    return !_callsItself &&
        _dominators.around(_sourceBlock).isEmpty &&
        function.blockTable[_sourceBlock]!.definitions.any(
          (d) => d.$2.effects.calls,
        );
  }

  Null _allocate(ValueId id, int tag, int bytes) {
    final share = _shares[id];
    if (share == null || share.offset == 0) {
      final size = _number(share?.bytes ?? bytes);
      if (_isMadeByCall(id)) {
        _definitions.add((id, _storage(allocateObject, _number(tag), size)));
      } else {
        _reserve(id, tag, size);
        if (share == null) return;
      }
      _allocation = null;
    } else {
      _definitions.add((id, ObjectAddress(share.first, _number(share.offset))));
      _add(StoreWord(id, _number(tag), .word));
      _covered.add(id);
    }
  }
}
