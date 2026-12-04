// What the language itself throws.
import 'dart:_heap/objects.dart' show isSubclassOfError, throwWith;
import 'dart:_heap/type_objects.dart'
    show RecordType, RuntimeType, TypeArguments, TypeList;
import 'dart:_heap/types.dart'
    show isInstance, isSubtype, nullable, objectTypeName, typeName;
import 'dart:_internal' show LateError, reportUncaught;

Never _throwDivisionByZero() => throw const IntegerDivisionByZeroException();

Never _throwNegativeShift(int amount) => throw ArgumentError(amount);

Never _throwNotFinite() => throw UnsupportedError('Infinity or NaN toInt');

Never _throwNull() =>
    throw _typeError('Null check operator used on a null value');

_TypeError _typeError(String message) => _TypeError._create('', 0, 0, message);

Never _throwCast(Object? value, String type, String ending) => throw _typeError(
  "type '${objectTypeName(value)}' is not a subtype of type "
  "'$type'$ending",
);

Never _throwCastTo(Object? value, RuntimeType type, String ending) =>
    _throwCast(value, typeName(type), ending);

/// Throws unless [value] is of [type], which only the running program knows,
/// or null if [orNull]: what is not null is of `T?` if it is of `T`.
///
/// Casts call it, so that each needs no more code than a call.
@pragma('vm:never-inline')
void _castTo(Object? value, RuntimeType type, String ending, bool orNull) {
  if (value == null && orNull ||
      (type is RecordType
          ? _isRecordOf(value, type)
          : isInstance(value, type))) {
    return;
  }
  _throwCastTo(value, orNull ? nullable(type) : type, ending);
}

/// Throws unless [type], which is given for the type parameter [name], is
/// within [bound].
void _checkBound(RuntimeType type, RuntimeType bound, String name) {
  if (isSubtype(type, bound)) return;
  throw _typeError(
    "type '${typeName(type)}' is not a subtype of type "
    "'${typeName(bound)}' of '$name'",
  );
}

Never _throwAssertion(
  String text,
  String uri,
  int line,
  int column,
  Object? message,
) => throw _AssertionError._create(text, uri, line, column, message);

Never _throwLate(String message) => throw LateError(message);

/// Calls the `noSuchMethod` of [receiver] for a method, a getter or a setter,
/// depending on [kind]. The last of [arguments] have [names].
Object? _missing(
  Object? receiver,
  int kind,
  String name,
  TypeArguments? types,
  List arguments,
  List names,
  String? found,
) {
  final count = arguments.length - names.length;
  final named = <Symbol, Object?>{};
  for (var i = 0; i < names.length; i++) {
    named[internal.Symbol.unvalidated(names[i])] = arguments[count + i];
  }
  final given = <Type>[];
  while (types != null) {
    switch (types) {
      case TypeList(:final head, :final tail):
        given.add(_newType(head));
        types = tail;
      case final RuntimeType head:
        given.add(_newType(head));
        types = null;
    }
  }
  final invocation = _InvocationMirror._withType(
    internal.Symbol.unvalidated(name),
    kind,
    List.unmodifiable(given),
    List.unmodifiable(arguments.take(count)),
    Map.unmodifiable(named),
  );
  final isFunction = receiver is Function && kind != 2;
  invocation._found = isFunction ? objectTypeName(receiver) : found;
  return receiver.noSuchMethod(invocation);
}

@patch
class _InvocationMirror {
  /// What the member takes that is there, if any.
  String? _found;

  // The text of an error asks for these first.
  @patch
  List<Type> get typeArguments {
    NoSuchMethodError._found = _found;
    return _typeArguments!;
  }
}

@patch
class NoSuchMethodError {
  static String? _found;

  @patch
  static String? _existingMethodSignature(
    Object? receiver,
    String methodName,
    int invocationType,
  ) => _found;
}

/// Throws the error for a use of a member called [name], of [class_] if it is
/// of one, which is declared but not implemented. It is like one that takes
/// [found].
Never _throwExternal(Object? class_, String name, int type, String? found) {
  if (class_ is String) class_ = _NamedClass(class_);
  final invocation = _InvocationMirror._withType(
    internal.Symbol.unvalidated(name),
    type,
    const [],
    const [],
    const {},
  ).._found = found;
  throw NoSuchMethodError.withInvocation(class_, invocation);
}

/// A class that the program does not name, as a type in errors.
final class _NamedClass implements Type {
  final String _name;
  _NamedClass(this._name);
  String toString() => _name;
}

/// The trace of where [error] is thrown, which it keeps if it does that.
StackTrace _markThrown(Object error) {
  final trace = _traceHere();
  if (isSubclassOfError(error)) {
    final own = unsafeCast<Error>(error);
    if (own._stackTrace == null) own._stackTrace = trace;
  }
  return trace;
}

@patch
class Error {
  @patch
  static String _stringToSafeString(String string) {
    final quoted = StringBuffer('"');
    for (final rune in string.runes) {
      switch (rune) {
        case 8:
          quoted.write(r'\b');
        case 9:
          quoted.write(r'\t');
        case 10:
          quoted.write(r'\n');
        case 12:
          quoted.write(r'\f');
        case 13:
          quoted.write(r'\r');
        case 0x22 || 0x5c:
          quoted.writeCharCode(0x5c);
          quoted.writeCharCode(rune);
        case < 0x20 || >= 0xd800 && <= 0xdfff:
          quoted.write(r'\u');
          for (var shift = 12; shift >= 0; shift -= 4) {
            final digit = (rune >> shift) & 15;
            quoted.writeCharCode(digit < 10 ? 48 + digit : 87 + digit);
          }
        default:
          quoted.writeCharCode(rune);
      }
    }
    return (quoted..write('"')).toString();
  }

  @patch
  static Never _throw(Object error, StackTrace stackTrace) {
    if (isSubclassOfError(error)) {
      final own = unsafeCast<Error>(error);
      if (own._stackTrace == null) own._stackTrace = stackTrace;
    }
    throwWith(error, stackTrace);
  }
}

/// Reports what ends the program, and where it was thrown.
void _reportUncaught(Object error, Object trace) =>
    reportUncaught(error, trace);
