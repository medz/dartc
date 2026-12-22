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
    if (!executable) return null;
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
            _declared(call.staticType) == _Value.nativeCallback) {
          return nativeFree;
        }
        if (call.methodName.name == 'lookupFunction' &&
            types != null &&
            types.length == 2) {
          final id = _resourceFunction(types.first.type);
          final result = _declared(types.last.type);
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
}
