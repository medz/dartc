import 'value.dart';

/// A value that each object of a class holds.
///
/// One that [isFinal] is set once, before it is read.
final class HirField(
  final String name,
  final HirType type, {
  final bool isFinal = false,

  /// The slot's role in a weak reference, property or registration.
  final HirObserver? observer,

  /// Whether Dart stores describe all changes to this field.
  final bool hasKnownStores = false,
}) {
  bool get isWeak => type == .reference && observer != null;
}

enum HirObserver() {
  target,
  key,
  value,
  detach,
  owner,
  callback,
  token,
  charge,
}

/// How the collector treats the named observer slots.
enum HirWeakness() {
  references,
  properties,
  entries,
}

/// How an array holds one of its elements.
enum HirElement(
  final HirType type,

  /// The bytes it takes.
  final int size,
) {
  reference(.reference, 8),
  int8(.integer, 1),
  uint8(.integer, 1),
  int16(.integer, 2),
  uint16(.integer, 2),
  int32(.integer, 4),
  uint32(.integer, 4),
  int64(.integer, 8),
  float32(.float, 4),
  float64(.float, 8),
}

/// What objects hold besides their fields, as many as each of them says.
enum HirElements() {
  references,

  /// Bytes, which hold numbers of any kind.
  bytes,
}

/// How a Dart string constant stores its code units.
enum HirStringEncoding() {
  latin1,
  utf16,
}

/// A class whose objects hold its superclass's fields and [ownFields].
///
/// If it has [elements], its objects are arrays. It then has no subclasses and
/// at most one field.
final class HirClass(
  final String name,
  final HirClass? superclass,
  Iterable<HirField> ownFields, [
  final HirElements? elements,
  final HirWeakness? weakness,
  final HirStringEncoding? stringEncoding,

  /// Whether objects of this class keep their bytes outside the heap, so that
  /// their copies for other isolates are of another class.
  final bool isOutsideTypedData = false,

  /// The number that code compiled elsewhere reads from objects of this
  /// class, if it reads them.
  final int? fixedNumber,
]) {
  final List<HirField> ownFields = .unmodifiable(ownFields);

  /// Every field of an object, starting with the superclass's.
  late final List<HirField> fields = switch (superclass) {
    null => ownFields,
    final parent => .unmodifiable([...parent.fields, ...ownFields]),
  };
}

/// A question about the class of an object, told apart by itself.
final class HirTypeTest(final String name);

/// A member that calls look up in the class of their receiver.
///
/// [parameters] excludes the receiver. Selectors are told apart by themselves.
final class HirSelector(
  final String name,
  Iterable<HirType> parameters, [

  /// The type of the result, if there is one.
  final HirType? result,
]) {
  final List<HirType> parameters = .unmodifiable(parameters);
}
