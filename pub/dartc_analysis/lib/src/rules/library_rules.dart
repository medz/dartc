import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../libraries.dart';
import '../program.dart';

/// Finds names that a library can not have, and imports that do not go
/// together.
final class LibraryRules(final Program _program) {
  Declarations get _declarations => _program.declarations;

  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20160-L20420)
  void check(Library library) {
    for (final file in library.files) {
      final behind = <NameId, Import>{};
      for (final import in file.imports) {
        final prefix = import.prefix;
        if (prefix == .none) continue;
        for (final slot in const [Slot.get, Slot.set]) {
          final key = _declarations.keyOf(prefix, library, slot);
          if (_declarations.find(library.id, key) == .none) continue;
          file.failAt(
            import.node,
            'prefix is already the name of a declaration',
          );
        }
        final other = behind[prefix] ??= import;
        if (other != import && (other.isDeferred || import.isDeferred)) {
          file.failAt(import.node, 'a deferred import needs its own prefix');
        }
        if (import.isDeferred) _checkDeferred(import);
      }
    }
  }

  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.7/static-extension-methods/feature-specification.md#L233)
  void _checkDeferred(Import import) {
    for (final id in _program.scopes.givenBy(import.library)) {
      if (_declarations.kind(id) == .extension &&
          import.gives(_declarations.name(id))) {
        import.file.failAt(
          import.node,
          'a deferred library cannot give extensions',
        );
      }
    }
  }
}
