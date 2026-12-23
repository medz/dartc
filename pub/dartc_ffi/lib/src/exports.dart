import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import 'native_types.dart';
import 'types.dart';

/// One validated public C entry and its source location.
typedef CExport<T> = ({
  String name,
  TopLevelFunctionElement element,
  FunctionType native,
  NativeSignature signature,
  T unit,
  FunctionDeclaration node,
});

/// What says that [element] is exported, if it is.
DartObject? _exportAnnotation(Element element) {
  for (final annotation in element.metadata.annotations) {
    final value = annotation.computeConstantValue();
    final type = value?.type?.element;
    if (type?.name == 'Export' &&
        '${type?.library?.uri}' ==
            'package:dartc/src/interop/annotation.dart') {
      return value;
    }
  }
  return null;
}

/// Resolves all exports together so custom names and collisions agree across backends.
List<CExport<T>> readCExports<T>(
  Iterable<T> units,
  CompilationUnit Function(T) ast,
  Never Function(T, AstNode, String) unsupported,
  NativeTypes types,
) {
  final names = <String>{};
  final result = <CExport<T>>[];
  for (final unit in units) {
    for (final node in ast(unit).declarations) {
      final element = node.declaredFragment?.element;
      if (node is! FunctionDeclaration) {
        if (element is InstanceElement &&
            element.methods.any((e) => _exportAnnotation(e) != null)) {
          unsupported(unit, node, 'exporting members');
        }
        continue;
      }
      final function = node.declaredFragment!.element;
      final annotation = _exportAnnotation(function);
      if (annotation == null) continue;
      Never reject(String what) => unsupported(unit, node, what);
      final native = (annotation.type! as InterfaceType).typeArguments.single;
      if (function is! TopLevelFunctionElement || native is! FunctionType) {
        reject('exporting this');
      }
      final name =
          annotation.getField('symbol')?.toStringValue() ??
          function.displayName;
      final signature = _fixed(types, native);
      if (signature == null || signature.hasHandles) {
        reject('exporting a function of type $native');
      }
      final isPlain =
          function.typeParameters.isEmpty &&
          function.formalParameters.every((p) => p.isRequiredPositional) &&
          function.formalParameters.length == signature.parameters.length &&
          !node.functionExpression.body.isAsynchronous &&
          !node.functionExpression.body.isGenerator;
      if (!isPlain) reject('exporting this kind of function');
      for (final (i, parameter) in function.formalParameters.indexed) {
        if (_fits(
          signature.parameters[i],
          native.formalParameters[i].type,
          parameter.type,
        )) {
          continue;
        }
        reject('exporting a parameter of type ${parameter.type}');
      }
      // A C void entry discards the Dart result. In the opposite direction
      // a lookup must never manufacture a Dart result from a void call.
      if (signature.result is! NativeVoid &&
          !_fits(signature.result, native.returnType, function.returnType)) {
        reject('exporting a result of type ${function.returnType}');
      }
      if (!_isName(name)) reject("exporting what is called '$name'");
      if (!names.add(name)) reject("exporting '$name' twice");

      result.add((
        name: name,
        element: function,
        native: native,
        signature: signature,
        unit: unit,
        node: node,
      ));
    }
  }
  return result;
}

final _names = RegExp(r'^[A-Za-z_][A-Za-z_0-9]*$');

bool _isName(String name) => _names.hasMatch(name);

NativeSignature? _fixed(NativeTypes types, FunctionType native) {
  final signature = _plain(types, native);
  return signature?.fixedCount == null ? signature : null;
}

NativeSignature? _plain(NativeTypes types, FunctionType native) {
  if (native.nullabilitySuffix != .none ||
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
  final signature = callback ? _fixed(types, native) : _plain(types, native);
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
      dart.nullabilitySuffix != .none ||
      dart.typeParameters.isNotEmpty ||
      signature.parameters.length != dart.formalParameters.length) {
    return null;
  }
  for (final (i, p) in dart.formalParameters.indexed) {
    if (!p.isRequiredPositional ||
        !_fits(signature.parameters[i], declared[i], p.type)) {
      return null;
    }
  }
  // A callback literal with no return expressions can infer Null. A C
  // caller discards that result. The reverse conversion cannot promise it.
  if (!(callback &&
          signature.result is NativeVoid &&
          dart.returnType.isDartCoreNull) &&
      !_fits(signature.result, native.returnType, dart.returnType)) {
    return null;
  }
  return signature;
}

/// Whether a value of [native] is one of [type] in Dart.
bool _fits(NativeType native, DartType declaration, DartType type) =>
    declaration.nullabilitySuffix == .none &&
    (type.nullabilitySuffix == .none || native is NativeHandle) &&
    switch (native) {
      NativeHandle() => type.isDartCoreObject,
      NativeVoid() => type is VoidType,
      NativeInteger() => type.isDartCoreInt,
      NativeBoolean() => type.isDartCoreBool,
      NativeFloating() => type.isDartCoreDouble,
      NativePointer() || NativeCompound() => declaration == type,
      _ => false,
    };
