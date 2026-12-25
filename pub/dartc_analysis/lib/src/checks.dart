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
    final body = Inference(_program, id).infer();
    if (_declarations.kind(id) == .constructor) {
      _constructors.checkTarget(id, body);
    }
    _constants.check(id, body);
  }
}
