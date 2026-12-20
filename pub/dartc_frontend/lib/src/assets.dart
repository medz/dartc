part of '../dartc_frontend.dart';

extension on _Builder {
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
    if (id == null && _kind(source) != _Value.argument ||
        id != null && id.contains('\x00')) {
      throw const _OutsideSlice();
    }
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
}
