import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/source.dart';

import 'constant_table.dart';
import 'types.dart';

/// What the runtime has for programs.
final class RuntimeLinks(
  final SourceProgram _program,
  final LibraryElement _core,
  final HirClass Function(InterfaceElement element) _createdClass,
  final ConstantTable _constants,
) {
  final _exhaustions = <String, HirFunction>{};
  final _heapClasses = <String, ClassElement>{};
  HirConstObject? _emptyTrace;

  /// Functions made here.
  Iterable<HirFunction> get functions => _exhaustions.values;

  /// Whether [library] is part of the runtime, which does not check the stack.
  static bool isRuntime(LibraryElement library) =>
      '${library.uri}'.startsWith('dart:_heap');

  /// What the runtime calls what [element] does, if it asks the environment.
  static String? environmentFunction(ConstructorElement element) {
    final name = element.name!, owner = element.enclosingElement;
    if (!owner.library.isDartCore || !name.endsWith('Environment')) return null;
    final rest = '${name[0].toUpperCase()}${name.substring(1)}';
    return '${owner.displayName.toLowerCase()}$rest';
  }

  LibraryElement library(String uri) => _libraryIfReached(uri)!;

  /// The library at [uri], if the program reaches it.
  LibraryElement? _libraryIfReached(String uri) => _libraries[uri];

  late final _libraries = {
    for (final SourceLibrary(:element) in _program.sdk)
      '${element.uri}': element,
  };

  late final _heap = _libraries.values.where(isRuntime).toList();

  LibraryElement get async => library('dart:async');

  /// What lets work be done later, each of which needs the event loop.
  late final List<ExecutableElement> schedulers = [
    async.methodForRole('scheduleImmediate'),
    async.getTopLevelFunction('_registerEvents')!,
  ];

  /// The method that can request an immediate kill, if isolates are reached.
  late final ExecutableElement? kill = _libraryIfReached('dart:isolate')
      ?.getClass('Isolate')
      ?.getMethod('kill');

  /// What sets the code that the program ends with, if it can.
  late final ExecutableElement? setExitCode = _libraryIfReached('dart:io')
      ?.methodForRole('setExitCode');

  /// What gives `Uri.base`: `dart:io` if the program reaches it, as its
  /// overrides can give another directory, or else `dart:core`.
  TopLevelFunctionElement get _currentUri =>
      _libraryIfReached('dart:io')?.getTopLevelFunction('_currentUri') ??
      _core.getTopLevelFunction('_workingUri')!;

  /// The function type called [name], privately so in one of some libraries.
  FunctionType functionType(String name) =>
      (async.getTypeAlias('_$name') ??
                  library('dart:ffi').getTypeAlias('_$name'))!
              .aliasedType
          as FunctionType;

  /// The only function called [name], or privately so in one of some libraries.
  /// What the program gives the runtime is `external` there.
  TopLevelFunctionElement function(String name) {
    if (name == 'currentUri') return _currentUri;
    final found = [
      _core.getTopLevelFunction('_$name'),
      for (final uri in const ['async', 'typed_data', 'ffi', 'io', 'isolate'])
        _libraryIfReached('dart:$uri')?.getTopLevelFunction('_$name'),
      for (final library in _heap) library.getTopLevelFunction(name),
    ].nonNulls.where(_isDefined).toList();
    return found.length == 1
        ? found.single
        : throw StateError('The runtime has $name ${found.length} times.');
  }

  static bool _isDefined(TopLevelFunctionElement function) =>
      !function.isExternal ||
      '${function.library.uri}' == 'dart:_heap/program.dart';

  ClassElement heapClass(String name) => _heapClasses[name] ??= _heap
      .map((library) => library.getClass(name))
      .nonNulls
      .first;

  /// A function that throws a constant of the class called [name], as nothing
  /// more can be created then.
  HirFunction exhaustion(String name) => _exhaustions[name] ??= () {
    final target = _createdClass(_core.getClass(name)!);
    final block = HirBlock();
    final object = block.add(
      HirStatic(
        HirConstObject(target, {
          for (final field in target.fields) field: null,
        }),
      ),
    );
    block.end(HirThrow(object, block.add(_trace)));
    return HirFunction('throw $name', const [], null, false)..define([block]);
  }();

  /// The stack trace of what is thrown, which is empty yet.
  HirInstruction get _trace {
    final factory = _core
        .getClass('StackTrace')!
        .getNamedConstructor('fromString')!;
    final class_ = _createdClass(
      factory.redirectedConstructor!.enclosingElement,
    );
    return HirStatic(
      _emptyTrace ??= HirConstObject(class_, {
        class_.fields.single: _constants.text(''),
      }),
    );
  }
}
