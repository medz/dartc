/// Something in the source that stops compilation, with 1-based positions.
final class const SourceProblem(
  final String path,
  final int line,
  final int column,
  final String message, {

  /// The line of the source where that is, if it is known.
  final String? text,

  /// How many characters of [text] are wrong, from [column] on.
  final int length = 1,
}) {
  /// What there is to read, with [path] as it is seen from [directory].
  String describe([String directory = '']) {
    final isInside = directory != '' && path.startsWith('$directory/');
    final file = isInside ? path.substring(directory.length + 1) : path;
    final head = '$file:$line:$column: error: $message', text = this.text;
    if (text == null) return head;
    final shown = text.trimLeft(), cut = text.length - shown.length;
    final marks = StringBuffer();
    for (var i = cut; i < column - 1 + length && i < text.length; i++) {
      final unit = text.codeUnitAt(i), mark = i < column - 1 ? ' ' : '^';
      marks.write(
        unit == 0x09
            ? '\t'
            : unit < 0x2e80
            ? mark
            : '$mark$mark',
      );
    }
    return '$head\n  $shown\n  ${column > text.length ? '$marks^' : marks}';
  }

  @override
  String toString() => describe();
}

/// A program that cannot be compiled.
final class CompileFailure(Iterable<SourceProblem> problems)
    implements Exception {
  final List<SourceProblem> problems = .unmodifiable(problems);

  /// What there is to read, with paths as they are seen from [directory].
  String describe([String directory = '']) => [
    for (final problem in problems) problem.describe(directory),
    if (problems.length > 1) '${problems.length} errors',
  ].join('\n');

  @override
  String toString() => describe();
}
