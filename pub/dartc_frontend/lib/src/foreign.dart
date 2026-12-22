part of '../dartc_frontend.dart';

/// Native declaration facts supplied by the driver. AST nodes and elements
/// are used only while resolving the original source, never during emission.
abstract interface class ForeignTypes() {
  ForeignStorage? storage(DartType type);
  (int, ForeignStorage)? field(FieldElement field);
  ForeignPrototype? lookup(
    FunctionType native,
    FunctionType dart, {
    bool callback = false,
  });
  int get localBinding;

  /// A native name must survive conversion to a C string without aliasing
  /// a different name. Never fall back to a truncated or replaced string.
  void checkName(String name, AstNode at);
  Declaration codeAsset(String? id);
  ({Declaration resolver, String slot, ForeignPrototype prototype})? binding(
    ExecutableElement target,
    AstNode at,
  );
}

typedef _NativePlace = ({ValueId base, int offset, ForeignStorage type});

/// The address of a C function whose types the driver resolved.
final class _ForeignFunction(final ForeignPrototype prototype)
    implements _Kind {
  @override
  List<Lane> get lanes => const [.address];

  @override
  String get key => 'foreign';
}

extension on _Builder {
  /// A caller may lend a native function pointer to a library export. Only
  /// the resolved signature and address are needed for a local invocation.
  bool _bindPointer(VariableElement variable, Expression init) {
    if (init is! MethodInvocation ||
        init.methodName.name != 'asFunction' ||
        init.methodName.element?.library?.uri.toString() != 'dart:ffi' ||
        init.isCascaded ||
        init.isNullAware ||
        init.argumentList.arguments.isNotEmpty) {
      return false;
    }
    final target = init.target;
    final pointer = target?.staticType;
    final dart = init.staticType;
    if (target == null ||
        pointer is! InterfaceType ||
        !_ffi(pointer, 'Pointer') ||
        dart is! FunctionType ||
        variable.type != dart ||
        variable.isLate ||
        _cells.containsKey(variable) ||
        closures.plan(element).writes.containsKey(variable)) {
      throw const _OutsideSlice();
    }
    final pointee = pointer.typeArguments.single;
    if (pointee is! InterfaceType || !_ffi(pointee, 'NativeFunction')) {
      throw const _OutsideSlice();
    }
    final native = pointee.typeArguments.single;
    if (native is! FunctionType) throw const _OutsideSlice();
    final prototype = sources.foreign!.lookup(native, dart);
    if (prototype == null) throw const _OutsideSlice();
    final address = _expression(target).word;
    _bind(variable, .of(_ForeignFunction(prototype), address));
    return true;
  }

  /// Resolve each library and symbol at the point the Dart program requests
  /// it. A borrowed function address cannot become a Dart closure.
  bool _linkLocal(VariableElement variable, Expression init) {
    if (variable.isLate || _cells.containsKey(variable)) return false;
    if (init is InstanceCreationExpression &&
        _ffi(init.staticType, 'NativeCallable')) {
      _register(variable, init);
      return true;
    }
    if (init
        case MethodInvocation(
          target: final target?,
          methodName: SimpleIdentifier(
            name: 'lookupFunction',
            element: final method,
          ),
          typeArguments: TypeArgumentList(
            arguments: [
              TypeAnnotation(type: final FunctionType native),
              TypeAnnotation(type: final FunctionType dart),
            ],
          ),
        )
        when _ffi(target.staticType, 'DynamicLibrary') &&
            method?.library?.uri.toString() == 'dart:ffi') {
      // A direct process symbol with a known declaration needs no loader.
      if (_processSymbol(init) != null) return false;
      if (variable.type != dart ||
          init.isCascaded ||
          init.isNullAware ||
          closures.plan(element).writes.containsKey(variable)) {
        throw const _OutsideSlice();
      }
      final prototype = sources.foreign!.lookup(native, dart);
      if (prototype == null) throw const _OutsideSlice();
      final name = switch (init.argumentList.arguments) {
        [final SimpleStringLiteral literal] ||
        [
          final SimpleStringLiteral literal,
          NamedArgument(argumentExpression: BooleanLiteral()),
        ] => literal,
        _ => throw const _OutsideSlice(),
      };
      final handle = switch (target) {
        InstanceCreationExpression() => _open(target),
        _ => _libraryHandle(_expression(target)),
      };
      // lookup has checked the Dart and native pointer types agree. The
      // allocator passes the address unchanged for every pointee type.
      // Finalizer declarations still require their exact Pointer<Void>.
      final signature = _resourceFunction(native, typedPointers: true);
      final symbol = _cString(name, signature: signature);
      final address = _resolve(findSymbol, handle, symbol);
      _bind(variable, .of(_ForeignFunction(prototype), address));
      return true;
    }
    return false;
  }

