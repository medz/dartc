import 'declarations.dart';
import 'failure.dart';
import 'ids.dart';
import 'inference.dart';
import 'libraries.dart';
import 'program.dart';

/// Finds what the language does not allow in whole libraries.
final class Checks(final Program _program) {
  Declarations get _declarations => _program.declarations;

  /// The failures in [library], at most one for each declaration.
  List<ProgramFailure> failuresIn(Library library) {
    final failures = <ProgramFailure>[];
    final end = _declarations.endOf(library.id);
    for (var i = library.id.index; i < end; i++) {
      try {
        _check(DeclarationId(i));
      } on ProgramFailure catch (failure) {
        failures.add(failure);
      }
    }
    return failures;
  }

  void _check(DeclarationId id) {
    if (!_declarations.kind(id).hasBody) return;
    _program.members.typeOf(id);
    Inference(_program, id).infer();
  }
}
