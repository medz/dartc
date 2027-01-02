part of '../dartc_frontend.dart';

/// Where C keeps a field, or a variable of its own. An array has the lengths
/// of its `dimensions`, and only the program knows how many elements one of
/// variable length has.
typedef ForeignField = ({
  int offset,
  int bytes,
  ForeignStorage storage,
  List<int> dimensions,
  bool isVariable,
});

/// Native declaration facts supplied by the driver. Nodes and elements
/// are used only while resolving the original source, never during emission.
abstract interface class ForeignTypes() {
  /// How C holds a value of the type [type] of `dart:ffi`.
  ForeignStorage? storage(DartType type);
  ForeignField? field(FieldElement field);

  /// How C holds the external [variable], or the one that an external getter
  /// or setter is for, where Dart has the [type].
  ForeignField? variable(Element variable, DartType type);
  ForeignPrototype? lookup(
    FunctionType native,
    FunctionType dart, {
    bool callback = false,
  });
  int get localBinding;

  /// A native name must survive conversion to a C string without aliasing
  /// a different name. Never fall back to a truncated or replaced string.
  void checkName(String name, Site at);
  Declaration codeAsset(String? id);

  /// Learns that the program opens a library [at] this place.
  void opens(Site at);

  /// What finds the symbol that the annotation of [target] names, and where
  /// its address stays.
  ({Declaration resolver, String slot})? symbol(Element target, Site at);
  ForeignPrototype? prototype(ExecutableElement target);

  /// The function of the system that the annotation of [target] names, if the
  /// linker binds it. The libraries of Dart know where each comes from.
  Declaration? imported(Element target, Site at);
}

bool _isForeign(Element? element) => element?.library.isForeign ?? false;

bool _ffi(DartType? type, String name) =>
    type is InterfaceType &&
    type.element.name == name &&
    !type.isNullable &&
    _isForeign(type.element);

/// Whether [e] gives the address of the number or `bool` that is its receiver.
bool _isPlaceAddress(GetterElement e) =>
    _isForeign(e) &&
    const {
      'IntAddress',
      'DoubleAddress',
      'BoolAddress',
    }.contains(e.enclosingElement.name);

/// Whether the program declares [e] without saying what it does.
bool _isExternal(ExecutableElement e) =>
    e.isExternal ||
    e is PropertyAccessorElement &&
        e.isOriginVariable &&
        e.variable!.isExternal;

/// Whether an annotation says where C has [e].
bool _isNative(ExecutableElement e) {
  final variable = e is PropertyAccessorElement ? e.variable : null;
  return (variable?.annotations ?? e.annotations).any(
    (a) => a.isForeign('Native'),
  );
}

/// Whether objects of [type] are views of memory of C.
bool _isCompound(InterfaceElement type) =>
    type.allSupertypes.any((t) => _ffi(t, 'Struct') || _ffi(t, 'Union'));

/// Whether C holds a value of [type] as an address.
bool _isForeignObject(DartType type) =>
    _ffi(type, 'Pointer') ||
    type is InterfaceType && !type.isNullable && _isCompound(type.element);

/// Whether C has a handle for a value of [type].
bool _isObject(DartType type) => type is InterfaceType && type.isDartCoreObject;

/// Values that C and Dart hold differently.
extension on _Builder {
  _Field _foreignField(_Class cls, String name) => cls.fields.entries
      .firstWhere((f) => f.key.field.name == name && _isForeign(f.key.field))
      .value;

  _Typed _readForeign(_Typed object, String name) {
    if (object.kind is _Pointer) return _integer(object.word);
    if (object.kind is _View) return _partOf(object, name);
    final type = sources._boundsOf(object.kind as _Instances).first;
    return _readField(object.word, _foreignField(objects.at(type), name));
  }

