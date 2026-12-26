part of '../dartc_frontend.dart';

/// Memory that the libraries reach through `primitives.dart`.
enum _MemoryType(final String name, final List<Lane> lanes) {
  /// The address of the first byte, the length and the object that holds
  /// them. Bytes outside the heap have no such object.
  bytes('Bytes', [.word, .word, .pointer]),

  /// The object that becomes the String.
  narrow('NarrowText', [.pointer]),
  wide('WideText', [.pointer]);

  static _MemoryType? named(String? name) =>
      values.where((type) => type.name == name).firstOrNull;
}

final class const _Memory(final _MemoryType type, {final bool nullable = false})
    implements _Kind {
  @override
  List<Lane> get lanes => type.lanes;

  @override
  String get key => nullable ? '${type.name}?' : type.name;

  @override
  bool operator ==(Object other) => other is _Memory && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// A span to read or write: the object that holds it and its address.
typedef _Span = ({ValueId owner, ValueId address});

/// What `primitives.dart` and the libraries declare without a body.
extension on _Builder {
  _Span _spanOf(_Typed value) => switch (value.kind) {
    _Memory(type: .bytes) => (
      owner: value.lanes.last,
      address: value.lanes.first,
    ),
    _ => (owner: value.word, address: _define(PayloadOf(value.word))),
  };

  ValueId _readSpan(
    _Span span,
    ValueId index,
    int bytes, {
    int scale = 1,
    bool signed = false,
    bool constant = false,
  }) => _define(
    ReadSpan(
      span.owner,
      span.address,
      index,
      bytes: bytes,
      scale: scale,
      signed: signed,
      constant: constant,
    ),
  );

  void _writeSpan(
    _Span span,
    ValueId index,
    ValueId value,
    int bytes, {
    int scale = 1,
  }) => _define(
    WriteSpan(
      span.owner,
      span.address,
      index,
      value,
      bytes: bytes,
      scale: scale,
    ),
  );

  /// Moves [count] units of [size] bytes. The indices count units too.
  void _move(
    _Span to,
    ValueId at,
    _Span from,
    ValueId start,
    ValueId count, {
    int size = 1,
  }) {
    ValueId scaled(ValueId n) =>
        size == 1 ? n : _define(IntMultiply(n, _literal(size)));
    ValueId place(_Span span, ValueId n) =>
        _define(IntAdd(span.address, scaled(n)));
    _define(
      CopySpan(
        to.owner,
        place(to, at),
        from.owner,
        place(from, start),
        scaled(count),
      ),
    );
  }

  _Typed _newMemory(_MemoryType type, String? constructor, List<_Typed> args) {
    final words = [for (final a in args.take(2)) _as(a, _Value.integer).word];
    if (constructor == 'at') {
      return _Typed(_Memory(type), [
        ...words,
        args.length == 3 ? _toGeneral(args.last).word : _null.word,
      ]);
    }
    final [length] = words;
    if (type != .bytes) {
      final wide = type == .wide;
      final size = wide ? _define(IntAdd(length, length)) : length;
      final text = NewByteList(
        wide ? _tags.wide : _tags.narrow,
        size,
        storage: .unlessEscaping,
        cleared: false,
      );
      return .of(_Memory(type), _define(text));
    }
    final owner = _define(
      NewByteList(
        sources._byteList,
        length,
        storage: .unlessEscaping,
        cleared: constructor != 'unset',
        named: true,
      ),
    );
    return _Typed(_Memory(type), [_define(PayloadOf(owner)), length, owner]);
  }

  /// A member of [self], which is memory.
  _Typed _memoryCall(_Typed self, String name, List<_Typed> args) {
    final kind = self.kind as _Memory, span = _spanOf(self);
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    if (kind.type != .bytes) return _textMember(self, name, args);
    if (_scalarAccess.firstMatch(name) case final access?) {
      final [set, type, bits] = access.groups([1, 2, 3]);
      return _scalarAt(
        span,
        word(0),
        type!,
        int.parse(bits!) ~/ 8,
        set == 'get' ? null : args[1],
      );
    }
    switch (name) {
      case 'grow':
        final length = word(0);
        final grown = _define(
          GrowArray(
            span.owner,
            length,
            word(1),
            _as(args[2], _Value.boolean).word,
            classTag: sources._byteList,
            bytes: 1,
          ),
        );
        return _Typed(kind, [_define(PayloadOf(grown)), length, grown]);
      case 'from':
        final [address, length, owner] = self.lanes;
        return _Typed(kind, [
          _define(IntAdd(address, word(0))),
          _define(IntSubtract(length, word(0))),
          owner,
        ]);
      case 'copy':
        _move(span, word(0), _spanOf(args[1]), word(2), word(3));
      case 'copyText':
        _copyUnits(span, word(0), args[1].word, word(2), word(3));
      case 'fill':
        _fill(span, word(0), word(1), word(2));
      case 'getLanes':
        return _halvesOf(_readSpan(span, word(0), laneBytes));
      case 'setLanes':
        _writeSpan(span, word(0), _lanesOf(args[1]), laneBytes);
      default:
        throw const _OutsideSlice();
    }
    return _null;
  }

  void _fill(_Span span, ValueId start, ValueId end, ValueId byte) => _define(
    FillSpan(
      span.owner,
      _define(IntAdd(span.address, start)),
      _define(IntSubtract(end, start)),
      byte,
    ),
  );

  /// A number of [bytes] bytes at [offset], which [value] replaces if given.
  _Typed _scalarAt(
    _Span span,
    ValueId offset,
    String type,
    int bytes, [
    _Typed? value,
  ]) {
    final floating = type == 'Float';
    if (value == null) {
      final word = _readSpan(span, offset, bytes, signed: type == 'Int');
      if (!floating) return _integer(word);
      return .of(
        _Value.floating,
        bytes == 4 ? _define(SingleToDouble(word)) : word,
      );
    }
    final word = _as(value, floating ? _Value.floating : _Value.integer).word;
    _writeSpan(
      span,
      offset,
      floating && bytes == 4 ? _define(DoubleToSingle(word)) : word,
      bytes,
    );
    return _null;
  }

  /// Copies [count] units of [text] in the width it has.
  void _copyUnits(
    _Span to,
    ValueId at,
    ValueId text,
    ValueId start,
    ValueId count,
  ) {
    final from = _spanOf(.of(_Value.string, text));
    _choose(
      _isNarrow(text),
      () {
        _move(to, at, from, start, count);
        return _null;
      },
      () {
        final place = (
          owner: to.owner,
          address: _define(IntAdd(to.address, at)),
        );
        _move(place, _literal(0), from, start, count, size: 2);
        return _null;
      },
    );
  }

  ValueId _isNarrow(ValueId text) =>
      _define(WordEquals(_define(ClassTag(text)), _literal(_tags.narrow)));

  _Typed _textMember(_Typed self, String name, List<_Typed> args) {
    final wide = (self.kind as _Memory).type == .wide;
    final span = _spanOf(self), size = wide ? 2 : 1;
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    switch (name) {
      case 'finish':
        return .of(_Value.string, _define(FinishText(self.word)));
      case 'grow':
        final grown = GrowArray(
          self.word,
          _define(IntMultiply(word(0), _literal(size))),
          _define(IntMultiply(word(1), _literal(size))),
          _as(args[2], _Value.boolean).word,
          classTag: wide ? _tags.wide : _tags.narrow,
          bytes: 1,
        );
        return .of(self.kind, _define(grown));
      case 'setWord':
        _writeSpan(span, word(0), word(1), 8);
      case 'copy':
        _move(span, word(0), _spanOf(args[1]), word(2), word(3), size: size);
      case 'copyBytes' when !wide:
        _move(span, word(0), _spanOf(args[1]), word(2), word(3));
      case 'copyBytes':
        final from = _spanOf(args[1]);
        final source = (
          owner: from.owner,
          address: _define(IntAdd(from.address, word(2))),
        );
        _move(span, word(0), source, _literal(0), word(3), size: 2);
      case 'copyText' when !wide:
        final from = _spanOf(args[1]);
        _move(span, word(0), from, word(2), word(3));
      case 'copyText':
        _widen(span, word(0), args[1].word, word(2), word(3));
      case 'fill' when !wide:
        _fill(span, word(0), word(1), word(2));
      case 'fill':
        final start = word(0), unit = word(2);
        _eachIndex(_define(IntSubtract(word(1), start)), (i) {
          _writeSpan(span, _define(IntAdd(start, i)), unit, 2, scale: 2);
        });
      default:
        throw const _OutsideSlice();
    }
    return _null;
  }

  void _widen(
    _Span to,
    ValueId at,
    ValueId text,
    ValueId start,
    ValueId count,
  ) {
    final from = _spanOf(.of(_Value.string, text));
    _choose(
      _isNarrow(text),
      () {
        _eachIndex(count, (i) {
          final source = _define(IntAdd(start, i));
          final unit = _readSpan(from, source, 1, constant: true);
          _writeSpan(to, _define(IntAdd(at, i)), unit, 2, scale: 2);
        });
        return _null;
      },
      () {
        _move(to, at, from, start, count, size: 2);
        return _null;
      },
    );
  }

  _Place _unitPlace(_Typed text, ValueId index) {
    final size = (text.kind as _Memory).type == .wide ? 2 : 1;
    final span = _spanOf(text);
    return _Place(
      model.intType,
      () => _integer(_readSpan(span, index, size, scale: size)),
      (value) => _writeSpan(
        span,
        index,
        _as(value, _Value.integer).word,
        size,
        scale: size,
      ),
    );
  }

  /// An object that its reader knows to have the class type [type].
  _Typed _knownAs(DartType type, _Typed object) =>
      _Typed.of(_declared(type)!, object.word).typed(type);

  /// An object that its reader knows to run the code that a class has for
  /// [type], so that what it holds is held as there.
  _Typed _ownAs(DartType type, _Typed object) => _Typed.of(
    objects.receivers(type as InterfaceType)!,
    object.word,
  ).typed(type);

  /// Whether [object] is one that [_ownAs] can give.
  _Typed _isOwn(DartType type, _Typed object) => _deferFor(
    [type],
    (types) => Declaration(
      library: 'dartc:types',
      name: '${object.kind.key} is own ${types.single.key}',
    ),
    [object],
    _Value.boolean,
    (f, words, types) {
      final kind = f.objects.receivers(types.single as InterfaceType)!;
      final own = f.objects.all(kind).toSet();
      return f._boolean(
        f._matching(
          [
            for (final c in f.objects.all(words.single.kind as _Instances))
              (c.tag, own.contains(c)),
          ],
          () => f._define(ClassTag(words.single.word)),
          (_) => throw const _OutsideSlice(),
        ),
      );
    },
  );

  /// A function of `primitives.dart`, or a member of a number that the
  /// machine computes.
  _Typed _primitive(String name, List<_Typed> args) {
    ValueId word([int i = 0]) => _as(args[i], _Value.integer).word;
    if (_freeAccess.firstMatch(name) case final access?) {
      final [_, type, bits] = access.groups([1, 2, 3]);
      final span = (owner: _null.word, address: word());
      return _scalarAt(
        span,
        _literal(0),
        type!,
        int.parse(bits!) ~/ 8,
        args.elementAtOrNull(1),
      );
    }
    return switch (name) {
      'isIndex' => _boolean(_define(IntBelow(word(), word(1)))),
      'classOf' => _integer(
        _define(ValueTag(_toGeneral(args.single).word, _tags)),
      ),
      'comparesByIdentity' => _comparesByIdentity(args.single),
      'areSame' => _isSameWord(args.first, args.last),
      'swapped16' => _integer(_define(SwapBytes(2, word()))),
      'swapped32' => _integer(_define(SwapBytes(4, word()))),
      'swapped64' => _integer(_define(SwapBytes(8, word()))),
      'leadingZeros' => _integer(_define(BitCount(.leadingZeros, word()))),
      'trailingZeros' => _integer(_define(BitCount(.trailingZeros, word()))),
      'oneBits' => _integer(_define(BitCount(.ones, word()))),
      'length' => _integer(_define(StringLength(args.single.word, _tags.wide))),
      'instanceText' => _instanceTextOf(args.single),
      'recordForm' => _anyForm(args.single),
      'recordKinds' => _anyKinds(args.single),
      'typeOf' => _anyRuntimeType(args.first, args.last),
      'isOfType' => _boolean(
        _isOfType(args.first, _as(args.last, sources._typeKind)),
      ),
      'typeText' => _describedText(args.single),
      'hasGenericFunctions' ||
      'hasFutureOr' ||
      'makesTypes' => _typeFeature(name),
      'isNarrow' => _boolean(_isNarrow(args.single.word)),
      'textBytes' => _integer(_define(ReadField(args.single.word, 1))),
      'narrowUnitAt' => _integer(
        _readSpan(_spanOf(args.first), word(1), 1, constant: true),
      ),
      'wideUnitAt' => _integer(
        _readSpan(_spanOf(args.first), word(1), 2, scale: 2, constant: true),
      ),
      'textWordAt' => _integer(
        _readSpan(_spanOf(args.first), word(1), 8, constant: true),
      ),
      'knownHash' => _integer(_define(ReadField(args.single.word, 0))),
      'keepHash' => _command(
        WriteField(args.first.word, 0, word(1), memo: true),
      ),
      'identityHash' => _integer(
        _define(IdentityHash(_toGeneral(args.single).word)),
      ),
      'classTag' => _integer(
        _define(
          args.single.kind == _Value.string
              ? ClassTag(args.single.word)
              : ValueTag(_toGeneral(args.single).word, _tags),
        ),
      ),
      'addressOf' => _addressOf(args.single),
      'name' => _enumName(args.single),
      'frameRecord' => _integer(_define(FrameRecord())),
      'functionNames' => _functionNames(),
      'namesBase' => _integer(
        _define(FunctionReference(sources._namesBase ??= origin!)),
      ),
      'rare' => _rare(),
      'keepsTraces' => _keepsTraces(),
      'throwAgain' => _throwAgain(args),
      'runtimeType' => _runtimeType(args.single),
      _ => _systemPrimitive(name, args),
    };
  }

  _Typed _rare() {
    _current.cold = true;
    return _null;
  }

  /// The number alone would not keep the owner of [bytes] until here.
  _Typed _addressOf(_Typed bytes) {
    _define(KeepAlive(bytes.lanes.last));
    return _integer(bytes.lanes.first);
  }

  /// The address of [part], or zero in a program that is one whole.
  _Typed _ofFeatures(Declaration part) => _integer(
    sources._features == null ? _literal(0) : _define(FunctionReference(part)),
  );

  _Typed _systemPrimitive(String name, List<_Typed> args) {
    ValueId word([int i = 0]) => _as(args[i], _Value.integer).word;
    _Typed service(Declaration id, List<ValueId> words) =>
        _integer(_define(StaticCall(id, words)));
    return switch (name) {
      'monotonicNanoseconds' => service(monotonicTime, []),
      'wallMicroseconds' => _integer(
        _define(IntQuotient(_define(StaticCall(wallTime, [])), _literal(1000))),
      ),
      'callFunction' => _integer(
        _define(
          ForeignCall(word(), _takesWords, [
            for (var i = 1; i <= _takesWords.arguments.length; i++)
              i < args.length ? word(i) : _literal(0),
          ]),
        ),
      ),
      'allocateMemory' => service(nativeAllocate, [word()]),
      'freeMemory' => _command(StaticCall(nativeFree, [word()])),
      'freeFunction' => _integer(_define(FunctionReference(nativeFree))),
      'makeThreadKey' => _command(
        StaticCall(makeThreadKey, [word(), _literal(0)]),
      ),
      'setThreadValue' => _command(
        StaticCall(setThreadValue, [word(), word(1)]),
      ),
      'claimThread' => _command(StaticCall(claimCallbacks, const [])),
      'isReleasing' => _boolean(
        _define(_not(_isZero(_define(StaticCall(runningFinalizer, const []))))),
      ),
      'returnFromC' => _command(StaticCall(returnFromC, const [])),
      'loadShared' => _integer(_define(ReadShared(word()))),
      'compareExchange' => service(compareExchange, [
        for (var i = 0; i < 3; i++) word(i),
      ]),
      'signalReturn'
          when !sources.machine.isDarwin && !sources.machine.isWindows =>
        _integer(_define(FunctionReference(signalReturn))),
      'trampolines' => _integer(_define(FunctionReference(trampolines))),
      'sharedWord' => _integer(_define(FunctionReference(sharedWord))),
      'featureSpace' => _ofFeatures(featureSpace),
      'featureTable' => _ofFeatures(featureTable),
      'featureLock' => _ofFeatures(featureLock),
      'programId' => _ofFeatures(programId),
      'collections' => service(countCollections, []),
      'addRelease' => _command(
        StaticCall(registerResource, [
          args.single.word,
        ], signature: const CallSignature(references: {0})),
      ),
      'addExternalBytes' => _command(StaticCall(accountExternal, [word()])),
      'writeLine' => _writeLine(args.single),
      'systemCall'
          when !sources.machine.isDarwin && !sources.machine.isWindows =>
        service(enterKernel, [
          for (var i = 0; i < 7; i++) i < args.length ? word(i) : _literal(0),
        ]),
      'startSteps'
          when !sources.machine.isDarwin && !sources.machine.isWindows =>
        service(startSteps, [word()]),
      'openLibrary' => service(openLibrary, [
        word(),
        _literal(sources.foreign!.localBinding),
      ]),
      'findSymbol' => service(findSymbol, [word(), word(1)]),
      'openAsset' => _integer(_openAsset(args.single)),
      'closeLibrary' => service(closeLibrary, [word()]),
      _ => _messagePrimitive(name, args),
    };
  }

  _Typed _doublePrimitive(String name, List<_Typed> args) {
    ValueId number([int i = 0]) => _as(args[i], _Value.floating).word;
    ValueId word() => _as(args.single, _Value.integer).word;
    _Typed floating(MirOp op) => .of(_Value.floating, _define(op));
    return switch (name) {
      'toDouble' => floating(IntToDouble(word())),
      'abs' => floating(IntAnd(number(), _literal(0x7fffffffffffffff))),
      'floorToDouble' => floating(DoubleRound(.down, number())),
      'ceilToDouble' => floating(DoubleRound(.up, number())),
      'truncateToDouble' => floating(DoubleRound(.towardZero, number())),
      'roundToDouble' => floating(DoubleRound(.nearest, number())),
      'squareRoot' => floating(DoubleSqrt(number())),
      'productSum' => floating(
        DoubleProduct(.accumulate, number(1), number(2), number()),
      ),
      'productError' => floating(
        DoubleProduct(.residual, number(), number(1), number(2)),
      ),
      'truncated' => _integer(_define(DoubleToInt(.towardZero, number()))),
      'floored' => _integer(_define(DoubleToInt(.down, number()))),
      'ceiled' => _integer(_define(DoubleToInt(.up, number()))),
      'rounded' => _integer(_define(DoubleToInt(.nearest, number()))),
      'doubleBits' => _integer(number()),
      'doubleFromBits' => .of(_Value.floating, word()),
      'singleBits' => _integer(_define(DoubleToSingle(number()))),
      'singleFromBits' => floating(SingleToDouble(word())),
      _ => _lanesPrimitive(name, args),
    };
  }

  _Typed _command(MirOp op) {
    _define(op);
    return _null;
  }

  _Typed _writeLine(_Typed line) {
    _define(WriteString(_printable(line)));
    return _null;
  }

  ValueId _printable(_Typed text) =>
      _callOwn('printable', const [], [text]).word;
}

/// A function of C that takes up to five words and never calls back. It finds
/// each where one with fewer looks for its own.
const _takesWords = ForeignPrototype(
  [_wordOfC, _wordOfC, _wordOfC, _wordOfC, _wordOfC],
  _wordOfC,
  0,
  leaf: true,
);

const _wordOfC = ForeignValue(
  ForeignStorage(.signed, 8),
  [false],
  stride: 8,
  stack: null,
  indirect: false,
);

final _scalarAccess = RegExp(r'^(get|set)(Int|Uint|Float|)(8|16|32|64)$');
final _freeAccess = RegExp(r'^(load|store)(Int|Uint|Float|)(8|16|32|64)$');