  /// Each open owns its close state, whether it initializes a variable
  /// or is passed directly to a caller. Aliases refer to the same cells.
  _Typed _newLibrary(InstanceCreationExpression init) {
    final handle = _open(init);
    final library = _define(NewCells(2));
    _define(WriteCell(library, 0, handle));
    // Equality still observes the loaded image after close clears slot 0.
    _define(WriteCell(library, 1, handle));
    (_nativeResults ??= {})[library] = init;
    return .of(_Value.nativeLibrary, library);
  }

  ValueId _open(InstanceCreationExpression init) {
    final constructor = init.constructorName;
    if (sources.foreign == null ||
        !_ffi(init.staticType, 'DynamicLibrary') ||
        !_directConstructor(constructor)) {
      throw const _OutsideSlice();
    }
    if (constructor.element?.name == 'codeAsset' && executable) {
      return _codeAsset(init.argumentList.arguments.single.argumentExpression);
    }
    final path = switch ((
      constructor.element?.name,
      init.argumentList.arguments,
    )) {
      ('open', [final SimpleStringLiteral name]) => _cString(name),
      ('process', []) => _literal(0),
      _ => throw const _OutsideSlice(),
    };
    final mode = _literal(sources.foreign!.localBinding);
    return _resolve(openLibrary, path, mode);
  }

  ValueId _libraryHandle(_Typed library) {
    if (library.kind != _Value.nativeLibrary) throw const _OutsideSlice();
    final handle = _define(ReadCell(library.word, 0));
    _require(handle, .state, 'StateError');
    return handle;
  }

  ValueId _cString(SimpleStringLiteral name, {Declaration? signature}) {
    final text = name.value;
    sources.foreign!.checkName(text, name);
    final service = signature?.name == text ? signature : null;
    return _define(ForeignName(text, service: service));
  }

  ValueId _resolve(Declaration target, ValueId first, ValueId second) {
    final address = _define(StaticCall(target, [first, second]));
    _require(address, .argument, 'ArgumentError');
    return address;
  }

  _Typed? _libraryCall(ValueId library, MethodInvocation node) {
    final handle = _libraryHandle(.of(_Value.nativeLibrary, library));
    switch ((node.methodName.name, node.argumentList.arguments)) {
      case ('close', []):
        _define(WriteCell(library, 0, _literal(0)));
        _define(StaticCall(closeLibrary, [handle]));
        return _null;
      case ('lookup', [final SimpleStringLiteral name])
          when sources._declared(node.staticType) == _Value.nativeCallback:
        // nativeCallback has the free ABI. Match the name separately and
        // leave the handle check ahead of any local binding.
        final symbol = _cString(name, signature: nativeFree);
        return .of(_Value.nativeCallback, _resolve(findSymbol, handle, symbol));
      default:
        return null;
    }
  }

  /// The C string behind a command argument lives as long as the command.
  /// A constant ID, in contrast, needs no runtime mapping or string comparison.
  ValueId _codeAsset(Expression source) {
    final id = source.computeConstantValue()?.value?.toStringValue();
    if (id != null) {
      sources.foreign!.checkName(id, source);
      return _resolveAsset(sources.foreign!.codeAsset(id), []);
    }
    final name = _expression(source);
    if (name.kind != _Value.argument) throw const _OutsideSlice();
    return _resolveAsset(sources.foreign!.codeAsset(null), [name.word]);
  }

