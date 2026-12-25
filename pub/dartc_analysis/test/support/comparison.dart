import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_sources/dartc_sources.dart' as old;

import 'disk.dart';
import 'program.dart';
import 'reference.dart';

/// Holds the declarations of the program at [root] against those that the
/// analyzer sees. The texts tell the types that differ.
Future<({int same, List<String> different})> compareDeclarations(
  DiskSources sources,
  Uri root,
) async {
  final program = AnalyzedProgram(sources, root);
  final reference = await old.Program.load(
    root.toFilePath(),
    old.StandardLibraries.read(sources.checkout),
  );
  final expected = _Expected(sources);
  final (:own, :standard, read: _) = reference.sources;
  <LibraryElement>{...own, ...standard}.forEach(expected.library);
  await reference.close();
  final actual = _typesOf(program);
  final different = [
    for (final key in {...actual.keys, ...expected.types.keys})
      if (actual[key] != '_' && actual[key] != expected.types[key])
        '$key: ${actual[key]} instead of ${expected.types[key]}',
  ];
  final same = actual.keys.where((key) => actual[key] == expected.types[key]);
  return (same: same.length, different: different);
}

/// The types of all declarations with a name, as texts, by their sources and
/// names.
Map<String, String> _typesOf(AnalyzedProgram program) {
  final AnalyzedProgram(:names, :declarations, :headers, :members, :texts) =
      program;
  final types = <String, String>{};
  for (var i = 1; i < declarations.length; i++) {
    final id = DeclarationId(i), owner = declarations.ownerOf(id);
    if (declarations.nodeOf(id).isNone) continue;
    final isNamed =
        declarations.kind(owner) == .library ||
        declarations.name(owner) != .none;
    if (declarations.name(id) == .none || !isNamed) continue;
    final uri = declarations.fileOf(id).uri;
    final around = declarations.kind(owner) == .library
        ? ''
        : '${names.text(declarations.name(owner))}.';
    final name = '$uri $around${names.text(declarations.name(id))}';
    final modifiers = declarations.modifiers(id);
    switch (declarations.kind(id)) {
      case .extension:
        types['$name extension'] = texts.of(headers.extendedBy(id));
      case .alias:
        types['$name alias'] = texts.of(headers.thisType(id));
      case final kind when kind.isClass:
        final above = headers.supertypesOf(ClassId(i));
        types['$name class'] = _sorted(above.map(texts.of));
      case final kind:
        final what = switch (kind) {
          .constructor => 'constructor',
          .function when modifiers.has(.setter) => 'setter',
          .function when !modifiers.has(.getter) => 'function',
          _ => 'value',
        };
        types['$name $what'] = texts.of(members.typeOf(id));
    }
  }
  return types;
}

String _sorted(Iterable<String> types) =>
    ({'Object', ...types}.toList()..sort()).join(', ');

final class _Expected(final DiskSources _sources) {
  final types = <String, String>{};
  final _texts = ReferenceTexts();

  void library(LibraryElement library) {
    for (final variable in library.topLevelVariables) {
      if (variable.isOriginDeclaration) {
        _add(variable, '', 'value', variable.type);
      }
    }
    _accessors([...library.getters, ...library.setters], '');
    for (final function in library.topLevelFunctions) {
      _add(function, '', 'function', function.type);
    }
    for (final alias in library.typeAliases) {
      _add(alias, '', 'alias', alias.aliasedType);
    }
    <InstanceElement>[
      ...library.classes,
      ...library.mixins,
      ...library.enums,
      ...library.extensionTypes,
      ...library.extensions,
    ].forEach(_members);
  }

  void _members(InstanceElement type) {
    // The members of extensions without a name would be mixed up.
    if (type.name == null) return;
    final owner = '${type.name}.';
    if (type is ExtensionElement) {
      _add(type, '', 'extension', type.extendedType);
    }
    if (type is InterfaceElement) {
      _enter(type, '', 'class', _sorted(type.allSupertypes.map(_texts.of)));
      for (final constructor in type.constructors) {
        if (constructor.isOriginDeclaration) {
          _add(constructor, owner, 'constructor', constructor.type);
        }
      }
    }
    for (final field in type.fields) {
      if (!field.isOriginGetterSetter) _add(field, owner, 'value', field.type);
    }
    _accessors([...type.getters, ...type.setters], owner);
    for (final method in type.methods) {
      _add(method, owner, 'function', method.type);
    }
  }

  void _accessors(Iterable<PropertyAccessorElement> accessors, String owner) {
    for (final accessor in accessors) {
      if (!accessor.isOriginDeclaration) continue;
      accessor is SetterElement
          ? _add(
              accessor,
              owner,
              'setter',
              accessor.formalParameters.single.type,
            )
          : _add(accessor, owner, 'value', accessor.returnType);
    }
  }

  void _add(Element element, String owner, String what, DartType type) =>
      _enter(element, owner, what, _texts.of(type));

  void _enter(Element element, String owner, String what, String type) {
    final path = element.firstFragment.libraryFragment!.source.fullName;
    final inLibraries = path.split('/dartc/lib/');
    final uri = path.startsWith('/dartc/lib/')
        ? _sources.libraries.resolve(inLibraries.last)
        : Uri.file(path);
    final isNegation =
        element is MethodElement &&
        element.name == '-' &&
        element.formalParameters.isEmpty;
    final name = isNegation ? 'unary-' : element.name;
    types['$uri $owner$name $what'] = type;
  }
}
