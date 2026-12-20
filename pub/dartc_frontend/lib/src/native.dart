part of '../dartc_frontend.dart';

bool _ffi(DartType? type, String name) =>
    type is InterfaceType &&
    type.element.name == name &&
    type.nullabilitySuffix == .none &&
    type.element.library.uri.toString() == 'dart:ffi';

bool _voidPointer(DartType type) =>
    type is InterfaceType &&
    _ffi(type, 'Pointer') &&
    _ffi(type.typeArguments.single, 'Void');

bool _nativeCallback(DartType type) =>
    type is InterfaceType &&
    _ffi(type, 'NativeFunction') &&
    _resourceFunction(type.typeArguments.single) == nativeFree;

// Both platform ABIs put a size_t or a pointer in the first integer
// argument register. Only the allocating call has a result word.
Declaration? _resourceFunction(DartType? type, {bool typedPointers = false}) {
  if (type is! FunctionType ||
      type.nullabilitySuffix != .none ||
      type.typeParameters.isNotEmpty ||
      type.formalParameters.length != 1 ||
      !type.formalParameters.single.isRequiredPositional) {
    return null;
  }
  bool pointer(DartType t) =>
      typedPointers ? _ffi(t, 'Pointer') : _voidPointer(t);
  final arg = type.formalParameters.single.type;
  if (pointer(type.returnType) && _ffi(arg, 'Size')) return nativeAllocate;
  if (_ffi(type.returnType, 'Void') && pointer(arg)) return nativeFree;
  return null;
}

extension on _Builder {
  // These exact process signatures pair allocation with release. A closed
  // command can provide the pair itself. Neither function address escapes.
  Declaration? _processSymbol(MethodInvocation call) {
    if (call.target case InstanceCreationExpression(:final constructorName)
        when _directConstructor(constructorName) &&
            _ffi(call.target!.staticType, 'DynamicLibrary') &&
            constructorName.element?.name == 'process') {
      if (call.argumentList.arguments case [
        SimpleStringLiteral(:final value),
      ]) {
        final types = call.typeArguments?.arguments;
        if (call.methodName.name == 'lookup' &&
            value == nativeFree.name &&
            _valueType(call.staticType) == _Value.nativeCallback) {
          return nativeFree;
        }
        if (call.methodName.name == 'lookupFunction' &&
            types != null &&
            types.length == 2) {
          final id = _resourceFunction(types.first.type);
          final result = _valueType(types.last.type);
          if (id != null &&
              id.name == value &&
              result == (id == nativeFree ? _Value.free : _Value.allocate)) {
            return id;
          }
        }
      }
    }
    return null;
  }

  ValueId _attachNative(ArgumentList list, ValueId owner, ValueId watched) {
    final token = list.arguments[1].argumentExpression;
    if (_kind(token) != _Value.nativeAddress) throw const _OutsideSlice();
    final address = _expression(token);
    ValueId? key, charge;
    for (final arg in list.arguments.skip(2)) {
      final value = arg.argumentExpression;
      if (arg is! NamedArgument) throw const _OutsideSlice();
      if (value is ast.NullLiteral) continue;
      switch (arg.name.lexeme) {
        case 'externalSize' when value is IntegerLiteral && value.value! >= 0:
          charge = _expression(value);
        case 'detach' when _kind(value) is _Instances:
          key = _expression(value);
        default:
          throw const _OutsideSlice();
      }
    }
    final callback = _define(ReadField(owner, 0));
    final detach = key ?? _define(NullLiteral());
    final bytes = charge ?? _define(IntLiteral(0));
    final entry = _define(NewInstance(sources._resource, 6, storage: .heap));
    _putReference(entry, resourceEntry.target, watched);
    _putReference(entry, resourceEntry.detach, detach);
    _putReference(entry, resourceEntry.owner, owner);
    _define(WriteField(entry, resourceEntry.callback, callback));
    _define(WriteField(entry, resourceEntry.token, address));
    _define(WriteField(entry, resourceEntry.charge, bytes));
    final retained = _define(
      StaticCall(registerResource, [
        entry,
      ], signature: const CallSignature(references: {0})),
    );
    return charge == null
        ? retained
        : _define(StaticCall(accountExternal, [charge]));
  }
}
