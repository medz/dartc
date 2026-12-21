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
    if (init is InstanceCreationExpression &&
        _ffi(variable.type, 'DynamicLibrary')) {
      // An OS handle may be shared by distinct opens. Only aliases of
      // this Dart object share its slot. Zero denotes a closed library.
      final handle = _open(init);
      final library = _define(NewCells(1));
      _define(WriteCell(library, 0, handle));
      _bind(variable, _Value.nativeLibrary, library);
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
        [SimpleStringLiteral(:final value)] ||
        [
          SimpleStringLiteral(:final value),
          NamedArgument(argumentExpression: BooleanLiteral()),
        ] => value,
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

  ValueId _open(InstanceCreationExpression init) {
    final constructor = init.constructorName;
    if (!_ffi(init.staticType, 'DynamicLibrary') ||
        !_directConstructor(constructor)) {
      throw const _OutsideSlice();
    }
    final path = switch ((
      constructor.element?.name,
      init.argumentList.arguments,
    )) {
      ('open', [SimpleStringLiteral(:final value)]) => _cString(value),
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

  ValueId _cString(String name, {Declaration? signature}) {
    if (name.contains('\x00')) throw const _OutsideSlice();
    final service = signature?.name == name ? signature : null;
    return _define(ForeignName(name, service: service));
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
            arguments: [SimpleStringLiteral(:final value)],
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
      final name = _cString(value, signature: nativeFree);
      return _resolve(findSymbol, handle, name);
    }
    return null;
  }

  ValueId? _foreignExpression(Expression node) {
    if (_inspects) {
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
      if (node.typeArguments != null ||
          argumentList.arguments.length != prototype.arguments.length) {
        throw const _OutsideSlice();
      }
      final address = _expression(fn);
      final arguments = <ValueId>[];
      final parameters = (fn.staticType as FunctionType).formalParameters;
      for (final (i, arg) in argumentList.arguments.indexed) {
        if (arg is! Expression ||
            _kind(arg) != _valueType(parameters[i].type) ||
            !element.library.typeSystem.isSubtypeOf(
              arg.staticType!,
              parameters[i].type,
            )) {
          throw const _OutsideSlice();
        }
        arguments.add(_expression(arg));
      }
      final id = _define(ForeignCall(address, prototype, arguments));
      if (prototype.result.storage.format == .aggregate) {
        (_nativeResults ??= {})[id] = node;
      }
      return id;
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

/// Each aggregate-producing call has a private result area in its frame.
/// A subsequent iteration may reuse it after reading its arguments, only
/// if no view of the earlier result can still be observed. Propagate views
/// through fields and block parameters, then intersect them with live words.
/// The two sets grow by at most one pair per site or block and SSA value.
ValueId? _overwrittenView(MirFunction body, Iterable<ValueId> sites) {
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
        if (op is ForeignCall && live.any((v) => origins[v]!.contains(id))) {
          return id;
        }
        for (final v in mirInputs(op).where(origins.containsKey)) {
          if (op is WriteCell || op is WriteField) return origins[v]!.first;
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