  /// A new object of the library class of [type].
  _Typed _newForeign(DartType type, Map<String, _Typed> values) {
    final own = model.promoteToNonNull(type) as InterfaceType;
    final cls = objects.at(own);
    return _newObject(cls, {
      for (final f in cls.fields.keys)
        if (_isForeign(f.field)) f: ?values[f.field.name],
    }, own.typeArguments);
  }

  _Typed _pointerTo(DartType type, ValueId address) =>
      _newForeign(type, {'address': _integer(address)});

  _Typed _compoundAt(DartType type, _Typed bytes, _Typed offset) =>
      _newForeign(type, {'_bytes': bytes, '_offset': offset});

  /// The address of the first byte of a struct or union, and what holds it.
  _Span _compoundSpan(_Typed object) {
    final (:owner, :address) = _spanOf(_readForeign(object, '_bytes'));
    final offset = _readForeign(object, '_offset').word;
    return (owner: owner, address: _define(IntAdd(address, offset)));
  }

  /// The word that C takes for [value], which has the type [type], or its
  /// handle if C takes one. What has to outlive the call is [kept].
  ValueId _toC(
    _Typed value,
    DartType type,
    List<ValueId> kept, {
    bool isHandle = false,
  }) {
    final taken = _parameter(type, value);
    if (isHandle) return _callOwn('_newLocal', const [], [taken]).word;
    if (_ffi(type, 'Pointer')) return _readForeign(taken, 'address').word;
    if (_isForeignObject(type)) {
      final (:owner, :address) = _compoundSpan(taken);
      kept.add(owner);
      return address;
    }
    return _as(taken, _declared(type)!).word;
  }

  /// The value of the type [type] that C gives in [word].
  _Typed _fromC(ValueId word, DartType type) {
    if (type is VoidType || type.isDartCoreNull) return _null;
    if (_isObject(type)) {
      return _callOwn('_objectOf', const [], [_integer(word)]);
    }
    if (_ffi(type, 'Pointer')) return _pointerTo(type, word);
    if (!_isForeignObject(type)) {
      return .of(_declared(type) ?? (throw const _OutsideSlice()), word);
    }
    // The memory is that of the call. The object gets a copy.
    final size = _number(_sizeOf(type));
    final bytes = _newMemory(.bytes, null, [size]);
    final native = (owner: _null.word, address: word);
    final zero = _literal(0);
    _move(_spanOf(bytes), zero, native, zero, size.word);
    return _compoundAt(type, bytes, _number(0));
  }

  int _sizeOf(DartType type) =>
      sources.foreign!.storage(type)?.bytes ?? (throw const _OutsideSlice());

  ForeignPrototype _prototype(DartType native, DartType dart) =>
      native is FunctionType && dart is FunctionType
      ? sources.foreign!.lookup(native, dart) ?? (throw const _OutsideSlice())
      : throw const _OutsideSlice();

  /// Calls the function of C at [address], whose type is [type] here.
  _Typed _callForeign(
    ValueId address,
    ForeignPrototype prototype,
    FunctionType type,
    List<_Typed> args,
  ) {
    final kept = <ValueId>[];
    final hasHandles =
        prototype.result.isHandle || prototype.arguments.any((a) => a.isHandle);
    final scopes = hasHandles
        ? _callOwn('_enterC', const [], const [])
        : prototype.leaf
        ? null
        : _aroundC('_enterC', const [], _Value.integer);
    final words = [
      for (final (i, a) in args.indexed)
        _toC(
          a,
          type.formalParameters[i].type,
          kept,
          isHandle: prototype.arguments[i].isHandle,
        ),
    ];
    final result = _define(ForeignCall(address, prototype, words));
    for (final owner in kept) {
      _define(KeepAlive(owner));
    }
    // C can have called what ended the isolate.
    if (!prototype.leaf) _leaveIfOver();
    if (prototype.result.isHandle) {
      final object = _callOwn('_leaveWith', const [], [
        _integer(result),
        scopes!,
      ]);
      return _checked(type.returnType, object);
    }
    if (hasHandles) {
      _callOwn('_leaveC', const [], [scopes!]);
    } else if (scopes != null) {
      _aroundC('_leaveC', [scopes], _Value.nullValue);
    }
    return _fromC(result, type.returnType);
  }

