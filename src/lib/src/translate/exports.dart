import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import 'builder.dart';
import 'conversions.dart';
import 'native_values.dart';
import 'scope.dart';
import 'types.dart';

/// Makes what does the work of exported functions.
final class ExportTable(final ProgramScope _scope) {
  final _functions = <String, HirFunction>{};

  /// What does their work, by their names.
  Map<String, HirFunction> get functions => _functions;

  /// Emits the remaining C adapters in the legacy calling convention.
  void add(CExport<SourceUnit> export) {
    _functions[export.name] = _make(export, export.signature);
  }

  HirFunction _make(CExport<SourceUnit> export, NativeSignature signature) {
    final name = export.name, element = export.element, unit = export.unit;
    final passing = passingOf(signature, _scope.natives.types.target);
    final function = HirFunction('export $name', const [.integer, .integer]);
    final target = _scope.functionOf(element)!;
    _scope.schedule(function, () {
      final builder = FunctionBuilder(unit, function, const []);
      final values = NativeValues(_scope, builder);
      final conversions = Conversions(_scope, builder);
      final [block, stack] = builder.inputs;
      final result = builder.call(
        HirCall(target, [
          for (final (i, type) in signature.parameters.indexed)
            conversions.coerce(
              values.load(
                block,
                passing.parameters[i],
                type,
                element.formalParameters[i].type,
                stack: stack,
              ),
              target.parameters[i],
            ),
        ]),
      );
      if (result != null && signature.result is! NativeVoid) {
        final type = valueType(element.returnType)!;
        values.storeResult(
          block,
          passing.result,
          signature.result,
          conversions.coerce(result, type),
        );
      }
      builder.finish();
    });
    return function;
  }
}
