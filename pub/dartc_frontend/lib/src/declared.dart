part of '../dartc_frontend.dart';

/// The declaration that MIR calls [element] by.
Declaration declarationOf(ExecutableElement element) {
  if (element is LocalFunctionElement) {
    final owner = element.owner;
    final parent = declarationOf(
      owner is PropertyInducingElement
          ? owner.getter
          : owner as ExecutableElement,
    );
    return Declaration(
      library: parent.library,
      name: '${parent.name}.closure@${element.nth}',
    );
  }
  final member = switch (element) {
    ConstructorElement() when element.name != 'new' =>
      'new:${element.displayName}',
    GetterElement() => 'get:${element.displayName}',
    SetterElement() => 'set:${element.displayName}',
    _ => element.displayName,
  };
  return Declaration(
    library: '${element.library.uri}',
    name: switch (element.enclosingElement) {
      final InterfaceElement owner when element is! ConstructorElement =>
        '${owner.name}.$member',
      ExtensionElement(:final library) && final owner =>
        'extension${library.extensions.indexOf(owner)}.$member',
      _ => member,
    },
  );
}

bool _hasReceiver(ExecutableElement e) =>
    e.enclosingElement is InstanceElement && !e.isStatic;

extension on LibraryMir {
  /// Asks for everything that [uri] declares, for the kinds of its declaration.
  void _askAll(String uri) {
    final library = [
      ...libraries.own,
      ...libraries.standard,
    ].where((l) => '${l.uri}' == uri).firstOrNull;
    if (library == null) return;
    void add(ExecutableElement e) {
      if (e.isExternal ||
          e is ConstructorElement && e.enclosingElement is EnumElement ||
          e is! PropertyAccessorElement &&
              e.body.isNone &&
              e is! ConstructorElement) {
        return;
      }
      _Field? place;
      if (e case PropertyAccessorElement(:final variable?)) {
        if (!(_nonlocal(variable) || variable.isLate)) return;
        if (!_nonlocal(variable)) {
          final owner = e.enclosingElement;
          if (owner is! ClassElement || owner.typeParameters.isNotEmpty) return;
          place = _objects
              .plainAt(owner)
              .fields[_FieldOf(variable as FieldElement)];
          if (place == null) return;
        }
        if (variable.isConst) return;
      } else if (e is PropertyAccessorElement && e.body.isNone) {
        return;
      }
      final parameters = _Routine._parametersOf(e);
      final own = [for (final p in parameters) p.own.type];
      final routine = _Routine(
        e,
        ownTypes(parameters, shapesOf(parameters, own)),
        place: place,
      );
      for (final r in [
        routine,
        if (e is ConstructorElement && !e.isFactory && _hasStatements(e))
          routine.body,
      ]) {
        try {
          if (!_supports(r)) continue;
          final limits = _limitsOf(r);
          if (limits.any((k) => k == null)) continue;
          _request(r, [for (final k in limits) k!]);
        } on _OutsideSlice {
          continue;
        }
      }
    }

    void any(Element m) {
      if (m is ExecutableElement) add(m);
      if (m is PropertyInducingElement && m is! FormalParameterElement) {
        add(m.getter);
        if (m.setter case final s?) add(s);
      }
    }

    for (final e in [
      ...library.classes,
      ...library.enums,
      ...library.mixins,
      ...library.extensions,
      ...library.declarations.whereType<ExtensionTypeElement>(),
    ]) {
      e.members.forEach(any);
      if (e is ClassElement && e.constructors.isEmpty) {
        // A class without a constructor has one all the same.
        if (e.getConstructor('new') case final made?) any(made);
      }
    }
    library.declarations.forEach(any);
  }

  /// Asks for the members that generic classes and mixins in [touched] have for
  /// the objects of the program.
  void _ownMembers(Set<String> touched) {
    void ask(_Routine routine) {
      final e = routine.element;
      if (!_supports(routine)) return;
      final limits = _limitsOf(routine);
      if (limits.contains(null)) return;
      if (e.body.isNone && e is! PropertyAccessorElement) return;
      _request(routine, [for (final k in limits) k!]);
    }

    List<DartType> typesOf(ExecutableElement e, List<DartType> own) {
      final parameters = _Routine._parametersOf(e);
      final types = [...own, for (final p in e.typeParameters) p.own.type];
      return ownTypes(parameters, shapesOf(parameters, types));
    }

    for (final c in _objects.created.toList()) {
      for (final MapEntry(key: _FieldOf(:field, :nth), value: place)
          in c.fields.entries) {
        if (!touched.contains('${field.library.uri}')) continue;
        final own = c.layers
            .firstWhere(
              (l) => l.type.element == field.enclosingElement && l.nth == nth,
            )
            .type
            .typeArguments;
        if (!field.isLate) continue;
        for (final e in [field.getter, ?field.setter]) {
          ask(_Routine(e, typesOf(e, own), nth: nth, place: place));
        }
      }
      for (final (:type, :nth) in c.layers) {
        final element = type.element;
        if (element.typeParameters.isEmpty && element is! MixinElement ||
            !touched.contains('${element.library.uri}')) {
          continue;
        }
        for (final e in element.members) {
          if (e is! ExecutableElement || e is ConstructorElement) continue;
          if (e.isStatic || e.body.isNone || e.isExternal) continue;
          ask(_Routine(e, typesOf(e, type.typeArguments), nth: nth));
        }
      }
    }
  }
}