  ValueId _resolveAsset(Declaration target, List<ValueId> arguments) {
    final uncaught = _catchBits & _ExceptionKind.argument.bit == 0;
    final address = _define(
      StaticCall(target, [...arguments, _literal(uncaught ? 1 : 0)]),
    );
    _require(address, .argument, 'ArgumentError');
    return address;
  }

  /// Evaluate actual arguments before entering the external function.
  /// The first successful resolution retains its library for the duration
  /// of the command. Never hoist loading above a branch or another effect.
  _Typed _boundCall(
    ExecutableElement target,
    ArgumentList list,
    ({Declaration resolver, String slot, ForeignPrototype prototype}) binding,
  ) {
    final args = _foreignArguments(target.type, list);
    final slot = _define(ForeignSlot(binding.slot));
    final cached = _define(ReadCell(slot, 0));
    final address = _choose(
      cached,
      () => .of(_Value.nativeAddress, cached),
      () {
        final value = _resolveAsset(binding.resolver, []);
        _define(WriteCell(slot, 0, value));
        return .of(_Value.nativeAddress, value);
      },
    );
    return _invokeForeign(
      list.parent as Expression,
      address.word,
      binding.prototype,
      args,
    );
  }

  List<ValueId> _foreignArguments(FunctionType dart, ArgumentList list) {
    final parameters = dart.formalParameters;
    if (parameters.length != list.arguments.length) throw const _OutsideSlice();
    return [
      for (final (i, arg) in list.arguments.indexed)
        _foreignWord(arg.argumentExpression, parameters[i].type),
    ];
  }

  /// The one word that C takes for a value of the Dart type [type].
  ValueId _foreignWord(Expression value, DartType type) {
    final kind = sources._declared(type);
    if (kind == null) throw const _OutsideSlice();
    return _as(_evaluated(value, type), kind).word;
  }

  _Typed _invokeForeign(
    Expression site,
    ValueId address,
    ForeignPrototype prototype,
    List<ValueId> args,
  ) {
    final id = _define(ForeignCall(address, prototype, args));
    final type = site.staticType!;
    if (type is VoidType) return _null;
    if (prototype.result.storage.format == .aggregate) {
      (_nativeResults ??= {})[id] = site;
    }
    return .of(sources._declared(type)!, id);
  }

  /// Native memory that [node] reads, or that an assignment through [setter]
  /// writes, or null if it names something else.
  _Place? _nativePlace(Expression node, Element? setter) {
    if (sources.foreign == null) return null;
    final place = _locate(node, setter);
    if (place == null) return null;
    final type = switch (setter) {
      SetterElement(:final formalParameters) => formalParameters.single.type,
      MethodElement(:final formalParameters) => formalParameters.last.type,
      _ => node.staticType!,
    };
    final kind = sources._declared(type) ?? (throw const _OutsideSlice());
    final (:base, :offset, type: storage) = place;
    return _Place(
      type,
      () => .of(kind, _define(ForeignRead(base, offset, storage))),
      (value) {
        if (storage.format == .aggregate) throw const _OutsideSlice();
        _define(ForeignWrite(base, offset, storage, _as(value, kind).word));
      },
    );
  }

  /// Evaluate the receiver and index once before the right operand.
  /// Nested field selections keep viewing the enclosing storage.
  _NativePlace? _locate(Expression node, Element? setter) {
    final (receiver, member, index) = switch (node) {
      PrefixedIdentifier(:final prefix, :final identifier) => (
        prefix,
        identifier.element,
        null,
      ),
      PropertyAccess(
        target: final target?,
        :final propertyName,
        isNullAware: false,
      ) =>
        (target, propertyName.element, null),
      IndexExpression(
        target: final target?,
        :final index,
        isNullAware: false,
      ) =>
        (target, node.element, index),
      _ => (null, null, null),
    };
    if (receiver == null) return null;
    final access = setter ?? member;
    final type = receiver.staticType;
    if (type is! InterfaceType) return null;
    if (_ffi(type, 'Pointer') &&
        access?.library?.uri.toString() == 'dart:ffi') {
      return _pointed(receiver, type, access!.displayName, index);
    }
    if (access is! PropertyAccessorElement ||
        access.variable is! FieldElement ||
        sources._declared(type) != _Value.aggregate) {
      return null;
    }
    final field = sources.foreign!.field(access.variable as FieldElement);
    if (field == null) throw const _OutsideSlice();
    final parent = _locate(receiver, null);
    return (
      base: parent?.base ?? _expression(receiver).word,
      offset: (parent?.offset ?? 0) + field.$1,
      type: field.$2,
    );
  }

