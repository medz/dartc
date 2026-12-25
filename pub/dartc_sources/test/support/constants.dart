import 'package:dartc_analysis/dartc_analysis.dart' show ConstantKind;
import 'package:dartc_sources/dartc_sources.dart';

/// The texts and conditions among the constants that the entry library of
/// [program] declares, by their names.
Map<String, Object?> constantsOf(Program program) {
  final tables = program.tables, all = tables.constants.constants;
  return {
    for (final id in tables.scopes.givenBy(program.library))
      if (tables.declarations.kind(id) == .variable)
        tables.names.text(tables.declarations.name(id)): switch (tables
            .constants
            .of(id)) {
          final value => switch (all.kind(value)) {
            .text => all.textOf(value),
            ConstantKind.trueValue => true,
            ConstantKind.falseValue => false,
            _ => null,
          },
        },
  };
}
