import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_driver/dartc_driver.dart' as ssa;

import 'builder.dart';
import 'captures.dart';
import 'classes.dart';
import 'constructor.dart';
import 'coroutine.dart';
import 'coroutines.dart';
import 'extension_constructor.dart';
import 'external.dart';
import 'levels.dart';
import 'members.dart';
import 'origins.dart';
import 'runtime_links.dart';
import 'scope.dart';
import 'statement.dart';
import 'types.dart';

/// The functions that sources declare, each translated once.
final class FunctionTable(
  final ProgramScope _scope,
  final Declarations _declarations,
) {
  final _functions = <(ExecutableElement, Level?), HirFunction>{};
  final _origins = Origins();
  final _mixinMembers = <ExecutableElement, Object>{};

  /// The functions, in the order they were made.
  List<HirFunction> get all => _all;
  final _all = <HirFunction>[];

  /// Whether [element] is part of the program.
  bool contains(ExecutableElement element) =>
      _functions.containsKey((element, _ownLevel(element)));

  /// The function of [element], which can be a member of a level.
  ///
  /// Members of a mixin have one for each class that they are mixed in.
  HirFunction of(ExecutableElement element, [Level? given]) {
    final level = given ?? _ownLevel(element);
    return _functions.putIfAbsent((element, level), () {
      final by = _origins.current;
      final owner = element.enclosingElement;
      final result = element.returnType;
      final isInitializer = isInitializerElement(element);
      final function = HirFunction(
        owner is InstanceElement
            ? '${owner.displayName}.${element.lookupName}'
            : element.displayName,
        [
          if (level != null) plainType(level.element) ?? .reference,
          if (isExtensionMember(element))
            valueType(extendedType(element)!) ??
                (throw _declarations.unsupported(
                  element,
                  'extending ${extendedType(element)}',
                )),
          if (takesExtensionTypes(element) != null) .reference,
          if (takesTypes(element) != null) .reference,
          for (final parameter in element.formalParameters)
            valueType(parameter.type) ??
                (throw _declarations.unsupported(
                  element,
                  'a parameter of type ${parameter.type}',
                )),
        ],
        isInitializer ||
                (result is VoidType || isNever(result)) &&
                    RuntimeLinks.isRuntime(element.library)
            ? null
            : valueType(result) ??
                  (throw _declarations.unsupported(
                    element,
                    'a result of type $result',
                  )),
        !RuntimeLinks.isRuntime(element.library),
        level?.isMixin == true ? _mixinMembers[element] ??= Object() : null,
        _declarations.pragmaOf(element, 'vm:never-inline') != null,
        _scope.linked?.imports[element],
      );
      _scope.schedule(function, () => _translate(element, level, by));
      _all.add(function);
      return function;
    });
  }

  /// The functions of declarations, with what declares each.
  Iterable<(Element, HirFunction)> get declared => [
    for (final MapEntry(key: (element, _), :value) in _functions.entries)
      (element, value),
  ];

  /// The level that a function works on objects of, if it is not a mixin's.
  Level? _ownLevel(ExecutableElement element) => hasReceiver(element)
      ? _scope.levelOf(element.enclosingElement as InterfaceElement)
      : null;

  void _translate(
    ExecutableElement element,
    Level? level,
    ExecutableElement? by,
  ) => _origins.within(element, by, () => _translateDeclared(element, level));

  void _translateDeclared(ExecutableElement element, Level? level) {
    final declared = _declarations[element];
    final owner = element.enclosingElement;
    final (unit, node) = declared ?? _declarations[owner as InterfaceElement]!;
    final function = _functions[(element, level)]!;
    if (_scope.linked case final linked?) {
      final transfer =
          element is TopLevelFunctionElement &&
          element.name == 'moveMemory' &&
          element.library.uri.toString() == 'dart:_internal';
      final target = transfer ? linked.transfer : linked.entries[element];
      if (target != null) return _forward(function, target);
    }
    final builder = FunctionBuilder(
      unit,
      function,
      element.formalParameters,
      userBody: !element.library.isInSdk,
      ownLevel: level,
      returnType: element.returnType,
      thisType: switch (owner) {
        _ when !isExtensionMember(element) => null,
        ExtensionTypeElement(:final thisType) => thisType,
        _ => extendedType(element),
      },
      typeOwners: [?takesExtensionTypes(element), ?takesTypes(element)],
      captures: _scope.capturesOf(declarationOf(node)),
      cellClass: _scope.cellClass,
    );
    final statements = StatementTranslator(_scope, builder);
    final isExternal = isExternalMember(element);
    if (isExternal && _scope.natives.define(builder, element)) {
      // It does only what C does.
    } else if (isExternal && !element.library.isInSdk) {
      // C has what it stands for.
      if (nativeAnnotation(variableOfAccessor(element) ?? element) != null) {
        throw _declarations.unsupported(element, 'this declaration for C');
      }
      throwExternal(_scope, builder, element);
    } else if (isInitializerElement(element)) {
      ConstructorTranslator(
        _scope,
        _declarations,
        builder,
        statements,
      ).initializer(element as ConstructorElement, node);
    } else if (owner is ExtensionTypeElement &&
        element is ConstructorElement &&
        !element.isFactory) {
      ExtensionConstructorTranslator(
        _scope,
        builder,
        statements,
      ).translate(owner, node);
    } else {
      final body = switch (node) {
        FunctionDeclaration(
          functionExpression: FunctionExpression(:final body),
        ) ||
        MethodDeclaration(:final body) ||
        ConstructorDeclaration(:final body) => body,
        _ => throw StateError('Unexpected declaration $node.'),
      };
      if (CoroutineKind.of(body) case final kind?) {
        CoroutineTranslator(
          _scope,
          builder,
        ).start(body, kind, element.returnType, element.formalParameters);
      } else {
        statements.body(body);
      }
    }
    builder.finish();
  }

  void _forward(HirFunction function, ssa.DartEntry target) {
    target.bindings.forEach(_scope.globalOf);
    final leaf = HirLeafFunction(
      target.symbol,
      function.parameters,
      function.result,
      [
        if (target.boxesIntegers) _scope.boxClass(.integer),
        for (final c in target.creates) _scope.createdClass(c),
      ],
      [for (final f in target.calls) _scope.functionOf(f)!],
    );
    final entry = HirBlock(function.parameters);
    entry.end(HirReturn(entry.add(HirCall(leaf, entry.parameters))));
    function.define([entry]);
  }
}
