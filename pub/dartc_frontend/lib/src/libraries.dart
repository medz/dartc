part of '../dartc_frontend.dart';

Iterable<FieldElement> _instanceFields(InterfaceElement element) => element
    .fields
    .where((f) => !f.isStatic && !f.isOriginGetterSetter && !f.isAbstract);

/// Keep enumeration in tag order for dispatch and the shared layout table.
List<ClassDeclaration> _classOrder(Iterable<CompilationUnit> units) {
  final nodes = units
      .expand((u) => u.declarations.whereType<ClassDeclaration>())
      .toList();
  (InterfaceElement?, int) shape(ClassDeclaration node) {
    final element = node.declaredFragment!.element;
    final base = element.supertype;
    if (base == null || base.isDartCoreObject) return (null, 0);
    return (base.element, _instanceFields(element).length);
  }

  final order = ClassTag.order(nodes.map(shape).toList());
  return [for (final i in order) nodes[i]];
}

/// Resolves independent entry points in one analyzer session. Only imported
/// libraries are shared. Each entry starts with its own reachable set.
final class LibraryResolver(final AnalysisSession _session) {
  final _imports = <LibraryElement, ResolvedLibraryResult>{};

  /// The entry library first, then the other libraries outside the SDK with
  /// their parts. Returns null for a non-library entry point.
  Future<List<ResolvedLibraryResult>?> resolve(String path) async {
    final first = await _session.getResolvedLibrary(path);
    if (first is! ResolvedLibraryResult) return null;
    final own = [first];
    final seen = {first.element};
    for (var i = 0; i < own.length; i++) {
      for (final next in _reachedBy(own[i].element)) {
        if (!next.isInSdk && seen.add(next)) {
          own.add(_imports[next] ??= await _resolve(next));
        }
      }
    }
    return own;
  }

  Future<ResolvedLibraryResult> _resolve(LibraryElement library) async {
    final result = await _session.getResolvedLibraryByElement(library);
    return result is ResolvedLibraryResult
        ? result
        : throw StateError('Unresolved library ${library.uri}.');
  }

  static Iterable<LibraryElement> _reachedBy(LibraryElement library) => [
    for (final fragment in library.fragments) ...fragment.importedLibraries,
    ...library.exportedLibraries,
  ];

  /// The URIs of the SDK libraries reached by this program.
  static Set<String> neededOfSdk(List<ResolvedLibraryResult> own) {
    final pending = [for (final library in own) library.element];
    final seen = {...pending};
    while (pending.isNotEmpty) {
      for (final next in _reachedBy(pending.removeLast())) {
        if (seen.add(next)) pending.add(next);
      }
    }
    return {
      for (final library in seen)
        if (library.isInSdk) '${library.uri}',
    };
  }
}
