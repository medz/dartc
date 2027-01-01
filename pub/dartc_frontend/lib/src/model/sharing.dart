import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart' show NameId;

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

  /// What there is to share in [program] after what was [found] in an earlier
  /// one.
  static Sharing _after(SharedCode found, Program program) {
    final result = Sharing()
      ..keepsRecords = found._keepsRecords
      .._times = found._times;
    final all = program.declarations;
    for (var i = 0; found._keys.isNotEmpty && i < all.length; i++) {
      final id = DeclarationId(i);
      if (found._names.contains(all.name(id)) &&
          found._keys.contains(SharedCode._keyOf(all, id))) {
        result._members.add(id);
      }
    }
    return result;
  }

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

  /// Reads the program again where the type arguments of [functions] share code.
  Never share(Iterable<ExecutableElement> functions) {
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

/// What a [Sharing] decided, in names that hold for the program after it
/// changed.
final class SharedCode() {
  var _keepsRecords = Sharing().keepsRecords;
  int _times = 0;
  var _keys = const <String>{};

  /// The names in [_keys]. Few others have to be written.
  var _names = const <NameId>{};

  static String _keyOf(Declarations all, DeclarationId id) {
    final owner = all.ownerOf(id);
    final around = owner.isNone ? '' : all.name(owner);
    return '${all.libraryOf(id).uri} $around ${all.name(id)} ${all.kind(id)}';
  }

  void _take(Sharing sharing, Program program) {
    _keepsRecords = sharing.keepsRecords;
    _times = sharing._times;
    _keys = {
      for (final id in sharing._members) _keyOf(program.declarations, id),
    };
    _names = {for (final id in sharing._members) program.declarations.name(id)};
  }
}

/// What [read] gives for the elements of [program], which are new ones each time
/// that it has to share more. It starts with what is [found] to share, and adds
/// to that.
T readShared<T>(
  Program program,
  T Function(Model model) read, {
  SharedCode? found,
}) {
  final sharing = found == null ? Sharing() : Sharing._after(found, program);
  while (true) {
    try {
      final result = read(Model(program, sharing));
      found?._take(sharing, program);
      return result;
    } on TooManyShapes {
      // What it decided is in there.
    }
  }
}
