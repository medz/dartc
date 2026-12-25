import 'package:dartc_syntax/dartc_syntax.dart';

import 'ids.dart';

/// Which of the values with the type of a space are in it.
sealed class const Restriction();

final class const Unrestricted() extends Restriction;

/// The value of an enum by its number, or `true` or `false`.
final class const OnlyConstant(final Object value) extends Restriction;

/// The lists with [length] elements, or with at least so many.
final class const OnlyLength(final int length, {required final bool hasRest})
    extends Restriction;

/// What a part of a value is found by.
sealed class const SpaceKey();

/// A getter of an object or a field of a record.
final class const MemberKey(
  final NameId name, {

  /// The extension type that has it, or nothing for what the value itself has.
  final TypeId of = TypeId.none,
}) extends SpaceKey {
  @override
  bool operator ==(Object other) =>
      other is MemberKey && other.name == name && other.of == of;

  @override
  int get hashCode => name.index;
}

/// The element [index] of a list, or that many elements before its end.
final class const ElementKey(final int index, {required final bool isFromEnd})
    extends SpaceKey {
  @override
  bool operator ==(Object other) =>
      other is ElementKey &&
      other.index == index &&
      other.isFromEnd == isFromEnd;

  @override
  int get hashCode => index * 2 + (isFromEnd ? 1 : 0);
}

/// The elements of a list without [first] at its start and [last] at its end.
final class const RestKey(final int first, final int last) extends SpaceKey {
  @override
  bool operator ==(Object other) =>
      other is RestKey && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(first, last);
}

/// Values of one type of which the parts are in other spaces. Where a union of
/// spaces is wanted, it is a list of them.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/exhaustiveness.md#L272-L375)
final class const Space(
  final TypeId type, {
  final Restriction restriction = const Unrestricted(),
  final Map<SpaceKey, List<Space>> parts = const {},
}) {
  bool get isWhole => restriction is Unrestricted && parts.isEmpty;
}
