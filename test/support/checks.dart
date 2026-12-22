/// The part of `package:test` that the tests of the libraries use, for
/// programs that `pub/` builds. Its own runner brings the analyzer along.
library;

import 'dart:async';

import 'package:matcher/matcher.dart';

export 'package:matcher/matcher.dart';

/// The tests run one after another, in the order of their declaration.
Future<void> _last = Future.value();
final _outstanding = <Future<void>>[];
final _tearDowns = <void Function()>[];

void group(String name, void Function() declare) => declare();

void test(String name, FutureOr<void> Function() body) {
  _last = _last.then((_) async {
    try {
      await body();
      await _outstanding.wait;
    } on Object catch (error, trace) {
      Error.throwWithStackTrace('$name: $error', trace);
    } finally {
      _outstanding.clear();
      _tearDowns
        ..reversed.forEach((tearDown) => tearDown())
        ..clear();
    }
  });
}

void addTearDown(void Function() tearDown) => _tearDowns.add(tearDown);

void expect(Object? actual, Object? expected, {String? reason}) {
  if (expected is _Later) {
    if (expected.check(actual) case final result?) _outstanding.add(result);
    return;
  }
  final matcher = wrapMatcher(expected);
  final state = <Object?, Object?>{};
  if (matcher.matches(actual, state)) return;
  final description = StringDescription('Expected: ')
    ..addDescriptionOf(matcher)
    ..add('\n  Actual: ')
    ..addDescriptionOf(actual)
    ..add('\n');
  matcher.describeMismatch(actual, description, state, false);
  if (reason != null) description.add('\n$reason');
  throw StateError('$description');
}

/// What [expect] may have to wait for.
sealed class _Later() {
  Future<void>? check(Object? actual);
}

final class _Completes() extends _Later {
  @override
  Future<void> check(Object? actual) => actual! as Future<Object?>;
}

/// A function that throws, or a future that it gives or that is given.
final class _Throws(final Object? _expected) extends _Later {
  @override
  Future<void>? check(Object? actual) {
    final Object? result;
    try {
      result = actual is Function() ? actual() : actual;
    } on Object catch (error) {
      expect(error, _expected);
      return null;
    }
    if (result is! Future<Object?>) throw StateError('Gave $result');
    return result.then(
      (value) => throw StateError('Gave $value'),
      onError: (Object error) => expect(error, _expected),
    );
  }
}

final Object completes = _Completes();
Object throwsA(Object? expected) => _Throws(expected);
final throwsArgumentError = throwsA(isArgumentError);
final throwsFormatException = throwsA(isFormatException);
final throwsRangeError = throwsA(isRangeError);
final throwsStateError = throwsA(isStateError);
final throwsUnsupportedError = throwsA(isUnsupportedError);
