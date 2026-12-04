import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_provider.dart';
import 'package:dartc_compiler/hir.dart';

import 'builder.dart';
import 'scope.dart';
import 'types.dart';

/// Adds conversions between the representations of values, and tests of types.
final class Conversions(
  final ProgramScope _scope,
  final FunctionBuilder _builder,
) {
  TypeProvider get types => _builder.library.typeProvider;

  /// The value that [value] is, represented as [to].
  ///
  /// Where an object has to become a number, it is one.
  HirValue coerce(HirValue value, HirType to) {
    if (value.type == to) return value;
    if (to == .reference) return _box(value);
    if (value.type != .reference) {
      throw StateError('A ${value.type} is no $to.');
    }
    final field = _scope.boxClass(to).fields.single;
    return _builder.add(HirUnbox(field, value));
  }

  /// What [coerce] gives where a test before shows that [value] is so
  /// represented, or that this does not run.
  HirValue narrow(HirValue value, HirType to) =>
      value.type == to || value.type == .reference || to == .reference
      ? coerce(value, to)
      : _builder.placeholder(to);

  /// Calls [target] with [arguments], each represented as it takes them.
  HirValue? call(HirFunction target, Iterable<HirValue> arguments) =>
      _builder.call(
        HirCall(target, [
          for (final (i, argument) in arguments.indexed)
            coerce(argument, target.parameters[i]),
        ]),
      );

  HirValue _box(HirValue value) {
    if (value is HirConst) {
      return _builder.add(HirStatic(_scope.boxOf(value.value)));
    }
    if (value.type == .boolean) {
      return _builder.choose(
        value,
        .reference,
        () => _builder.add(HirStatic(_scope.boxOf(true))),
        () => _builder.add(HirStatic(_scope.boxOf(false))),
      );
    }
    return _builder.call(HirBox(_scope.boxClass(value.type!), value))!;
  }

  /// [left], or what [right] gives if that is null, represented as [type].
  HirValue ifNull(
    AstNode node,
    HirType type,
    HirValue left,
    HirValue Function() right,
  ) {
    if (left.type != .reference) return coerce(left, type);
    final exit = _builder.join(node, type);
    _builder.branch(
      isNull(left),
      () => _builder.jump(exit, right()),
      () => _builder.jump(exit, coerce(left, type)),
    );
    return _builder.enter(exit)!;
  }

  HirValue isNull(HirValue value) =>
      _builder.add(HirCompare(.equal, value, _builder.add(HirNull())));

  HirValue _not(HirValue value) => _builder.add(HirUnary(.not, value));

  /// Whether [value] is of [declared], or null if that cannot be tested yet.
  ///
  /// The static type of [value], if it is given, can spare the tests for null
  /// and for integers without an object.
  HirValue? isInstance(HirValue value, DartType declared, {DartType? from}) {
    final type = declared.extensionTypeErasure;
    HirValue constant(bool value) => _builder.add(HirConst(value));
    if (isTop(type)) return constant(true);
    if (value.type != .reference) {
      if (type is InterfaceType && plainType(type.element) == value.type) {
        return constant(true);
      }
      final exact = switch (value.type!) {
        .integer => types.intType,
        .float => types.doubleType,
        _ => types.boolType,
      };
      if (isOpen(type)) return isInstance(coerce(value, .reference), type);
      return constant(_builder.library.typeSystem.isSubtypeOf(exact, type));
    }
    if (type is NeverType) {
      return type.nullabilitySuffix == .question
          ? isNull(value)
          : constant(false);
    }
    if (type.isDartCoreNull) return isNull(value);
    if (!_isPlain(type)) {
      if (valueType(type) == null) return null;
      final wanted = _scope.typeValue(_builder, type);
      if (wanted == null) return null;
      return _builder.call(
        HirCall(_scope.runtime('isInstance'), [value, wanted]),
      );
    }
    if (type.isDartCoreObject) return _not(isNull(value));
    final test = _scope.testOf(classOf(type)!);
    final system = _builder.library.typeSystem;
    final known = from is DynamicType ? null : from?.extensionTypeErasure;
    // Only a type that int is of, or one that is not of a class, holds integers.
    final mayBeInteger =
        known is! InterfaceType || system.isSubtypeOf(types.intType, known);
    HirValue present() =>
        _builder.add(HirIsInstance(test, value, mayBeInteger: mayBeInteger));
    if (known != null && system.isNonNullable(known)) return present();
    return _builder.choose(
      isNull(value),
      .boolean,
      () => constant(type.nullabilitySuffix == .question),
      present,
    );
  }

  /// Whether [value], which is null or of [type] as its static type says, is
  /// of [type]. Only null is tested, as [type] may include it or not.
  HirValue? _isInstanceIfNull(HirValue value, DartType type) {
    var isTested = true;
    final fits = _builder.choose(isNull(value), .boolean, () {
      final test = isInstance(value, type);
      isTested = test != null;
      return test ?? _builder.add(HirConst(false));
    }, () => _builder.add(HirConst(true)));
    return isTested ? fits : null;
  }

  /// Whether the class of an object tells if it is of [type].
  static bool _isPlain(DartType type) =>
      type is InterfaceType &&
      classOf(type) != null &&
      type.typeArguments.every(isTop);

  /// Throws unless those of [parameters] that can be anything else are within
  /// their bounds. What is given for them has to be known.
  ///
  /// If [owner] is given, only its type arguments can be others.
  void checkBounds(List<TypeParameterElement> parameters, {Element? owner}) {
    for (final parameter in parameters) {
      final bound = parameter.bound;
      if (bound == null || isTop(bound)) continue;
      if (owner != null && !mentions(bound, owner)) continue;
      final type = parameter.instantiate(nullabilitySuffix: .none);
      _builder.call(
        HirCall(_scope.runtime('checkBound'), [
          _scope.typeValue(_builder, type)!,
          _scope.typeValue(_builder, bound)!,
          _builder.add(_scope.text(parameter.name!)),
        ]),
      );
    }
  }

  /// [value], of type [from], as one of type [to], or null if that cannot be
  /// tested yet.
  ///
  /// Throws an error ending with [ending] where it is not.
  HirValue? cast(
    HirValue value,
    DartType from,
    DartType to, {
    String ending = '',
  }) {
    final representation = valueType(to);
    if (representation == null) return null;
    final system = _builder.library.typeSystem;
    final source = from.extensionTypeErasure, target = to.extensionTypeErasure;
    final isStatic = from is! DynamicType;
    if (isStatic && system.isSubtypeOf(source, target)) {
      return coerce(value, representation);
    }
    final onlyNull =
        isStatic && system.isSubtypeOf(system.promoteToNonNull(source), target);
    if (!onlyNull && value.type == .reference && isOpen(to)) {
      final orNull = to.nullabilitySuffix == .question;
      final wanted = _scope.typeValue(
        _builder,
        orNull ? system.promoteToNonNull(to) : to,
      );
      if (wanted == null) return null;
      // Only the running program knows the type, so the runtime does it all.
      _builder.call(
        HirCall(_scope.runtime('castTo'), [
          value,
          wanted,
          _builder.add(_scope.text(ending)),
          _builder.add(HirConst(orNull)),
        ]),
      );
      return narrow(value, representation);
    }
    final fits = onlyNull
        ? _isInstanceIfNull(value, to)
        : isInstance(value, to, from: from);
    if (fits == null) return null;
    _builder.unless(fits, () {
      // The name of an open type is known only when the program runs.
      final isKnown = !isOpen(to);
      _builder.call(
        HirCall(_scope.runtime(isKnown ? 'throwCast' : 'throwCastTo'), [
          coerce(value, .reference),
          isKnown
              ? _builder.add(_scope.text(describeType(to)))
              : _scope.typeValue(_builder, to)!,
          _builder.add(_scope.text(ending)),
        ]),
      );
    });
    return narrow(value, representation);
  }
}
