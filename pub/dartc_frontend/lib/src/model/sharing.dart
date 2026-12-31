import 'package:dartc_analysis/dartc_analysis.dart';

import 'elements.dart';
import 'model.dart';
import 'shapes.dart';
import 'types.dart';

/// How much of a program its type arguments share. Numbers and booleans have
/// code of their own, and so does each combination of them, which some programs
/// have millions of, or no end of.
/// Once there are too many, the program is read again with less code of its own.
final class Sharing() {
  /// How many combinations of type arguments a declaration has at most. A class
  /// with two parameters stays below that: each can be one of twelve, the four
  /// scalar types with null and without it, `Null`, `Never`, a type whose values
  /// are references and one that can be any of these.
  static const limit = 160;

  /// The same where a source names each of the types, unless a function calls
  /// itself with ever larger ones.
  static const named = 1000;

  /// How often a program is read again for some of its functions. After that
  /// all of them share their code.
  static const _attempts = 8;

  /// What a compiler for tests shares from the start: `types`, `records` or
  /// `all`.
  static const _always = String.fromEnvironment('dartc.shares');
  static const _allTypes = _always == 'types' || _always == 'all';

  /// Whether a record of scalars has code of its own as a type argument.
  bool keepsRecords = _always != 'records' && _always != 'all';

  final _members = <DeclarationId>{};
  int _times = 0;

  /// Whether the code of anything is the same for all types.
  bool get isAsked => _allTypes || _times > 0;

  /// Whether all type arguments of [function], and of the functions in it, have
  /// the same code.
  bool shares(ExecutableElement function) =>
      isAsked &&
      canShare(function) &&
      (_allTypes ||
          _times > _attempts ||
          _members.contains(_idOf(_memberAround(function))));

  /// Whether all types can share the code of [function]. The libraries have
  /// functions that hold values by their type. No object is needed to call them,
  /// or they pass storage on, which programs cannot name. Others
  /// find the layout of memory in a type.
  bool canShare(ExecutableElement function) {
    bool isRaw(DartType type) =>
        type is InterfaceType && type.element.library.isPrimitive;
    final member = _memberAround(function);
    if (!member.library.file.isSystem) return true;
    return switch (member) {
      ConstructorElement() || TopLevelFunctionElement() => false,
      ExecutableElement(:final returnType, :final formalParameters) =>
        !member.isStatic &&
            !member.isExternal &&
            !member.typeParameters.any(isLayout) &&
            !_tellsLayout(member.enclosingElement as InstanceElement) &&
            !isRaw(returnType) &&
            !formalParameters.any((p) => isRaw(p.type)),
      _ => true,
    };
  }

  /// The same for those of [around], which is an extension or an extension type.
  bool sharesExtension(InstanceElement around) =>
      isAsked &&
      !_tellsLayout(around) &&
      (_allTypes || _times > _attempts || _members.contains(around.id));

  /// Whether the libraries find the layout of memory in an argument of [around].
  bool _tellsLayout(InstanceElement around) =>
      around.library.file.isSystem && around.typeParameters.any(isLayout);

  /// Reads the program again where no record has code of its own, if any has.
  void shareRecords() {
    if (!keepsRecords) return;
    keepsRecords = false;
    throw TooManyShapes();
  }

  /// Reads the program again where the type arguments of [functions] share code,
  /// and if [sharesRecords] all records too.
  Never share(
    Iterable<ExecutableElement> functions, {
    bool sharesRecords = false,
  }) {
    if (sharesRecords) keepsRecords = false;
    _times++;
    for (final function in functions) {
      final member = _memberAround(function);
      _members.add(_idOf(member));
      final owner = member.enclosingElement;
      if (owner is ExtensionElement || owner is ExtensionTypeElement) {
        _members.add((owner as InstanceElement).id);
      }
    }
    throw TooManyShapes();
  }

  /// The function or the variable of a library or of a class that [function]
  /// is in. All combinations of what is around a local function are its own, so
  /// they are decided together.
  static Element _memberAround(ExecutableElement function) {
    Element e = function;
    while (e is LocalFunctionElement) {
      e = e.owner;
    }
    return e;
  }

  static DeclarationId _idOf(Element member) => switch (member) {
    DeclaredFunction(:final id) || PropertyInducingElement(:final id) => id,
    _ => throw ArgumentError.value(member),
  };
}

/// The program needs more code than [Sharing] allows and has to be read again.
final class TooManyShapes() implements Exception;

/// What [read] gives for the elements of [program], which are new ones each time
/// that it has to share more.
T readShared<T>(Program program, T Function(Model model) read) {
  final sharing = Sharing();
  while (true) {
    try {
      return read(Model(program, sharing));
    } on TooManyShapes {
      // What it decided is in there.
    }
  }
}
