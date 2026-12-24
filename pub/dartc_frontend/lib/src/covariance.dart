part of '../dartc_frontend.dart';

/// That no object of the program has a type argument below [limit] for which
/// a value of the type [own] would not have the [type], which names that
/// argument as [variable]. Code that relies on it leaves out the check that a
/// covariant parameter needs, and is built again if an object denies it.
final class _Assumption(
  final TypeParameterElement variable,
  final DartType limit,
  final DartType own,
  final DartType type,
) {
  final users = <_Unit>{};
  bool holds = true;

  /// Whether this still holds where an object has the [argument].
  bool allows(DartType argument) {
    final system = variable.library!.typeSystem;
    final least = _isOpen(argument)
        ? leastOf(argument, variablesOf(argument), system)
        : argument;
    return !system.isSubtypeOf(least, limit) ||
        !_isOpen(argument) &&
            system.isSubtypeOf(own, substitute(type, [variable], [argument]));
  }
}

/// What the objects of the program have for their type arguments.
final class _Arguments(final LibraryMir sources) {
  this {
    final provider = sources._provider;
    for (final core in [
      provider.stringType,
      provider.intType,
      provider.doubleType,
    ]) {
      declare(core);
    }
  }

  /// What stands for a type parameter in shared code, which can become an
  /// argument of any class.
  final _shared = <DartType>{};

  /// What the declarations of the created classes say themselves.
  final _declared = <TypeParameterElement, Set<DartType>>{};

  final _assumptions =
      <(TypeParameterElement, DartType, DartType, DartType), _Assumption>{};

  /// By the parameter that they are about.
  final _about = <TypeParameterElement, List<_Assumption>>{};

  /// Whether [unit] can rely on the described [_Assumption].
  bool assume(
    _Unit unit,
    TypeParameterElement variable,
    DartType limit,
    DartType own,
    DartType type,
  ) {
    final key = (variable, limit, own, type);
    final assumption = _assumptions[key] ??= _assume(key);
    if (assumption.holds) assumption.users.add(unit);
    return assumption.holds;
  }

  _Assumption _assume(
    (TypeParameterElement, DartType, DartType, DartType) key,
  ) {
    final (variable, limit, own, type) = key;
    final result = _Assumption(variable, limit, own, type);
    result.holds = _shared
        .followedBy(_declared[variable] ?? const {})
        .every(result.allows);
    if (result.holds) (_about[variable] ??= []).add(result);
    return result;
  }

  /// Takes note of what [types] stand for in shared code.
  void share(Iterable<DartType> types) {
    for (final t in types) {
      if (_isExact(t) || _isVariable(t) || !_shared.add(t)) continue;
      for (final about in _about.values) {
        _test(about, t);
      }
    }
  }

  /// Takes note of the arguments that an object of [type] has.
  void declare(InterfaceType type) {
    for (final t in [type, ...type.allSupertypes]) {
      for (final (i, argument) in t.typeArguments.indexed) {
        final variable = t.element.typeParameters[i];
        if (_isVariable(argument) ||
            !(_declared[variable] ??= {}).add(argument)) {
          continue;
        }
        _test(_about[variable] ?? [], argument);
      }
    }
  }

  static bool _isVariable(DartType type) =>
      type is TypeParameterType && type.nullabilitySuffix == .none;

  void _test(List<_Assumption> assumptions, DartType argument) =>
      assumptions.removeWhere((a) {
        if (a.allows(argument)) return false;
        a.holds = false;
        sources._rebuild(a.users);
        a.users.clear();
        return true;
      });
}

extension on _Builder {
  /// Whether the [args] have what the parameters of each member require that
  /// the call can reach, though the static type of [receiver] can hide the
  /// type arguments that it has.
  /// [Covariance](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13358-L13372)
  bool _isProven(_Typed receiver, _Message message, List<_Argument> args) {
    final (:access, :name, library: from, :types, isOwn: _) = message;
    final type = receiver.type;
    if (args.isEmpty || type is! InterfaceType || _isOpen(type)) return false;
    final e = type.element
        .getInterfaceMember(
          .forLibrary(from, access == .setter ? '$name=' : name),
        )
        ?.baseElement;
    if (e == null || e is GetterElement) return false;
    final owner = type.asInstanceOf(e.enclosingElement as InterfaceElement)!;
    final slots = _argumentSlots(e, args.map((a) => a.name));
    if (slots == null) return false;
    bool fits(int i, _Typed value) {
      final type = substitute(
        e.formalParameters[i].type,
        e.typeParameters,
        types,
      );
      return _proves(
            value,
            substitute(type, owner.element.typeParameters, owner.typeArguments),
          ) &&
          _isTaken(value, type, owner);
    }

    return slots.indexed.every(
      (s) => s.$2 == null || fits(s.$1, args[s.$2!].value),
    );
  }

  /// Whether [value], which has the [type] that a member of [owner] requires,
  /// has it for all type arguments that the object can have.
  bool _isTaken(_Typed value, DartType type, InterfaceType owner) {
    final named = variablesOf(type), system = library.typeSystem;
    if (named.isEmpty) return true;
    final own =
        _coreType(value.kind) ??
        (_admitsNull(value.kind) || value.type == null
            ? value.type
            : system.promoteToNonNull(value.type!));
    if (named.length > 1 || own == null || _isOpen(own)) return false;
    final i = owner.element.typeParameters.indexOf(named.single);
    return i >= 0 &&
        sources._arguments.assume(
          _unit,
          named.single,
          owner.typeArguments[i],
          own,
          type,
        );
  }
}
