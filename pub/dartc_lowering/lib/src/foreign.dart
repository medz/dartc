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
  /// Darwin leaves the comparison of unequal handles to POSIX.
  Null _checkOwner() {
    final stop = _label(), enter = _label();
    final thread = _add(callbackThread.identity);
    final owner = _add(LoadWord(_add(DataAddress(callbackOwner)), .word));
    var same = _add(EqualI64(thread, owner));
    if (!callbackThread.isWord) {
      final compare = _label();
      _split(Branch(same, Edge(enter), Edge(compare)), compare, const []);
      final check = _add(CallDirect(sameThread, [thread, owner]));
      same = _add(ZeroExtendI32(check));
    }
    _split(
      Branch(same, Edge(enter), Edge(stop)),
      stop,
      const [],
      cold: !callbackThread.isWord,
    );
    _add(CallDirect(abortProcess, []));
    _split(Jump(Edge(stop)), enter, const [], cold: true);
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
      } else {
        _definitions.add((id, StackSpace(type.bytes)));
        for (var n = 0; n < p.banks.length; n++) {
          _add(StoreWord(id, lane(), _width(p.stride), n * p.stride));
        }
      }
    }
    if (abi.result.indirect) _resultArea = lane();
    if (abi.context) params.add(function.parameters.last);
    _segmentParameters = params;
  }

  Return _send(ForeignValue result, Return end) {
    final type = result.storage;
    if (type.format == .none) return Return(_number(0));
    if (type.format != .aggregate) return Return(_toC(end.value, type));
    if (result.indirect) {
      _copyNative(_resultArea!, 0, end.value, type.bytes);
      return Return(_resultArea!);
    }
    final values = _parts(end.value, result);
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
    final parts = [
      for (final (width, n) in _pieces(bytes))
        (width, n, _add(LoadWord(source, width, n))),
    ];
    for (final (width, n, word) in parts) {
      _add(StoreWord(dest, word, width, at + n));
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

  DataAddress _stringAddress(String text) =>
      DataAddress(literal!((text: text, cString: false)));

  WordOp? _foreign(ValueId id, ForeignOp op) {
    switch (op) {
      case ForeignSlot(:final symbol):
        return DataAddress(symbol);
      case TextBytes(:final text):
        return DataAddress(literal!((text: text, cString: true)));
      case ForeignRead(:final base, :final offset, :final storage):
        if (storage.format == .aggregate) return _view(base, offset);
        final load = LoadWord(base, _width(storage.bytes), offset);
        return storage.bytes == 8 || storage.format == .unsigned
            ? load
            : _fromC(_add(load), storage);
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
    final record = call.record;
    if (record != null) {
      _add(StoreWord(record, call.address, .word, 8 * (noted - 1)));
    }
    final op = CallAddress(
      record ?? call.address,
      args,
      abi: abi.registers,
      variadic: abi.variadic,
      through: record == null ? null : enterC,
      collects: record != null,
    );
    void resume() {
      if (record == null) return;
      final before = _add(LoadWord(record, .word));
      _add(StoreWord(_add(DataAddress(suspendedFrames)), before, .word));
    }

    if (aggregate) {
      final first = _add(op);
      final lanes = [
        first,
        for (var i = 1; i < result.banks.length; i++)
          _add(ResultLane(first, i)),
      ];
      resume();
      if (!result.indirect) {
        for (final (i, lane) in lanes.indexed) {
          _add(StoreWord(id, lane, _width(result.stride), i * result.stride));
        }
      }
      return null;
    }
    final whole = result.storage.format == .none || result.storage.bytes == 8;
    final returned = whole ? id : _fresh();
    _definitions.add((returned, op));
    resume();
    return whole ? null : _fromC(returned, result.storage);
  }
}
