import 'package:dartc_syntax/dartc_syntax.dart';

import 'algebra.dart';
import 'annotations.dart';
import 'bounds.dart';
import 'constants/constant_values.dart';
import 'declarations.dart';
import 'declaring.dart';
import 'exhaustiveness.dart';
import 'headers.dart';
import 'ids.dart';
import 'inference.dart';
import 'libraries.dart';
import 'lookup.dart';
import 'members.dart';
import 'promotable.dart';
import 'rewriting.dart';
import 'run_time.dart';
import 'scopes.dart';
import 'type_texts.dart';
import 'types.dart';

/// A program with everything that is known of its declarations.
final class Program(
  final Sources sources,
  final Uri root, {
  final bool Function(Uri source)? _skipsBodies,

  /// What an earlier reading left.
  final Reading? _reading,
}) {
  final Names names = _reading?.names ?? Names();
  final types = Types();
  late final Libraries libraries = readLibraries(
    sources,
    names,
    root,
    reading: _reading,
    skipsBodies: _skipsBodies,
  );
  late final Declarations declarations = declare(names, libraries);
  late final scopes = Scopes(names, declarations);
  late final headers = Headers(
    names,
    types,
    declarations,
    scopes,
    libraries.core,
  );
  late final Members members = Members(
    names,
    types,
    declarations,
    headers,
    initialType: initialType,
  );
  late final lookup = Lookup(this);
  late final texts = TypeTexts(names, types, declarations);
  late final bounds = Bounds(this);
  late final promotable = Promotable(this);
  late final sealed = Sealed(this);
  late final constants = ConstantValues(this);
  late final annotations = Annotations(this);

  Algebra get algebra => headers.algebra;

  /// What can be asked about types when the program runs. Those that are asked
  /// about have no extension types in them.
  late final runTime = Algebra(types, RunTimeHierarchy(headers, members));

  final _coreClasses = <String, ClassId>{};

  /// The class [name] of the core library.
  ClassId coreClass(String name) => _coreClasses[name] ??= ClassId(
    scopes.find(libraries.core.files.first, names.add(name)).index,
  );

  /// The function of the core library that compares objects.
  late final DeclarationId identity = scopes.find(
    libraries.core.files.first,
    names.add('identical'),
  );

  /// The class [name] of the library that has futures.
  ClassId asyncClass(String name) => _coreClasses[name] ??= ClassId(
    scopes.find(declarations.fileOf(headers.future), names.add(name)).index,
  );

  final _renewed = <DeclarationId, (VariableId, List<TypeId>)>{};

  /// Type parameters like those of a declaration, to be solved for.
  (VariableId, List<TypeId>) renewed(DeclarationId id) => _renewed[id] ??= () {
    final (first, count) = headers.variablesOf(id);
    return types.renew(first, count);
  }();

  /// Type parameters in the place of those of functions, to be solved for.
  final _opened = <TypeId, (VariableId, List<TypeId>)>{};

  (VariableId, List<TypeId>) opened(TypeId function) =>
      _opened[function] ??= types.openFunction(function);

  /// The names of the operators that are members.
  late final Map<Kind, NameId> operators = {
    for (final (kind, text) in const [
      (Kind.equal, '=='),
      (Kind.notEqual, '=='),
      (Kind.less, '<'),
      (Kind.greater, '>'),
      (Kind.lessEqual, '<='),
      (Kind.greaterEqual, '>='),
      (Kind.or, '|'),
      (Kind.xor, '^'),
      (Kind.and, '&'),
      (Kind.shiftLeft, '<<'),
      (Kind.shiftRight, '>>'),
      (Kind.shiftRightUnsigned, '>>>'),
      (Kind.add, '+'),
      (Kind.subtract, '-'),
      (Kind.multiply, '*'),
      (Kind.divide, '/'),
      (Kind.modulo, '%'),
      (Kind.truncatingDivide, '~/'),
    ])
      kind: names.add(text),
  };

  /// The type of the variable [id] by its initializer.
  TypeId initialType(DeclarationId id) => Inference(this, id).initialType();
}
