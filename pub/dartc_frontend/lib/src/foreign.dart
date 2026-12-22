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

typedef _Place = ({ValueId base, int offset, ForeignStorage type});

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
    _foreignFunctions[variable] = prototype;
    _bind(variable, _Value.foreignFunction, _expression(target));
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
        _ when _kind(target) == _Value.nativeLibrary => _libraryHandle(
          _expression(target),
        ),
        _ => throw const _OutsideSlice(),
      };
      // lookup has checked the Dart and native pointer types agree. The
      // allocator passes the address unchanged for every pointee type.
      // Finalizer declarations still require their exact Pointer<Void>.
      final signature = _resourceFunction(native, typedPointers: true);
      final symbol = _cString(name, signature: signature);
      final address = _resolve(findSymbol, handle, symbol);
      _foreignFunctions[variable] = prototype;
      _bind(variable, _Value.foreignFunction, address);
      return true;
    }
    return false;
  }

  /// Each open owns its close state, whether it initializes a variable
  /// or is passed directly to a caller. Aliases refer to the same cells.
  ValueId _newLibrary(InstanceCreationExpression init) {
    final handle = _open(init);
    final library = _define(NewCells(2));
    _define(WriteCell(library, 0, handle));
    // Equality still observes the loaded image after close clears slot 0.
    _define(WriteCell(library, 1, handle));
    (_nativeResults ??= {})[library] = init;
    return library;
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
      ('process', []) => _define(IntLiteral(0)),
      _ => throw const _OutsideSlice(),
    };
    final mode = _define(IntLiteral(sources.foreign!.localBinding));
    return _resolve(openLibrary, path, mode);
  }

  ValueId _libraryHandle(ValueId library) {
    final handle = _define(ReadCell(library, 0));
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

  ValueId? _finalizerPointer(Expression node) {
    if (node
        case PrefixedIdentifier(
              prefix: final Expression owner,
              identifier: SimpleIdentifier(name: 'callback'),
            ) ||
            PropertyAccess(
              target: final Expression owner,
              propertyName: SimpleIdentifier(name: 'callback'),
              isNullAware: false,
            )
        when _ffi(owner.staticType, 'NativeFinalizer')) {
      return _define(ReadField(_expression(owner), 0));
    }
    if (node
        case MethodInvocation(
          target: final target?,
          methodName: SimpleIdentifier(name: 'lookup', element: final method),
          argumentList: ArgumentList(
            arguments: [final SimpleStringLiteral name],
          ),
        )
        when _valueType(node.staticType) == _Value.nativeCallback &&
            _ffi(target.staticType, 'DynamicLibrary') &&
            method?.library?.uri.toString() == 'dart:ffi' &&
            !node.isCascaded &&
            !node.isNullAware &&
            _processSymbol(node) == null) {
      final handle = target is InstanceCreationExpression
          ? _open(target)
          : _libraryHandle(_expression(target));
      // nativeCallback has the free ABI. Match the name separately and
      // leave the handle check ahead of any local binding.
      final symbol = _cString(name, signature: nativeFree);
      return _resolve(findSymbol, handle, symbol);
    }
    return null;
  }

  ValueId? _foreignExpression(Expression node) {
    if (node is BinaryExpression) {
      if (_compareLibraries(node) case final value?) return value;
    }
    if (executable) {
      final handle = _callbackAccess(node) ?? _finalizerPointer(node);
      if (handle != null) return handle;
    }
    if (node
        case FunctionExpressionInvocation(
          function: final SimpleIdentifier fn,
          :final argumentList,
        )
        when _foreignFunctions.containsKey(fn.element)) {
      final prototype = _foreignFunctions[fn.element]!;
      if (node.typeArguments != null) throw const _OutsideSlice();
      final address = _expression(fn);
      final args = _foreignArguments(
        fn.staticType as FunctionType,
        argumentList,
      );
      return _invokeForeign(node, address, prototype, args);
    }
    if (node
        case MethodInvocation(
          target: final target?,
          methodName: SimpleIdentifier(name: 'close', element: final method),
        )
        when _ffi(target.staticType, 'DynamicLibrary') &&
            method?.library?.uri.toString() == 'dart:ffi' &&
            _kind(target) == _Value.nativeLibrary &&
            !node.isCascaded &&
            !node.isNullAware) {
      final library = _expression(target);
      final handle = _libraryHandle(library);
      _define(WriteCell(library, 0, _define(IntLiteral(0))));
      return _define(StaticCall(closeLibrary, [handle]));
    }
    if (node is AssignmentExpression) {
      final place = _place(node.leftHandSide, node.writeElement);
      if (place == null) return null;
      final op = node.operator.lexeme;
      final rhs = node.rightHandSide;
      final old = op == '=' ? null : _loadNative(place);
      if (node.writeType == null ||
          _kind(rhs) != _valueType(node.writeType) ||
          !element.library.typeSystem.isSubtypeOf(
            rhs.staticType!,
            node.writeType!,
          ) ||
          place.type.format == .aggregate) {
        throw const _OutsideSlice();
      }
      final right = _expression(rhs);
      var value = right;
      if (old != null) {
        if (!_int(node.readType) || !_int(rhs.staticType) || op == '??=') {
          throw const _OutsideSlice();
        }
        value = _integerOp(op.substring(0, op.length - 1), old, right);
      }
      _define(ForeignWrite(place.base, place.offset, place.type, value));
      return value;
    }
    final place = _place(node, null);
    return place == null ? null : _loadNative(place);
  }

  ValueId? _compareLibraries(BinaryExpression node) {
    final op = node.operator.lexeme;
    if (op != '==' && op != '!=') return null;
    final a = node.leftOperand, b = node.rightOperand;
    if (!_ffi(a.staticType, 'DynamicLibrary') ||
        !_ffi(b.staticType, 'DynamicLibrary')) {
      return null;
    }
    if (_kind(a) != _Value.nativeLibrary || _kind(b) != _Value.nativeLibrary) {
      throw const _OutsideSlice();
    }
    final left = _define(ReadCell(_expression(a), 1));
    final right = _define(ReadCell(_expression(b), 1));
    final equal = WordEquals(left, right);
    return _define(op == '!=' ? _not(equal) : equal);
  }

  /// The C string behind a command argument lives as long as the command.
  /// A constant ID, in contrast, needs no runtime mapping or string comparison.
  ValueId _codeAsset(Expression source) {
    final id = source.computeConstantValue()?.value?.toStringValue();
    if (id == null && _kind(source) != _Value.argument) {
      throw const _OutsideSlice();
    }
    if (id != null) sources.foreign!.checkName(id, source);
    return _resolveAsset(sources.foreign!.codeAsset(id), [
      if (id == null) _expression(source),
    ]);
  }

  ValueId _resolveAsset(Declaration target, List<ValueId> arguments) {
    final uncaught = _catchBits & _ExceptionKind.argument.bit == 0;
    final address = _define(
      StaticCall(target, [...arguments, _define(IntLiteral(uncaught ? 1 : 0))]),
    );
    _require(address, .argument, 'ArgumentError');
    return address;
  }

  /// Evaluate actual arguments before entering the external function.
  /// The first successful resolution retains its library for the duration
  /// of the command. Never hoist loading above a branch or another effect.
  ValueId _boundCall(
    ExecutableElement target,
    ArgumentList list,
    ({Declaration resolver, String slot, ForeignPrototype prototype}) binding,
  ) {
    final args = _foreignArguments(target.type, list);
    final slot = _define(ForeignSlot(binding.slot));
    final cached = _define(ReadCell(slot, 0));
    final address = _choose(cached, () => cached, () {
      final value = _resolveAsset(binding.resolver, []);
      _define(WriteCell(slot, 0, value));
      return value;
    });
    return _invokeForeign(
      list.parent as Expression,
      address,
      binding.prototype,
      args,
    );
  }

  List<ValueId> _foreignArguments(FunctionType dart, ArgumentList list) {
    final parameters = dart.formalParameters;
    if (parameters.length != list.arguments.length) throw const _OutsideSlice();
    final args = <ValueId>[];
    for (final (i, arg) in list.arguments.indexed) {
      final type = parameters[i].type;
      if (arg is! Expression ||
          _kind(arg) != _valueType(type) ||
          !element.library.typeSystem.isSubtypeOf(arg.staticType!, type)) {
        throw const _OutsideSlice();
      }
      args.add(_expression(arg));
    }
    return args;
  }

  ValueId _invokeForeign(
    Expression site,
    ValueId address,
    ForeignPrototype prototype,
    List<ValueId> args,
  ) {
    final id = _define(ForeignCall(address, prototype, args));
    if (prototype.result.storage.format == .aggregate) {
      (_nativeResults ??= {})[id] = site;
    }
    return id;
  }

  ValueId _loadNative(_Place place) =>
      _define(ForeignRead(place.base, place.offset, place.type));

  /// Evaluate the receiver and index once before the right operand.
  /// Nested field selections keep viewing the enclosing storage.
  _Place? _place(Expression node, Element? setter) {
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
      final storage = sources.foreign!.storage(type.typeArguments.single);
      if (storage == null || _kind(receiver) != _Value.nativeAddress) {
        throw const _OutsideSlice();
      }
      var ptr = _expression(receiver);
      if (index == null) {
        if (!const {'value', 'ref'}.contains(access?.displayName)) {
          throw const _OutsideSlice();
        }
      } else {
        if (!_int(index.staticType)) throw const _OutsideSlice();
        if (index case IntegerLiteral(value: final i?)
            when i >= 0 && i <= 0x7fffffff ~/ storage.bytes) {
          return (base: ptr, offset: i * storage.bytes, type: storage);
        }
        final i = _expression(index);
        final offset = _define(
          IntMultiply(i, _define(IntLiteral(storage.bytes))),
        );
        ptr = _define(IntAdd(ptr, offset));
      }
      return (base: ptr, offset: 0, type: storage);
    }
    if (access is! PropertyAccessorElement ||
        access.variable is! FieldElement ||
        _valueType(type) != _Value.aggregate) {
      return null;
    }
    final field = sources.foreign!.field(access.variable as FieldElement);
    if (field == null || _kind(receiver) != _Value.aggregate) {
      throw const _OutsideSlice();
    }
    final parent = _place(receiver, null);
    return (
      base: parent?.base ?? _expression(receiver),
      offset: (parent?.offset ?? 0) + field.$1,
      type: field.$2,
    );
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
        for (final v in mirInputs(op).where(origins.containsKey)) {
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
