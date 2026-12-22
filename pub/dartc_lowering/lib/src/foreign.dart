part of '../dartc_lowering.dart';

/// A C string starts at the first UTF-8 byte and ends at a trailing NUL.
/// A Dart string starts at its length and can include zero bytes.
typedef StringData = ({String text, bool cString});

AccessWidth _width(int bytes) => switch (bytes) {
  1 => .byte,
  2 => .half,
  4 => .word32,
  8 => .word,
  _ => throw StateError('Not a scalar width: $bytes'),
};

extension on _Lowering {
  /// At most n earlier areas can be in use. With one live address, either
  /// the first slot or its neighbour is free. For more, give each slot a
  /// private mark after its data. This keeps both code and space linear.
  WordOp _cells(int count, List<ValueId> live) {
    final bytes = count == 0 ? 8 : 8 * count;
    if (live.isEmpty) return StackSpace(bytes);
    if (live.length == 1) {
      final first = _add(StackSpace(2 * bytes));
      final held = _add(EqualI64(live.single, first));
      return SelectI64(held, _offset(first, bytes), first);
    }
    final stride = bytes + 8;
    final base = _add(StackSpace(stride * (live.length + 1)));
    final last = _number(stride * live.length);
    final spare = _add(AddI64(base, last));
    final zero = _number(0), one = _number(1);
    for (var i = 0; i < live.length; ++i) {
      _add(StoreWord(base, zero, .word, i * stride + bytes));
    }
    // A phi may carry a pointer from a different site. Only addresses of
    // our own slots lie inside this range. Direct other marks to the spare
    // slot, whose mark is never read.
    for (final old in live) {
      final inside = _add(UnsignedLessI64(_add(SubI64(old, base)), last));
      final slot = _add(SelectI64(inside, old, spare));
      _add(StoreWord(slot, one, .word, bytes));
    }
    // If all the first n slots are marked, none can also hold the spare.
    var free = spare;
    for (var i = live.length - 1; i > 0; --i) {
      final used = _add(LoadWord(base, .word, i * stride + bytes));
      free = _add(SelectI64(used, free, _offset(base, i * stride)));
    }
    return SelectI64(_add(LoadWord(base, .word, bytes)), free, base);
  }

  /// Compare the still-live owner before any
  /// context read. Darwin leaves comparison of unequal handles to POSIX.
  Null _checkOwner() {
    final stop = _label(), enter = _label();
    final thread = _add(callbackThread.identity);
    final owner = _add(LoadWord(_add(DataAddress(callbackState)), .word));
    var same = _add(EqualI64(thread, owner));
    if (!callbackThread.linux) {
      final compare = _label();
      _split(Branch(same, Edge(enter), Edge(compare)), compare, const []);
      final check = _add(CallDirect(sameThread, [thread, owner]));
      same = _add(ZeroExtendI32(check));
    }
    _split(
      Branch(same, Edge(enter), Edge(stop)),
      stop,
      const [],
      cold: !callbackThread.linux,
    );
    _split(
      Return(_add(CallDirect(abortProcess, []))),
      enter,
      const [],
      cold: true,
    );
    return null;
  }

  WordOp _view(ValueId base, int offset) =>
      offset == 0 ? CopyI64(base) : AddI64(base, _number(offset));

  // Reduction modulo 2^n commutes with these operations. A C caller
  // that observes n bits cannot distinguish different high bits of an
  // argument at least that wide. Comparisons and shift counts can.
  bool _lowResult(ForeignStorage result) {
    if (!_integer(result) || result.bytes == 8) return false;
    final block = function.blocks.singleOrNull;
    return block != null &&
        block.end is Return &&
        block.definitions.every(
          (d) => switch (d.$2) {
            IntLiteral() ||
            IntAdd() ||
            IntSubtract() ||
            IntMultiply() ||
            IntAnd() => true,
            _ => false,
          },
        );
  }

  bool _integer(ForeignStorage type) =>
      type.format == .signed || type.format == .unsigned;