  _NativePlace _pointed(
    Expression receiver,
    InterfaceType type,
    String member,
    Expression? index,
  ) {
    final storage = sources.foreign!.storage(type.typeArguments.single);
    if (storage == null) throw const _OutsideSlice();
    final pointer = _expression(receiver).word;
    if (index == null) {
      if (!const {'value', 'ref'}.contains(member)) throw const _OutsideSlice();
      return (base: pointer, offset: 0, type: storage);
    }
    if (index case IntegerLiteral(value: final i?)
        when i >= 0 && i <= 0x7fffffff ~/ storage.bytes) {
      return (base: pointer, offset: i * storage.bytes, type: storage);
    }
    final intType = element.library.typeProvider.intType;
    final i = _as(_evaluated(index, intType), _Value.integer).word;
    final offset = _define(IntMultiply(i, _literal(storage.bytes)));
    final base = _define(IntAdd(pointer, offset));
    return (base: base, offset: 0, type: storage);
  }
}

/// An aggregate return area cannot overwrite a live view. An open can
/// instead choose fresh cells away from the still observable libraries.
/// Propagate views through fields and block parameters, then intersect
/// them with live words. These words already dominate the allocation.
/// The two sets grow by at most one pair per site or block and SSA value.
ValueId? _overwrittenView(
  MirFunction body,
  Iterable<ValueId> sites,
  Map<ValueId, NewCells> areas,
) {
  final blocks = body.indexBlocks();
  final views = <ValueId, List<ValueId>>{};
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      if (op case ForeignRead(
        :final base,
        storage: ForeignStorage(format: .aggregate),
      )) {
        (views[base] ??= []).add(id);
      }
    }
    for (final edge in block.end.edges) {
      final params = blocks[edge.block]!.parameters;
      for (final (i, arg) in edge.arguments.indexed) {
        (views[arg] ??= []).add(params[i]);
      }
    }
  }
  final origins = <ValueId, Set<ValueId>>{};
  for (final site in sites) {
    final pending = [site];
    while (pending.isNotEmpty) {
      final v = pending.removeLast();
      if ((origins[v] ??= {}).add(site)) {
        pending.addAll(views[v] ?? const []);
      }
    }
  }
  final incoming = {for (final b in blocks.keys) b: <ValueId>{}};
  for (var changed = true; changed;) {
    changed = false;
    for (final b in body.blocks.reversed) {
      final live = {
        for (final edge in b.end.edges) ...incoming[edge.block]!,
        ...b.end.inputs.where(origins.containsKey),
      };
      for (final (id, op) in b.definitions.reversed) {
        live.remove(id);
        if (sites.contains(id)) {
          final aliases = live.where((v) => origins[v]!.contains(id));
          if (aliases.isNotEmpty) {
            if (op is! NewCells) return id;
            areas[id] = NewCells(op.count, aliases);
          }
        }
        for (final v in op.inputs.where(origins.containsKey)) {
          if (op is WriteCell && op.value == v || op is WriteField) {
            return origins[v]!.first;
          }
          live.add(v);
        }
      }
      live.removeAll(b.parameters);
      final before = incoming[b.id]!;
      if (live.length != before.length) {
        changed = true;
        incoming[b.id] = live;
      }
    }
  }
  return null;
}

MirFunction _reserveAreas(MirFunction body, Map<ValueId, NewCells> areas) =>
    body.withBlocks([
      for (final b in body.blocks)
        BasicBlock(
          b.id,
          b.parameters,
          [for (final (id, op) in b.definitions) (id, areas[id] ?? op)],
          b.end,
          cold: b.cold,
        ),
    ]);
