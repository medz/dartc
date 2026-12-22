part of 'core.dart';

/// A failure that the program should have avoided. The first throw of an
/// object that extends this class records [stackTrace].
class Error {
  Error();

  external StackTrace? get stackTrace;

  /// Describes [object] without running code of its class.
  static String safeToString(Object? object) => switch (object) {
    null || num() || bool() => object.toString(),
    String() => _quoted(object),
    _ => instanceText(object),
  };

  /// [text] in quotes, with escapes for the units that would not show.
  static String _quoted(String text) {
    final out = StringBuffer('"');
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      switch (unit) {
        case 0x22 || 0x5c:
          out.write(r'\');
          out.writeCharCode(unit);
        case 0x0a:
          out.write(r'\n');
        case 0x0d:
          out.write(r'\r');
        case 0x09:
          out.write(r'\t');
        case < 0x20 || 0x7f:
          out.write(r'\x');
          out.write(unit.toRadixString(16).padLeft(2, '0'));
        default:
          out.writeCharCode(unit);
      }
    }
    out.write('"');
    return out.toString();
  }

  external static Never throwWithStackTrace(
    Object error,
    StackTrace stackTrace,
  );
}

class AssertionError extends Error {
  final Object? message;

  AssertionError([this.message]);

  String toString() => message == null
      ? 'Assertion failed'
      : 'Assertion failed: ${Error.safeToString(message)}';
}

class TypeError extends Error {}

/// A cast or check that failed for a value of type [_actual].
final class _TypeError extends TypeError {
  final String _actual;
  final String _expected;

  _TypeError(this._actual, this._expected);

  String toString() => "type '$_actual' is not a subtype of type '$_expected'";
}

/// An argument that the function does not accept.
class ArgumentError extends Error {
  final bool _hasValue;
  final dynamic invalidValue;
  final String? name;
  final dynamic message;

  ArgumentError([this.message, this.name])
    : invalidValue = null,
      _hasValue = false;
  ArgumentError.value(value, [this.name, this.message])
    : invalidValue = value,
      _hasValue = true;
  ArgumentError.notNull([this.name])
    : invalidValue = null,
      message = 'Must not be null',
      _hasValue = false;

  static T checkNotNull<T>(T? argument, [String? name]) =>
      argument ?? (throw ArgumentError.notNull(name));

  String get _title => 'Invalid argument';

  /// What [toString] adds after the value.
  String get _limits => '';

  String toString() {
    final where = name == null ? '' : ' ($name)';
    final what = message == null ? '' : ': $message';
    if (!_hasValue) {
      final title = where.isEmpty ? '$_title(s)' : '$_title$where';
      return '$title$what';
    }
    final value = Error.safeToString(invalidValue);
    return '$_title$where$what$_limits: $value';
  }
}

/// A value outside the range from [start] to [end], both inclusive.
class RangeError extends ArgumentError {
  final num? start;
  final num? end;

  RangeError(dynamic message) : start = null, end = null, super(message);
  RangeError.value(num value, [String? name, String? message])
    : start = null,
      end = null,
      super.value(value, name, message ?? 'Value not in range');
  RangeError.range(
    num invalidValue,
    int? minValue,
    int? maxValue, [
    String? name,
    String? message,
  ]) : start = minValue,
       end = maxValue,
       super.value(invalidValue, name, message ?? 'Invalid value');
  factory RangeError.index(
    int index,
    dynamic indexable, [
    String? name,
    String? message,
    int? length,
  ]) = IndexError;

  num? get invalidValue => super.invalidValue;

  String get _title => 'RangeError';

  String get _limits => switch ((start, end)) {
    (null, null) => '',
    (null, final last) => ': Not less than or equal to $last',
    (final first, null) => ': Not greater than or equal to $first',
    (final first?, final last?) when last < first =>
      ': Valid value range is empty',
    (final first, final last) when first == last =>
      ': Only valid value is $first',
    (final first, final last) => ': Not in inclusive range $first..$last',
  };

  String toString() => _hasValue || name != null
      ? super.toString()
      : message == null
      ? _title
      : '$_title: $message';

  static int checkValueInInterval(
    int value,
    int minValue,
    int maxValue, [
    String? name,
    String? message,
  ]) {
    if (value < minValue || value > maxValue) {
      throw RangeError.range(value, minValue, maxValue, name, message);
    }
    return value;
  }