  /// Reconstruct the incoming C values. Aggregate parameters are private
  /// copies, even when the ABI lets the caller supply their storage.
  void _receive(ForeignPrototype abi) {
    final params = <ValueId>[];
    ValueId lane() {
      final value = _fresh();
      params.add(value);
      return value;
    }

    final result = abi.result.storage;
    late final low = _lowResult(result);
    ValueId? stack;
    for (final (i, p) in abi.arguments.indexed) {
      final id = function.parameters[i];
      final type = p.storage;
      final rawWord =
          type.bytes == 8 ||
          _integer(type) && type.bytes >= result.bytes && low;
      if (p.stack case final at?) {
        final area = stack ??= _add(StackArguments());
        if (p.indirect) {
          _definitions.add((id, LoadWord(area, .word, at)));
        } else if (type.format == .aggregate) {
          _definitions.add((id, _view(area, at)));
        } else {
          final load = LoadWord(area, _width(type.bytes), at);
          _definitions.add((id, rawWord ? load : _fromC(_add(load), type)));
        }
      } else if (p.indirect || type.format != .aggregate) {
        if (p.indirect || rawWord) {
          params.add(id);
        } else {
          _definitions.add((id, _fromC(lane(), type)));
        }
      } else if (p.stride == 8 && _independent(id)) {
        _lanes[id] = [for (final _ in p.banks) lane()];
      } else {
        _definitions.add((id, StackSpace(type.bytes)));
        for (var n = 0; n < p.banks.length; n++) {
          _add(StoreWord(id, lane(), _width(p.stride), n * p.stride));
        }
      }
    }
    if (abi.result.indirect) _resultArea = lane();
    _segmentParameters = params;
  }

  /// A private parameter needs no address when every access reads or
  /// replaces a complete register. Overlapping views and joins use memory.
  bool _independent(ValueId id) {
    final block = function.blocks.singleOrNull;
    if (block == null || block.end is! Return) return false;
    if (block.end.inputs.contains(id) && entry!.prototype!.result.indirect) {
      return false;
    }
    for (final (_, op) in block.definitions) {
      if (!op.inputs.contains(id)) continue;
      switch (op) {
        case ForeignRead(:final base, :final offset, :final storage) ||
                ForeignWrite(:final base, :final offset, :final storage)
            when base == id &&
                offset % 8 == 0 &&
                storage.bytes == 8 &&
                storage.format != .aggregate:
          break;
        default:
          return false;
      }
    }
    return true;
  }

  Return _send(ForeignValue result, Return end) {
    final type = result.storage;
    if (type.format == .none) return Return(_number(0));
    if (type.format != .aggregate) return Return(_toC(end.value, type));
    if (result.indirect) {
      _copyNative(_resultArea!, 0, end.value, type.bytes);
      return Return(_resultArea!);
    }
    final values = _lanes[end.value] ?? _parts(end.value, result);
    return Return(values.first, values.sublist(1));
  }

  /// Aggregate storage can be a view within another object. Never read
  /// padding beyond its end, even for an odd-sized packed structure.
  List<ValueId> _parts(ValueId base, ForeignValue p) => [
    for (var i = 0; i < p.banks.length; i++)
      _part(base, i * p.stride, p.storage.bytes - i * p.stride, p.stride),
  ];

  ValueId _part(ValueId base, int offset, int remaining, int stride) {
    if (remaining >= stride) {
      return _add(LoadWord(base, _width(stride), offset));
    }
    final width = AccessWidth.values.lastWhere((w) => w.bytes <= remaining);
    final low = _add(LoadWord(base, width, offset));
    if (remaining == width.bytes) return low;
    final high = _part(
      base,
      offset + width.bytes,
      remaining - width.bytes,
      stride,
    );
    return _add(OrI64(low, _add(ShiftLeftI64(high, _number(width.bytes * 8)))));
  }

  void _copyNative(ValueId dest, int at, ValueId source, int bytes) {
    var n = 0;
    for (final width in AccessWidth.values.reversed) {
      while (n + width.bytes <= bytes) {
        final word = _add(LoadWord(source, width, n));
        _add(StoreWord(dest, word, width, at + n));
        n += width.bytes;
      }
    }
  }

