part of 'core.dart';

/// A failure that the program should have avoided. The first throw of an
/// object that extends this class records [stackTrace].
class Error {
  Error();

  StackTrace? _trace;
  StackTrace? get stackTrace => keepsTraces() ? _trace : null;

  void _record(StackTrace trace) => _trace ??= trace;

  /// Describes [object] without running code of its class.
  static String safeToString(Object? object) => switch (object) {
    null || num() || bool() => object.toString(),
    String() => _quoted(object),
    _ => instanceText(object),
  };

  /// [text] in quotes, with escapes for the units that would not show.
  static String _quoted(String text) {
    var out = '"';
    var from = 0;
    for (var i = 0; i < text.length; i++) {
      if (_escaped(text.codeUnitAt(i)) case final escape?) {
        out = '$out${text.substring(from, i)}$escape';
        from = i + 1;
      }
    }
    return '$out${text.substring(from)}"';
  }

  static String? _escaped(int unit) => switch (unit) {
    0x22 => r'\"',
    0x5c => r'\\',
    0x0a => r'\n',
    0x0d => r'\r',
    0x09 => r'\t',
    0x7f => r'\x7f',
    < 0x10 => '\\x0${_digit(unit)}',
    < 0x20 => '\\x1${_digit(unit - 0x10)}',
    _ => null,
  };

  static String _digit(int n) => '0123456789abcdef'.substring(n, n + 1);

  static Never throwWithStackTrace(Object error, StackTrace stackTrace) =>
      throwAgain(error, stackTrace);
}

class AssertionError extends Error {
  final Object? message;

  AssertionError([this.message]);

  String toString() => message == null
      ? 'Assertion failed'
      : 'Assertion failed: ${Error.safeToString(message)}';
}

class TypeError extends Error {}

/// A cast or check of the language that failed.
final class _TypeError extends TypeError {
  String toString() => 'TypeError';
}

/// A late variable that was read before its value or that got a second one.
final class _LateError extends Error {
  String toString() => 'LateInitializationError';
}

/// An error that is no object of its own for each throw.
mixin _Untraced implements Error {
  StackTrace? get stackTrace => null;
  StackTrace? get _trace => null;
  set _trace(StackTrace? trace) {}
  void _record(StackTrace trace) {}
}

/// An argument that the function does not accept.
class ArgumentError extends Error {
  final bool _hasValue;
  final Object? _value;
  final String? name;
  final dynamic message;

  ArgumentError([this.message, this.name]) : _value = null, _hasValue = false;
  ArgumentError.value(value, [this.name, this.message])
    : _value = value,
      _hasValue = true;
  ArgumentError.notNull([this.name])
    : _value = null,
      message = 'Must not be null',
      _hasValue = false;

  dynamic get invalidValue => _value;

  static T checkNotNull<T>(T? argument, [String? name]) =>
      argument ?? (throw ArgumentError.notNull(name));

  String get _title => 'Invalid argument';

  /// The title where neither a name nor a value is known.
  String get _general => 'Invalid argument(s)';

  /// The value as [toString] shows it.
  String get _shown => Error.safeToString(_value);

  /// What [toString] tells of the values that would do, in three parts.
  (String, String, String) get _limits => ('', '', '');

  /// Joins all parts at once, so that no text is copied twice.
  String toString() {
    final name = this.name, message = this.message;
    final (open, close) = name == null ? ('', '') : (' (', ')');
    final title = _hasValue || name != null ? _title : _general;
    final what = message == null ? '' : ': ';
    final reason = message == null ? '' : '$message';
    final (limit, bound, last) = _hasValue ? _limits : ('', '', '');
    final (colon, shown) = _hasValue ? (': ', _shown) : ('', '');
    return '$title$open${name ?? ''}$close$what$reason'
        '$limit$bound$last$colon$shown';
  }
}

/// A value outside the range from [start] to [end], both inclusive.
class RangeError extends ArgumentError {
  final int? _first;
  final int? _last;

  RangeError(dynamic message) : _first = null, _last = null, super(message);
  RangeError.value(num value, [String? name, String? message])
    : _first = null,
      _last = null,
      super.value(value, name, message ?? 'Value not in range');
  RangeError.range(
    num invalidValue,
    int? minValue,
    int? maxValue, [
    String? name,
    String? message,
  ]) : _first = minValue,
       _last = maxValue,
       super.value(invalidValue, name, message ?? 'Invalid value');
  factory RangeError.index(
    int index,
    dynamic indexable, [
    String? name,
    String? message,
    int? length,
  ]) = IndexError;

  num? get start => _first;
  num? get end => _last;
  num? get invalidValue => super.invalidValue;

  String get _title => 'RangeError';
  String get _general => _title;

  /// The value is a number.
  String get _shown => _value.toString();

  (String, String, String) get _limits => switch ((_first, _last)) {
    (null, null) => ('', '', ''),
    (null, final last) => (': Not less than or equal to ', '$last', ''),
    (final first, null) => (': Not greater than or equal to ', '$first', ''),
    (final first?, final last?) when last < first => (
      ': Valid value range is empty',
      '',
      '',
    ),
    (final first, final last) when first == last => (
      ': Only valid value is ',
      '$first',
      '',
    ),
    (final first, final last) => (
      ': Not in inclusive range ',
      '$first',
      '..$last',
    ),
  };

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
    final last = end ?? length;
    if (start < 0 || last < start || last > length) {
      _invalidRange(start, last, length, startName, endName, message);
    }
    return last;
  }

  static Never _invalidRange(
    int start,
    int end,
    int length,
    String? startName,
    String? endName,
    String? message,
  ) => throw start < 0 || start > length
      ? RangeError.range(start, 0, length, startName ?? 'start', message)
      : RangeError.range(end, start, length, endName ?? 'end', message);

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
  int get start => _first;
  int get end => _last;
  int get _first => 0;
  int get _last => length - 1;

  String get _title => 'RangeError';
  String get _shown => '$invalidValue';

  (String, String, String) get _limits => switch (length) {
    _ when invalidValue < 0 => (': index must not be negative', '', ''),
    0 => (': no indices are valid', '', ''),
    _ => (': index should be less than ', '$length', ''),
  };
}

class NoSuchMethodError extends Error {
  factory NoSuchMethodError.withInvocation(
    Object? receiver,
    Invocation invocation,
  ) = _UnhandledInvocation;
  NoSuchMethodError._();
}

/// A dynamic call of a member that the receiver does not have.
final class _MissingMember extends NoSuchMethodError {
  _MissingMember() : super._();

  String toString() => 'NoSuchMethodError';
}

final class _UnhandledInvocation extends NoSuchMethodError {
  final Object? _receiver;
  final Invocation _invocation;

  _UnhandledInvocation(this._receiver, this._invocation) : super._();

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

final class OutOfMemoryError with _Untraced {
  const OutOfMemoryError();

  String toString() => 'Out of Memory';
}

final class StackOverflowError with _Untraced {
  const StackOverflowError();

  String toString() => 'Stack Overflow';
}
