import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

import 'constant.dart';
import 'functions.dart';
import 'model.dart';
import 'source.dart';
import 'types.dart';

part 'classes.dart';
part 'constructors.dart';
part 'executables.dart';
part 'variables.dart';

/// Something with a name in the sources of a program. There is one object for
/// each.
sealed class Element(final Model model) {
  String? get name;
  LibraryElement get library;
  Element? get enclosingElement;
  List<Constant> get annotations => const [];
}

final class LibraryElement(super.model, final Library file) extends Element {
  Uri get uri => file.uri;

  /// Whether programs know it by a name. The compiler has others for itself.
  bool get isInSdk =>
      file.isSystem && (uri.isScheme('dart') || uri.isScheme('dartc'));
  late final bool isForeign = '$uri' == 'dart:ffi';

  /// Whether the code here keeps no struct, union or array that it gets, so that
  /// these need no object for it.
  late final bool takesViews = isForeign || '$uri' == 'dartc:memory';
  late final bool isPrimitive =
      '$uri' == 'package:dartc_libraries/primitives.dart';
  late final bool isDartCore = identical(file, model.program.libraries.core);

  @override
  String? get name => null;
  @override
  LibraryElement get library => this;
  @override
  Element? get enclosingElement => null;

  /// The annotations in front of the first directive.
  @override
  late final List<Constant> annotations = () {
    final first = file.files.first, tree = first.tree;
    final directives = tree.leftPlace(first.unit);
    return tree.count(directives) == 0
        ? const <Constant>[]
        : model.annotationsIn(first, file.id, tree.itemNode(directives, 0));
  }();

  /// What is declared here outside of classes.
  late final List<Element> declarations = [
    for (final id in model.declarations.inside(file.id)) ?model.elementOf(id),
  ];

  late final classes = [...declarations.whereType<ClassElement>()];
  late final enums = [...declarations.whereType<EnumElement>()];
  late final mixins = [...declarations.whereType<MixinElement>()];
  late final extensions = [...declarations.whereType<ExtensionElement>()];
  late final _byName = {
    for (final e in declarations)
      if (e is! SetterElement) e.name: e,
  };

  /// What is declared here by [name] and is no setter.
  Element? operator [](String name) => _byName[name];

  T? _find<T>(String name) => switch (_byName[name]) {
    final T found => found,
    _ => null,
  };
  ClassElement? getClass(String name) => _find(name);
  EnumElement? getEnum(String name) => _find(name);
  TopLevelFunctionElement? getTopLevelFunction(String name) => _find(name);
}

/// A type parameter of a class or a function, or one that stands for it.
final class TypeParameterElement(super.model, final VariableId variable)
    extends Element {
  /// What declares it, if a source does.
  Element? owner;

  @override
  late final String name = model.text(model.types.nameOf(variable));
  @override
  LibraryElement get library => owner!.library;
  @override
  Element? get enclosingElement => owner;

  /// This parameter where all types share the code for it, numbers too, if it
  /// is one that others stand for.
  late final TypeParameterElement any = model.freshVariable('$name+', bound)
    ..some = this;

  /// The parameter that has this one as its [any].
  TypeParameterElement? some;

  /// The parameter in a source that this stands for.
  TypeParameterElement? source;

  /// Whether this can stand for a type with code of its own.
  bool get isAny => some != null || this == model.anyType.element;

  /// Whether the code of what declares this is the same for all types.
  late final bool isShared = switch (owner) {
    final ExecutableElement function => model.sharing.shares(function),
    final ExtensionElement around => model.sharing.sharesExtension(around),
    final ExtensionTypeElement around => model.sharing.sharesExtension(around),
    _ => false,
  };

  late final DartType type = model.type(model.types.variable(variable));
  late final DartType bound = model.type(model.types.boundOf(variable));

  /// This parameter in the instance whose code is built. No source names it,
  /// so to resolve a type twice changes nothing.
  TypeParameterElement get own => _renamed(0);

  /// This parameter in the object that a test looks at, which can be another
  /// instance of the same class or function.
  TypeParameterElement get held => _renamed(1);

  /// This parameter in the object that a call enters. A test of an argument
  /// can compare it with that of another instance.
  TypeParameterElement get entered => _renamed(2);

  final _others = List<TypeParameterElement?>.filled(3, null);

  /// A new parameter for this one, whose bound names the [nth] of those that
  /// stand for the parameters beside it.
  TypeParameterElement _renamed(int nth) {
    if (_others[nth] case final known?) return known;
    final types = model.types, name = types.nameOf(variable);
    final result = _others[nth] = model.variable(types.addVariables([name]))
      ..source = this;
    final all = [...bound.variables];
    final others = [for (final p in all) p._renamed(nth).type];
    types.setBound(result.variable, substitute(bound, all, others).id);
    return result;
  }
}