  WordOp _fromC(ValueId word, ForeignStorage type) {
    final bytes = type.bytes;
    if (bytes == 8) return CopyI64(word);
    if (type.format == .floating) return ConvertFloat(word, narrow: false);
    if (type.format == .signed) {
      if (bytes == 4) return SignExtendI32(word);
      final bits = 64 - 8 * bytes;
      final shifted = _add(ShiftLeftI64(word, _number(bits)));
      return ShiftRightI64(shifted, bits, signed: true);
    }
    if (bytes == 4) return ZeroExtendI32(word);
    return AndI64(word, _number((1 << (bytes * 8)) - 1));
  }

  ValueId _toC(ValueId word, ForeignStorage type) {
    if (type.format == .floating && type.bytes == 4) {
      return _add(ConvertFloat(word, narrow: true));
    }
    // Darwin requires the caller to extend sub-32-bit integers.
    return type.bytes < 4 ? _add(_fromC(word, type)) : word;
  }

  DataAddress _stringAddress(String text, {bool cString = false}) =>
      DataAddress(literal!((text: text, cString: cString)));

  WordOp? _foreign(ValueId id, ForeignOp op) {
    switch (op) {
      case ForeignSlot(:final symbol):
        return DataAddress(symbol);
      case ForeignName(:final text):
        return _stringAddress(text, cString: true);
      case ForeignRead(:final base, :final offset, :final storage):
        if (_lanes[base] case final words?) return CopyI64(words[offset ~/ 8]);
        if (storage.format == .aggregate) return _view(base, offset);
        final load = LoadWord(base, _width(storage.bytes), offset);
        return storage.bytes == 8 || storage.format == .unsigned
            ? load
            : _fromC(_add(load), storage);
      case ForeignWrite(
        :final base,
        :final offset,
        :final storage,
        :final source,
      ):
        if (_lanes[base] case final words?) {
          words[offset ~/ 8] = source;
          return null;
        }
        final value = storage.format == .floating
            ? _toC(source, storage)
            : source;
        return StoreWord(base, value, _width(storage.bytes), offset);
      case ForeignCall():
        return _callForeign(id, op);
    }
  }

  WordOp? _callForeign(ValueId id, ForeignCall call) {
    final abi = call.prototype;
    final args = <ValueId>[];
    final stack = abi.stackBytes == 0
        ? null
        : _add(StackArguments(outgoing: abi.stackBytes));
    for (final (i, p) in abi.arguments.indexed) {
      var arg = call.arguments[i];
      if (p.indirect) {
        final dest = _add(StackSpace(p.storage.bytes));
        _copyNative(dest, 0, arg, p.storage.bytes);
        arg = dest;
      } else if (p.storage.format == .aggregate) {
        if (p.stack case final at?) {
          _copyNative(stack!, at, arg, p.storage.bytes);
        } else {
          args.addAll(_parts(arg, p));
        }
        continue;
      } else {
        arg = _toC(arg, p.storage);
      }
      if (p.stack case final at?) {
        _add(
          StoreWord(stack!, arg, _width(p.indirect ? 8 : p.storage.bytes), at),
        );
      } else {
        args.add(arg);
      }
    }
    final result = abi.result;
    final aggregate = result.storage.format == .aggregate;
    if (aggregate) {
      _definitions.add((id, StackSpace(result.storage.bytes)));
      if (result.indirect) args.add(id);
    }
    final op = CallAddress(call.address, args, abi: abi.registers);
    if (aggregate) {
      final first = _add(op);
      final lanes = [
        first,
        for (var i = 1; i < result.banks.length; i++)
          _add(ResultLane(first, i)),
      ];
      if (!result.indirect) {
        for (final (i, lane) in lanes.indexed) {
          _add(StoreWord(id, lane, _width(result.stride), i * result.stride));
        }
      }
      return null;
    }
    return result.storage.format == .none || result.storage.bytes == 8
        ? op
        : _fromC(_add(op), result.storage);
  }
}
