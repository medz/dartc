/// The first place in a source that the grammar does not allow, and why.
final class const SyntaxFailure(
  /// Where that is, in bytes from the start of the source.
  final int offset,
  final String message,
) implements Exception {
  @override
  String toString() => '$offset: $message';
}
