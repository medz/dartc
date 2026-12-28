import 'package:dartc_ffi/dartc_ffi.dart'
    show
        NativeBoolean,
        NativeCompound,
        NativeFloating,
        NativeHandle,
        NativeInteger,
        NativePointer,
        NativeSignature,
        NativeType,
        NativeVoid;

import 'model/elements.dart';
import 'model/types.dart';
import 'native_types.dart';

/// What C calls with [native], unless the number of its parameters varies.
NativeSignature? fixedSignature(NativeTypes types, FunctionType native) {
  final signature = _plain(types, native);
  return signature?.fixedCount == null ? signature : null;
}

NativeSignature? _plain(NativeTypes types, FunctionType native) {
  if (native.isNullable ||
      native.typeParameters.isNotEmpty ||
      !native.formalParameters.every((p) => p.isRequiredPositional)) {
    return null;
  }
  final signature = types.signature(native);
  if (signature == null || signature.parameters.any((p) => p is NativeVoid)) {
    return null;
  }
  return signature;
}

/// Both declarations in a lookupFunction must describe the same call.
NativeSignature? lookupSignature(
  NativeTypes types,
  FunctionType native,
  FunctionType dart, {
  bool callback = false,
}) {
  final signature = callback
      ? fixedSignature(types, native)
      : _plain(types, native);
  final declared = [
    for (final p in native.formalParameters)
      ...switch (p.type) {
        InterfaceType(
          element: InterfaceElement(name: 'VarArgs'),
          typeArguments: [RecordType(:final positionalFields)],
        ) =>
          positionalFields.map((f) => f.type),
        final type => [type],
      },
  ];
  if (signature == null ||
      dart.isNullable ||
      dart.typeParameters.isNotEmpty ||
      signature.parameters.length != dart.formalParameters.length) {
    return null;
  }
  for (final (i, p) in dart.formalParameters.indexed) {
    if (!p.isRequiredPositional ||
        !holdsNative(signature.parameters[i], declared[i], p.type)) {
      return null;
    }
  }
  // A callback literal with no return expressions can infer Null. A C
  // caller discards that result. The reverse conversion cannot promise it.
  if (!(callback &&
          signature.result is NativeVoid &&
          dart.returnType.isDartCoreNull) &&
      !holdsNative(signature.result, native.returnType, dart.returnType)) {
    return null;
  }
  return signature;
}

/// Whether a value of [native] is one of [type] in Dart.
bool holdsNative(NativeType native, DartType declaration, DartType type) =>
    !declaration.isNullable &&
    (!type.isNullable || native is NativeHandle) &&
    switch (native) {
      // C has a handle for a value of any type.
      NativeHandle() => type is! VoidType,
      NativeVoid() => type is VoidType,
      NativeInteger() => type.isDartCoreInt,
      NativeBoolean() => type.isDartCoreBool,
      NativeFloating() => type.isDartCoreDouble,
      NativePointer() || NativeCompound() => declaration == type,
      _ => false,
    };
