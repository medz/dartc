import 'package:dartc_syntax/dartc_syntax.dart';

/// A place in a program that the language does not allow, and why.
final class const ProgramFailure(
  final Uri source,

  /// Where that is, in bytes from the start of the source.
  final int offset,
  final String message, {

  /// What is wrong there, if that is more than a word.
  final Node node = .none,
}) implements Exception {
  @override
  String toString() => '$source:$offset: $message';
}
