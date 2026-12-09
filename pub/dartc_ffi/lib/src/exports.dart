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
      final signature = types.signature(native);
      if (signature == null || signature.fixedCount != null) {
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
        if (_fits(signature.parameters[i], parameter.type)) continue;
        reject('exporting a parameter of type ${parameter.type}');
      }
      final isVoid = signature.result is NativeVoid;
      if (!isVoid && !_fits(signature.result, function.returnType)) {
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

/// Reads the C interface directly from resolved analyzer units.
List<CExport<CompilationUnit>> readUnitExports(
  Iterable<CompilationUnit> units,
  NativeTypes types,
) => readCExports(units, (unit) => unit, (unit, node, reason) {
  final source = unit.declaredFragment!.source.fullName;
  final at = unit.lineInfo.getLocation(node.offset);
  throw UnsupportedError(
    '$source:${at.lineNumber}:${at.columnNumber}: Not supported yet: $reason.',
  );
}, types);

final _names = RegExp(r'^[A-Za-z_][A-Za-z_0-9]*$');

bool _isName(String name) => _names.hasMatch(name);

/// Whether a value of [native] is one of [type] in Dart.
bool _fits(NativeType native, DartType type) => switch (native) {
  NativeHandle() => false,
  NativeInteger() => type.isDartCoreInt,
  NativeBoolean() => type.isDartCoreBool,
  NativeFloating() => type.isDartCoreDouble,
  NativePointer() =>
    type is InterfaceType &&
        NativeTypes.isFfi(type.element) &&
        type.element.name == 'Pointer' &&
        type.nullabilitySuffix == .none,
  NativeCompound(:final name) =>
    type is InterfaceType &&
        type.element.displayName == name &&
        type.nullabilitySuffix == .none,
  _ => false,
};

/// A scalar export where the AArch64 C arguments and result occupy word registers.
/// A signed 32-bit C value must enter Dart through a sign extension.
typedef IntegerAbi = ({List<int> parameters, int result});

IntegerAbi? integerExportAbi(CExport<Object?> entry) {
  final native = entry.native;
  int? width(DartType t) => t is InterfaceType && NativeTypes.isFfi(t.element)
      ? switch (t.element.name) {
          'Int32' => 32,
          'Int64' => 64,
          _ => null,
        }
      : null;
  final result = width(native.returnType);
  if (result == null) return null;
  final parameters = <int>[];
  for (final p in native.formalParameters) {
    final bits = width(p.type);
    if (!p.isRequiredPositional || bits == null) return null;
    parameters.add(bits);
  }
  return (parameters: parameters, result: result);
}
