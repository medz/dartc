part of '../dartc_frontend.dart';

/// What `memory_primitives.dart` declares besides plain loads and stores.
extension on _Builder {
  _Typed? _memoryPrimitive(String name, List<_Typed> args) {
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    // How many bytes an access has, unless it is a whole word.
    int bytes(int i) => args.length > i ? _constantOf(word(i))! : 8;
    return switch (name) {
      'allocateMemory' => _integer(
        _define(StaticCall(nativeAllocate, [word(0)])),
      ),
      'freeMemory' => _command(StaticCall(nativeFree, [word(0)])),
      'freeFunction' => _integer(_define(FunctionReference(nativeFree))),
      'moveBytes' => _command(
        CopySpan(_null.word, word(0), _null.word, word(1), word(2)),
      ),
      'fillBytes' => _command(FillSpan(_null.word, word(0), word(2), word(1))),
      'loadShared' => _integer(_define(ReadShared(word(0), bytes: bytes(1)))),
      'storeShared' => _command(WriteShared(word(0), word(1), bytes: bytes(2))),
      'compareExchange' => _integer(
        _define(
          StaticCall(compareExchange, [for (var i = 0; i < 3; i++) word(i)]),
        ),
      ),
      _ => null,
    };
  }
}

/// What `dartc:memory` declares without a body.
extension on _Builder {
  /// The largest area of a frame, which then still fits the stack of a thread,
  /// and of the program, all of whose parts have to reach each other.
  static const _largestFrame = 1 << 20, _largestStatic = 1 << 30;

  _Typed _memoryOutside(
    ExecutableElement target,
    List<DartType> types,
    Node node,
  ) {
    final given = source.values(node);
    final type = scope.resolve(source.type(node));
    switch (target.name) {
      case 'stack' when !element.isAsynchronous && !element.isGenerator:
        final count = given.isEmpty
            ? 1
            : source.constantOr(given.single)?.integer;
        final bytes = _areaOf(types.single, count, _largestFrame);
        return _pointerTo(type, _define(NewCells(bytes + 7 >> 3)));
      case 'text':
        final text = source.constantOr(given.single)?.text;
        if (text == null) break;
        final length = _literal(utf8.encode(text).length);
        return _Typed(_declared(type)!, [
          _define(TextBytes(text)),
          length,
        ], type);
      case 'addressOf':
        return _placeOutside(source.bare(given.single), types.single, type);
    }
    throw const _OutsideSlice();
  }

  int _areaOf(DartType type, int? count, int largest) {
    final bytes = _sizeOf(type);
    if (count == null || count < 0 || count > largest ~/ max(bytes, 1)) {
      throw const _OutsideSlice();
    }
    return count * bytes;
  }

  /// The [type] to [place], which holds a [native] value. Throws if that is in
  /// the heap.
  _Typed _placeOutside(Node place, DartType native, DartType type) {
    if (!_holds(place, native)) throw const _OutsideSlice();
    final before = _lenders.length;
    final found = _placeAddress(place);
    for (final owner in _lenders.skip(before)) {
      _require(_define(IsNull(owner)), .inHeap, cold: true);
    }
    _lenders.length = before;
    return _pointerTo(type, _readForeign(found, 'address').word);
  }

  /// Whether [place] is a field of a struct or union, or an element of an array,
  /// that C has as [native].
  bool _holds(Node place, DartType native) {
    if (source.kind(place) == .element) {
      final type = scope.resolve(source.type(source.left(place)));
      return _ffi(type, 'Array') &&
          (type as InterfaceType).typeArguments.single == native;
    }
    final field = switch (source.meant(place)) {
      GetterElement(variable: final FieldElement f) => sources.foreign!.field(
        f,
      ),
      _ => null,
    };
    final storage = sources.foreign!.storage(native);
    return field != null &&
        field.dimensions.isEmpty &&
        field.storage.format == storage?.format &&
        field.bytes == storage?.bytes &&
        (!_isForeignObject(native) || source.type(place) == native);
  }

  /// What `@Static` gives the external getter [get], if that has one.
  _Typed? _staticMemory(GetterElement get) {
    for (final value in get.annotations) {
      if (value.type case InterfaceType(:final element)
          when element.name == 'Static' && _isOfMemory(element)) {
        final type = get.returnType;
        if (!_ffi(type, 'Pointer')) throw const _OutsideSlice();
        final bytes = _areaOf(
          (type as InterfaceType).typeArguments.single,
          value.field('count')!.integer,
          _largestStatic,
        );
        final Declaration(:library, :name) = declarationOf(get);
        final symbol = staticSymbol(bytes, '$library $name');
        return _pointerTo(type, _define(ForeignSlot(symbol)));
      }
    }
    return null;
  }
}
