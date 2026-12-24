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

/// What a program is compiled from: its own libraries, the entry first, the
/// `dart:` libraries that have bodies here, with what they import from
/// `package:dartc_libraries`, and how to read the files of one.
typedef LibrarySources = ({
  List<LibraryElement> own,
  Set<LibraryElement> standard,
  List<CompilationUnit> Function(LibraryElement) read,
});

typedef _ConstructorSource = ({
  FunctionBody? body,
  List<ConstructorInitializer> initializers,
});

/// The declarations in the files read so far. Those of a library of the
/// program are read when one of them is asked for, and those of a `dart:`
/// library when a body of it is built.
final class _Declarations(final LibrarySources _sources) {
  late final functions = _Declared<FunctionDeclaration>(this);
  late final methods = _Declared<MethodDeclaration>(this);
  late final variables = _Declared<VariableDeclaration>(this);
  late final constructors = _Declared<_ConstructorSource>(this);

  /// The instance variables that each class declares.
  late final fields = _Declared<List<VariableDeclaration>>(this);
  final _read = <LibraryElement>{};

  List<LibraryElement> get own => _sources.own;

  Set<LibraryElement> get standard => _sources.standard;

  /// Whether the declarations of [library] are here or are read on demand.
  bool complete(LibraryElement library) =>
      !standard.contains(library) || _read.contains(library);

  void read(LibraryElement library) {
    if (_read.add(library)) _sources.read(library).forEach(_add);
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

/// Declarations of one kind by their elements.
final class _Declared<T>(final _Declarations _all) {
  final _known = <Element, T>{};

  T? operator [](Element element) {
    final library = element.library;
    if (library != null && _all.complete(library)) _all.read(library);
    return _known[element];
  }

  void operator []=(Element element, T node) => _known[element] = node;
}
