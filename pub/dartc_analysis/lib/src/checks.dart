import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'failure.dart';
import 'ids.dart';
import 'inference.dart';
import 'libraries.dart';
import 'program.dart';
import 'rules/annotation_rules.dart';
import 'rules/constant_rules.dart';
import 'rules/constructor_rules.dart';
import 'rules/declaration_rules.dart';
import 'rules/extension_type_rules.dart';
import 'rules/library_rules.dart';
import 'rules/member_rules.dart';
import 'rules/native_rules.dart';
import 'rules/supertype_rules.dart';
import 'typed_body.dart';

/// Finds what the language does not allow in whole libraries.
final class Checks(final Program _program) {
  Declarations get _declarations => _program.declarations;
  late final _supertypes = SupertypeRules(_program);
  late final _shapes = DeclarationRules(_program);
  late final _annotations = AnnotationRules(_program);
  late final _constants = ConstantRules(_program);
  late final _constructors = ConstructorRules(_program);
  late final _extensionTypes = ExtensionTypeRules(_program);
  late final _libraries = LibraryRules(_program);
  late final _members = MemberRules(_program);
  late final _natives = NativeRules(_program);

  /// The failures in [library]: at most one for each statement of a body, and
  /// one for each declaration without them.
  List<ProgramFailure> failuresIn(Library library) {
    final failures = <ProgramFailure>[];
    final end = _declarations.endOf(library.id);
    for (var i = library.id.index; i < end; i++) {
      try {
        _check(DeclarationId(i), failures);
      } on ProgramFailure catch (failure) {
        failures.add(failure);
      }
    }
    return failures;
  }

  void _check(DeclarationId id, List<ProgramFailure> failures) {
    if (_declarations.kind(id) == .library) {
      _libraries.check(_declarations.libraryOf(id));
      return _annotations.checkLibrary(_declarations.libraryOf(id));
    }
    _shapes.check(id);
    if (_declarations.kind(id).hasMembers) {
      if (_declarations.kind(id).isClass) {
        _supertypes.check(ClassId(id.index));
        _constructors.checkClass(ClassId(id.index));
        _natives.check(ClassId(id.index));
        if (_declarations.kind(id) == .extensionType) {
          _extensionTypes.check(ClassId(id.index));
        }
      }
      _members.check(id);
      return _annotations.checkMembers(id);
    }
    if (!_declarations.kind(id).hasBody) return;
    if (_declarations.kind(id) == .constructor) _constructors.check(id);
    _program.members.typeOf(id);
    final body = _bodyOf(id, failures);
    if (body == null) return;
    if (_declarations.kind(id) == .constructor) {
      _constructors.checkTarget(id, body);
    }
    _constants.check(id, body);
  }

  /// The types in the body of [id], or null if it has [failures]. What is
  /// behind a statement with one is looked at without it.
  TypedBody? _bodyOf(DeclarationId id, List<ProgramFailure> failures) {
    final skipped = <Node>{};
    while (true) {
      final inference = Inference(_program, id, skipped: skipped);
      try {
        final body = inference.infer();
        return skipped.isEmpty ? body : null;
      } on ProgramFailure catch (failure) {
        // Outside of a statement, the ones that were left out can be missing.
        final isFirst = skipped.isEmpty, isOutside = inference.failed.isNone;
        if (isFirst || !isOutside) failures.add(failure);
        if (isOutside || skipped.length == _most) return null;
        skipped.add(inference.failed);
      }
    }
  }

  /// How many failures of one body are enough to tell.
  static const _most = 20;
}
