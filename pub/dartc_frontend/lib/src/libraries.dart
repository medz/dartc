part of '../dartc_frontend.dart';

/// The fields that take room in an object of [element].
Iterable<FieldElement> _instanceFields(InterfaceElement element) =>
    element.fields.where(
      (f) =>
          !f.isStatic &&
          !f.isOriginGetterSetter &&
          !f.isAbstract &&
          !f.isExternal,
    );

/// The `dart:` libraries that have bodies here, with what they import from
/// `package:dartc_libraries`, and how to read the files of one.
typedef StandardSources = ({
  Set<LibraryElement> libraries,
  Future<List<CompilationUnit>> Function(LibraryElement) read,
});

typedef _ConstructorSource = ({
  FunctionBody? body,
  List<ConstructorInitializer> initializers,
});

/// The declarations in the files read so far. Those of the program come
/// first. A `dart:` library is read when a body of it is built.
final class _Declarations(
  Iterable<CompilationUnit> units,
  final StandardSources? _standard,
) {
  final functions = <ExecutableElement, FunctionDeclaration>{};
  final methods = <ExecutableElement, MethodDeclaration>{};
  final variables = <VariableElement, VariableDeclaration>{};
  final constructors = <ConstructorElement, _ConstructorSource>{};

  /// The instance variables that each class declares.
  final fields = <InterfaceElement, List<VariableDeclaration>>{};
  final _read = <LibraryElement>{};

  this {
    units.forEach(_add);
  }

  Set<LibraryElement> get standard => _standard?.libraries ?? const {};

  /// Whether the files of [library] are here or never will be.
  bool complete(LibraryElement library) =>
      !standard.contains(library) || _read.contains(library);

  Future<void> read(LibraryElement library) async {
    if (complete(library)) return;
    (await _standard!.read(library)).forEach(_add);
    _read.add(library);
  }

  void _add(CompilationUnit unit) {
    for (final node in unit.declarations) {
      switch (node) {
        case FunctionDeclaration():
          functions[node.declaredFragment!.element] = node;
        case TopLevelVariableDeclaration(variables: final group):
          _addVariables(group);
        case ClassDeclaration(:final body, :final namePart):
          _addClass(node.declaredFragment!.element, body.members, namePart);
        case EnumDeclaration(:final body, :final namePart):
          _addClass(node.declaredFragment!.element, body.members, namePart);
        case MixinDeclaration(:final body):
          _addClass(node.declaredFragment!.element, body.members, null);
        case ExtensionTypeDeclaration(:final body, :final namePart):
          _addClass(node.declaredFragment!.element, body.members, namePart);
        case ExtensionDeclaration(:final body):
          _addMembers(body.members);
        default:
          break;
      }
    }
  }

  void _addVariables(VariableDeclarationList group) {
    for (final node in group.variables) {
      variables[node.declaredFragment!.element] = node;
    }
  }

  void _addClass(
    InterfaceElement element,
    List<ClassMember> members,
    ClassNamePart? namePart,
  ) {
    if (namePart case final PrimaryConstructorDeclaration c) {
      constructors[c.declaredFragment!.element] = (
        body: c.body?.body,
        initializers: c.body?.initializers ?? const [],
      );
    }
    fields[element] = _addMembers(members);
  }

  /// Gives the instance variables among [members].
  List<VariableDeclaration> _addMembers(List<ClassMember> members) {
    final own = <VariableDeclaration>[];
    for (final m in members) {
      switch (m) {
        case MethodDeclaration():
          methods[m.declaredFragment!.element] = m;
        case ConstructorDeclaration(:final body, :final initializers):
          constructors[m.declaredFragment!.element] = (
            body: body,
            initializers: initializers,
          );
        case FieldDeclaration(:final fields, :final isStatic):
          _addVariables(fields);
          if (!isStatic) own.addAll(fields.variables);
        default:
          break;
      }
    }
    return own;
  }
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