  /// Calls the function [name] of the library if C has functions for handles,
  /// which a call without any can use too.
  _Typed _aroundC(String name, List<_Typed> args, _Kind result) => _defer(
    Declaration(library: 'dartc:callbacks', name: name),
    args,
    result,
    (f, given) => f.sources._servesHandles
        ? f._callOwn(name, const [], given)
        : result == _Value.integer
        ? f._number(0)
        : f._null,
  );

  /// Reads the [field] of C that starts [at] so many bytes into [bytes], or
  /// writes [value] there.
  _Typed _foreignPlace(
    ForeignField field,
    DartType type,
    _Typed bytes,
    ValueId at, [
    _Typed? value,
  ]) {
    final span = _spanOf(bytes), storage = field.storage;
    _Typed scalar(String format, [_Typed? word]) =>
        _scalarAt(span, at, format, storage.bytes, word);
    if (storage.format == .none || storage.format == .aggregate) {
      if (value != null) {
        final from = _compoundSpan(_parameter(type, value));
        _move(span, at, from, _literal(0), _literal(field.bytes));
        return _null;
      }
      return storage.format == .aggregate
          ? _compoundAt(type, bytes, _integer(at))
          : _arrayAt(field, type as InterfaceType, bytes, _integer(at));
    }
    final taken = value == null ? null : _parameter(type, value);
    if (storage.format == .pointer) {
      if (taken != null) return scalar('Int', _readForeign(taken, 'address'));
      return _pointerTo(type, scalar('Int').word);
    }
    if (storage.format == .floating) return scalar('Float', taken);
    final word = taken == null ? null : _integer(taken.word);
    final read = scalar(storage.format == .signed ? 'Int' : 'Uint', word);
    return value == null && type.isDartCoreBool
        ? _boolean(_define(_not(_isZero(read.word))))
        : read;
  }

  /// The array [field], whose object knows how its elements lie.
  _Typed _arrayAt(
    ForeignField field,
    InterfaceType type,
    _Typed bytes,
    _Typed offset,
  ) {
    final [length, ...inner] = field.dimensions;
    final rows = objects.own('_Rows', const []);
    objects.create(rows);
    String? symbol;
    for (final n in inner.reversed) {
      symbol = sources._objectWith(rows, [
        _bits(n),
        symbol == null ? _bits(0) : _address(symbol),
      ]);
    }
    return _newForeign(type, {
      '_bytes': bytes,
      '_offset': offset,
      '_length': _number(length),
      '_limit': _number(field.isVariable ? 0x7fffffffffffffff : length),
      '_stride': _number(length == 0 ? 0 : field.bytes ~/ length),
      '_inner': symbol == null
          ? _null
          : .of(rows.kind, _define(ConstantReference(symbol))),
    });
  }
}

/// What C and the program share by name.
extension on _Builder {
  /// The address of what the annotation of [target] names, or null without
  /// one. The first successful resolution keeps its library for the rest of
  /// the command. Never hoist loading above a branch or another effect.
  ValueId? _symbolAddress(Element target) {
    if (sources.foreign?.imported(target, site!) case final function?) {
      return _define(FunctionReference(function));
    }
    final found = sources.foreign?.symbol(target, site!);
    if (found == null) return null;
    final slot = _define(ForeignSlot(found.slot));
    final cached = _define(ReadCell(slot, 0));
    return _choose(cached, () => _integer(cached), () {
      final value = _resolveAsset(found.resolver, const []);
      _define(WriteCell(slot, 0, value));
      return _integer(value);
    }).word;
  }

