import 'package:dartc_ffi/dartc_ffi.dart' show NativeSignature, NativeVoid;

import 'model/constant.dart';
import 'model/elements.dart';
import 'model/types.dart';
import 'native_signatures.dart';
import 'native_types.dart';

/// One validated public C entry.
typedef CExport = ({
  String name,
  TopLevelFunctionElement element,
  FunctionType native,
  NativeSignature signature,
});

/// What says that [element] is exported, if it is.
Constant? _exportAnnotation(Element element) => element.annotations
    .where(
      (value) => switch (value.type) {
        InterfaceType(:final element) =>
          element.name == 'Export' &&
              '${element.library.uri}' ==
                  'package:dartc/src/interop/annotation.dart',
        _ => false,
      },
    )
    .firstOrNull;

/// Resolves all exports of [libraries] together so custom names and collisions
/// agree across backends.
List<CExport> readCExports(
  Iterable<LibraryElement> libraries,
  Never Function(Element element, String what) unsupported,
  NativeTypes types,
) {
  final result = <String, CExport>{};
  for (final library in libraries) {
    for (final element in library.declarations) {
      if (element is InstanceElement &&
          element.members.any((e) => _exportAnnotation(e) != null)) {
        unsupported(element, 'exporting members');
      }
      final annotation = _exportAnnotation(element);
      if (annotation == null) continue;
      final export = _read(
        element,
        annotation,
        (what) => unsupported(element, what),
        types,
      );
      final name = export.name;
      if (result.containsKey(name)) {
        unsupported(element, "exporting '$name' twice");
      }
      result[name] = export;
    }
  }
  return [...result.values];
}

CExport _read(
  Element function,
  Constant annotation,
  Never Function(String what) reject,
  NativeTypes types,
) {
  final native = (annotation.type as InterfaceType).typeArguments.single;
  if (function is! TopLevelFunctionElement || native is! FunctionType) {
    reject('exporting this');
  }
  final name = annotation.field('symbol')?.text ?? function.name;
  final signature = fixedSignature(types, native);
  if (signature == null || signature.hasHandles) {
    reject('exporting a function of type $native');
  }
  final isPlain =
      function.typeParameters.isEmpty &&
      function.formalParameters.every((p) => p.isRequiredPositional) &&
      function.formalParameters.length == signature.parameters.length &&
      !function.isAsynchronous &&
      !function.isGenerator;
  if (!isPlain) reject('exporting this kind of function');
  for (final (i, parameter) in function.formalParameters.indexed) {
    final declared = native.formalParameters[i].type;
    if (!holdsNative(signature.parameters[i], declared, parameter.type)) {
      reject('exporting a parameter of type ${parameter.type}');
    }
  }
  // A C void entry discards the Dart result. In the opposite direction
  // a lookup must never manufacture a Dart result from a void call.
  if (signature.result is! NativeVoid &&
      !holdsNative(signature.result, native.returnType, function.returnType)) {
    reject('exporting a result of type ${function.returnType}');
  }
  if (!_names.hasMatch(name)) reject("exporting what is called '$name'");
  return (name: name, element: function, native: native, signature: signature);
}

final _names = RegExp(r'^[A-Za-z_][A-Za-z_0-9]*$');