  static int checkValidIndex(
    int index,
    dynamic indexable, [
    String? name,
    int? length,
    String? message,
  ]) => IndexError.check(
    index,
    length ?? indexable.length as int,
    indexable: indexable,
    name: name ?? 'index',
    message: message,
  );

  static int checkValidRange(
    int start,
    int? end,
    int length, [
    String? startName,
    String? endName,
    String? message,
  ]) {
    if (start < 0 || start > length) {
      throw RangeError.range(start, 0, length, startName ?? 'start', message);
    }
    final last = end ?? length;
    if (last < start || last > length) {
      throw RangeError.range(last, start, length, endName ?? 'end', message);
    }
    return last;
  }

  static int checkNotNegative(int value, [String? name, String? message]) {
    if (value < 0) {
      throw RangeError.range(value, 0, null, name ?? 'index', message);
    }
    return value;
  }
}

/// An index outside `0..length - 1`.
class IndexError extends ArgumentError implements RangeError {
  final Object? indexable;
  final int length;

  IndexError(
    int invalidValue,
    dynamic indexable, [
    String? name,
    String? message,
    int? length,
  ]) : this.withLength(
         invalidValue,
         length ?? indexable.length as int,
         indexable: indexable,
         name: name,
         message: message,
       );
  IndexError.withLength(
    int invalidValue,
    this.length, {
    this.indexable,
    String? name,
    String? message,
  }) : super.value(invalidValue, name, message ?? 'Index out of range');

  static int check(
    int index,
    int length, {
    Object? indexable,
    String? name,
    String? message,
  }) {
    if (index < 0 || index >= length) {
      throw IndexError.withLength(
        index,
        length,
        indexable: indexable,
        name: name,
        message: message,
      );
    }
    return index;
  }

  int get invalidValue => super.invalidValue;
  int get start => 0;
  int get end => length - 1;

  String get _title => 'RangeError';

  String get _limits => switch (length) {
    _ when invalidValue < 0 => ': index must not be negative',
    0 => ': no indices are valid',
    _ => ': index should be less than $length',
  };
}

class NoSuchMethodError extends Error {
  final Object? _receiver;
  final Invocation _invocation;

  factory NoSuchMethodError.withInvocation(
    Object? receiver,
    Invocation invocation,
  ) = NoSuchMethodError._;
  NoSuchMethodError._(this._receiver, this._invocation);

  String toString() {
    final name = _Symbol.nameOf(_invocation.memberName);
    final member = switch (_invocation) {
      Invocation(isGetter: true) => "getter '$name'",
      Invocation(isSetter: true) => "setter '$name'",
      _ => "method '$name' that takes ${_arguments()}",
    };
    return 'NoSuchMethodError: ${Error.safeToString(_receiver)} '
        'has no $member';
  }

  String _arguments() {
    final types = _invocation.typeArguments;
    final values = [
      for (final value in _invocation.positionalArguments)
        Error.safeToString(value),
      for (final MapEntry(:key, :value) in _invocation.namedArguments.entries)
        '${_Symbol.nameOf(key)}: ${Error.safeToString(value)}',
    ];
    final generic = types.isEmpty ? '' : '<${types.join(', ')}>';
    return '$generic(${values.join(', ')})';
  }
}

class UnsupportedError extends Error {
  final String? message;

  UnsupportedError(String this.message);

  String toString() => 'Unsupported operation: $message';
}

class UnimplementedError extends Error implements UnsupportedError {
  final String? message;

  UnimplementedError([this.message]);

  String toString() =>
      message == null ? 'UnimplementedError' : 'UnimplementedError: $message';
}

class StateError extends Error {
  final String message;

  StateError(this.message);

  String toString() => 'Bad state: $message';
}

class ConcurrentModificationError extends Error {
  final Object? modifiedObject;

  ConcurrentModificationError([this.modifiedObject]);

  String toString() => modifiedObject == null
      ? 'Concurrent modification during iteration.'
      : 'Concurrent modification during iteration: '
            '${Error.safeToString(modifiedObject)}.';
}

final class OutOfMemoryError implements Error {
  const OutOfMemoryError();

  StackTrace? get stackTrace => null;

  String toString() => 'Out of Memory';
}

final class StackOverflowError implements Error {
  const StackOverflowError();

  StackTrace? get stackTrace => null;

  String toString() => 'Stack Overflow';
}
