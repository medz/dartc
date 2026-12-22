part of 'convert.dart';

/// Thrown for an object that has no form in JSON.
class JsonUnsupportedObjectError(
  final Object? unsupportedObject, {

  /// What the conversion to an object with a form threw.
  final Object? cause,

  /// The text up to the object.
  final String? partialResult,
}) extends Error {
  @override
  String toString() {
    final reason = cause == null
        ? 'Converting object to an encodable object gave another object'
        : 'Converting object to an encodable object failed';
    return '$reason: ${Error.safeToString(unsupportedObject)}';
  }
}

/// Thrown for a list or map that contains itself.
class JsonCyclicError(super.unsupportedObject)
    extends JsonUnsupportedObjectError {
  @override
  String toString() => 'Cyclic error in JSON stringify';
}

const JsonCodec json = JsonCodec();

String jsonEncode(
  Object? object, {
  Object? Function(Object? nonEncodable)? toEncodable,
}) => json.encode(object, toEncodable: toEncodable);

dynamic jsonDecode(
  String source, {
  Object? Function(Object? key, Object? value)? reviver,
}) => json.decode(source, reviver: reviver);

/// Encodes numbers, Strings, bools, null, lists and maps as JSON.
final class const JsonCodec({
  final Object? Function(Object? key, Object? value)? _reviver,
  final Object? Function(dynamic object)? _toEncodable,
}) extends Codec<Object?, String> {
  new withReviver(dynamic Function(Object? key, Object? value) reviver)
    : this(reviver: reviver);

  @override
  dynamic decode(
    String encoded, {
    Object? Function(Object? key, Object? value)? reviver,
  }) => JsonDecoder(reviver ?? _reviver).convert(encoded);

  @override
  String encode(
    Object? input, {
    Object? Function(dynamic object)? toEncodable,
  }) => JsonEncoder(toEncodable ?? _toEncodable).convert(input);

  @override
  JsonEncoder get encoder => JsonEncoder(_toEncodable);

  @override
  JsonDecoder get decoder => JsonDecoder(_reviver);
}