  /// Calls the external function [target] of the program.
  _Typed _callExternal(ExecutableElement target, List<_Typed> args) {
    final prototype = sources.foreign?.prototype(target);
    final address = prototype == null ? null : _symbolAddress(target);
    if (address == null) throw const _OutsideSlice();
    // It has no body, which is where others are looked at.
    if (!prototype!.leaf && _isHeapless(target)) {
      sources.declarations[declarationOf(target)] = target;
    }
    return _callForeign(address, prototype, target.type, args);
  }

  /// Reads the external variable of [accessor], or writes [value] to it. The
  /// program can declare the variable, or only the accessor, which can also be
  /// for a function of C.
  _Typed _externalVariable(PropertyAccessorElement accessor, [_Typed? value]) {
    final variable = accessor.variable ?? accessor;
    final type = value == null
        ? accessor.returnType
        : accessor.formalParameters.single.type;
    final field = sources.foreign?.variable(variable, type);
    if (field == null) return _callExternal(accessor, [?value]);
    final address = _symbolAddress(variable);
    if (address == null) throw const _OutsideSlice();
    final bytes = _Typed(const _Memory(.bytes), [
      address,
      _literal(field.bytes),
      _null.word,
    ]);
    return _foreignPlace(field, type, bytes, _literal(0), value);
  }

  /// A field of a struct or union, which is a place in the memory it views.
  _Typed _compoundMember(_Routine target, List<_Typed> values) {
    final field = switch (target.element) {
      PropertyAccessorElement(variable: final FieldElement f) =>
        sources.foreign!.field(f),
      _ => null,
    };
    if (field == null) throw const _OutsideSlice();
    final self = values.first;
    final offset = _readForeign(self, '_offset').word;
    return _foreignPlace(
      field,
      switch (target.element) {
        SetterElement(:final formalParameters) => formalParameters.single.type,
        final e => e.returnType,
      },
      _readForeign(self, '_bytes'),
      field.offset == 0
          ? offset
          : _define(IntAdd(offset, _literal(field.offset))),
      values.elementAtOrNull(1),
    );
  }

  /// The functions of `dart:ffi` whose meaning depends on their types.
  _Typed _foreignCall(
    ExecutableElement target,
    List<DartType> types,
    Node node,
  ) {
    final given = source.values(node);
    if (target.name == 'addressOf') {
      final named = source.meant(given.single);
      final symbol = switch (named) {
        PropertyAccessorElement(:final variable?) => variable,
        _ => named,
      };
      final address = symbol == null ? null : _symbolAddress(symbol);
      if (address == null) throw const _OutsideSlice();
      final pointer = target.type.returnType as InterfaceType;
      return _pointerTo(pointer.element.instantiate(types), address);
    }
    final args = [for (final a in _arguments(node)) a.value];
    if (target.name == '_deliver') return _deliver(args);
    final [type, ...] = types;
    return switch (target.name) {
      'isolateLocal' || 'fromFunction' => _localCallback(
        type as FunctionType,
        args.first.typed(scope.resolve(_typeOf(given.first))),
        _failure(given.elementAtOrNull(1)),
        isCallable: target.name == 'isolateLocal',
      ),
      'listener' => _listener(type as FunctionType, args.first),
      '_codeAnywhere' => _senderFor(type as FunctionType, args.first),
      '_codeInIsolate' => _wordFunction(
        type as FunctionType,
        args.first,
        .ofThread,
      ),
      '_codeOfVisitor' => _wordFunction(
        type as FunctionType,
        args.first,
        .fresh,
      ),
      '_sizeOf' => _number(_sizeOf(type)),
      '_isSigned' => _flag(sources.foreign!.storage(type)?.format == .signed),
      '_compoundAt' => _compoundAt(type, args[0], args[1]),
      'create' => _callOwn('_create', types, [
        _number(_sizeOf(type)),
        args.elementAtOrNull(0) ?? _null,
        args.elementAtOrNull(1) ?? _number(0),
      ]),
      '_function' => _functionObject(
        closures.target(_Routine(target, types), _Value.integer),
        types,
        [_as(args.first, _Value.integer)],
      ),
      _ => throw const _OutsideSlice(),
    };
  }

