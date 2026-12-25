part of '../dartc_translation.dart';

/// The fields that take room in an object of [element].
Iterable<FieldElement> _instanceFields(InterfaceElement element) =>
    element.fields.where((f) => !f.isStatic && !f.isAbstract && !f.isExternal);

/// What a program is compiled from: its own libraries, the entry first, and the
/// `dart:` libraries that have bodies here, with what they import from
/// `package:dartc_libraries`.
///
/// Each is there in the order in which the ones before lead to it.
LibrarySources sourcesOf(LibraryElement root) {
  final own = _reachedFrom([root], (library) => !library.file.isSystem);
  return (
    own: own.toList(),
    standard: {
      for (final library in _reachedFrom(own, (_) => true))
        if (library.file.isSystem) library,
    },
  );
}

/// [roots] and every library that they lead to through those that [follows].
Set<LibraryElement> _reachedFrom(
  Iterable<LibraryElement> roots,
  bool Function(LibraryElement) follows,
) {
  final seen = {...roots}, reached = [...seen];
  for (var i = 0; i < reached.length; i++) {
    final Library(:imports, :exports) = reached[i].file;
    reached.addAll(
      [...imports, ...exports]
          .map((other) => roots.first.model.library(other.library))
          .where(follows)
          .where(seen.add),
    );
  }
  return seen;
}

typedef LibrarySources = ({
  List<LibraryElement> own,
  Set<LibraryElement> standard,
});
