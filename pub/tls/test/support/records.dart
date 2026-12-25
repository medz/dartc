/// What tests expect of records.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/record.dart';

/// Matches a [TlsFailure] with [alert].
Matcher throwsAlert(Alert alert) => throwsA(
  isA<TlsFailure>().having((failure) => failure.alert, 'alert', alert),
);

/// The type of what [record] holds, and then what it holds.
List<int> shownBy(Protection protection, Uint8List record) {
  final (type, text) = protection.open(record);
  return [type, ...text];
}