  /// Calls [target], the function of C whose address its object has.
  _Typed _callPointer(
    _Routine target,
    ValueId address,
    List<_Argument> args,
    bool dynamicCall,
  ) {
    final [native, type] = target.types;
    final count = (type as FunctionType).formalParameters.length;
    if (args.length != count || args.any((a) => a.name != null)) {
      dynamicCall ? _absentMember() : throw const _OutsideSlice();
    }
    // One of the wrong type throws before the scope of the call opens.
    return _callForeign(address, _prototype(native, type), type, [
      for (var i = 0; i < count; i++)
        _parameter(type.formalParameters[i].type, args[i].value),
    ]);
  }

  /// The address of [place], a field of a struct or union, or an element of an
  /// array or of typed data. Its value is not read.
  _Typed _placeAddress(Node place) {
    if (source.kind(place) == .element) {
      final target = source.left(place), index = source.right(place);
      final values = _receiver(target);
      _lend(values);
      final at = _as(_evaluated(index, model.intType), _Value.integer);
      return switch (source.type(target)) {
        InterfaceType(:final typeArguments) && final type
            when _ffi(type, 'Array') =>
          _callOwn('_addressInArray', const [], [
            values,
            at,
            _number(_sizeOf(scope.resolve(typeArguments.single))),
          ]),
        _ => _callOwn('_addressInList', const [], [values, at]),
      };
    }
    final compound = _receiver(_selection(place).$1);
    _lend(compound);
    final variable = (source.meant(place) as GetterElement).variable;
    final field = sources.foreign!.field(variable as FieldElement);
    if (field == null) throw const _OutsideSlice();
    return _callOwn('_addressInCompound', const [], [
      compound,
      _number(field.offset),
    ]);
  }

  /// Keeps the memory of [object], whose address the program takes, until the
  /// current call returns.
  void _lend(_Typed object) {
    if (object.kind is _View) {
      _lenders.add(_compoundSpan(object).owner);
      return;
    }
    final bounds = sources._boundsOf(object.kind as _Instances);
    final type = bounds.first.element;
    _lenders.add(
      _isCompound(type) || type.name == 'Array'
          ? _compoundSpan(object).owner
          : _spanOf(_callOwn('_memoryOf', const [], [object])).owner,
    );
  }

  /// What [call] gives. The objects whose addresses its arguments take live
  /// until it returns.
  _Typed _lent(_Typed Function() call) {
    final before = _lenders.length;
    final result = call();
    for (final owner in _lenders.skip(before)) {
      _define(KeepAlive(owner));
    }
    _lenders.length = before;
    return result;
  }
}

/// Libraries that the build supplies.
extension on _Builder {
  /// The library that DynamicLibrary.codeAsset opens for [node], if its ID is
  /// known. It needs no comparison while the program runs.
  _Typed? _codeAsset(DartType type, Node node) {
    final id = source.constantOr(node)?.text;
    if (id == null) return null;
    sources.foreign!.checkName(id, (source: source, node: node));
    final handle = _resolveAsset(sources.foreign!.codeAsset(id), const []);
    return _newForeign(type, {'_handle': _integer(handle)});
  }

  ValueId _openAsset(_Typed id) {
    final text = _callOwn('toCString', const [], [id]);
    final span = _spanOf(text), dynamic = sources.foreign!.codeAsset(null);
    final handle = _resolveAsset(dynamic, [span.address]);
    _define(KeepAlive(span.owner));
    return handle;
  }

  ValueId _resolveAsset(Declaration target, List<ValueId> arguments) {
    final address = _define(
      StaticCall(target, [
        ...arguments,
        _define(_handler == null ? Uncaught() : IntLiteral(0)),
      ]),
    );
    _require(address, .unresolved);
    return address;
  }
}
