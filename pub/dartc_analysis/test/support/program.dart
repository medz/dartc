import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

/// A program with everything that is known of its declarations.
final class AnalyzedProgram(final Sources sources, final Uri root) {
  final reading = Reading();
  Names get names => reading.names;
  final types = Types();
  late final libraries = readLibraries(
    sources,
    reading,
    root,
    skipsBodies: (_) => true,
  );
  late final declarations = declare(names, libraries);
  late final scopes = Scopes(names, declarations);
  late final headers = Headers(
    names,
    types,
    declarations,
    scopes,
    libraries.core,
  );
  late final members = Members(
    names,
    types,
    declarations,
    headers,
    initialType: (_) => TypeId.unknown,
  );
  late final texts = TypeTexts(names, types, declarations);
}
