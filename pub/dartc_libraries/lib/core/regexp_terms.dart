part of 'core.dart';

/// A part of a regular expression.
sealed class _Term() {
  /// Whether a successful match must advance, so a loop needs no position check.
  bool get consumes => switch (this) {
    _SetTerm() => true,
    _Sequence(:final terms) => terms.any((term) => term.consumes),
    _Choice(:final options) => options.every((term) => term.consumes),
    _GroupTerm(:final body) => body.consumes,
    _Repeat(:final min, :final body) => min > 0 && body.consumes,
    _Look() || _Reference() || _Assertion() => false,
  };
}

/// One character of a set.
final class _SetTerm(final List<int> bounds) extends _Term {
  /// The only character of the set, or -1.
  int get single =>
      bounds.length == 2 && bounds[1] == bounds[0] + 1 ? bounds[0] : -1;
}

final class _Sequence(final List<_Term> terms) extends _Term;

/// The first of the options that lets the rest match.
final class _Choice(final List<_Term> options) extends _Term;

final class _GroupTerm(final int index, final _Term body) extends _Term;

final class _Repeat(
  final _Term body,
  final int min,

  /// [_unlimited] if there is no limit.
  final int max,
  final bool isGreedy,

  /// The groups inside, which each repetition starts without.
  final int firstGroup,
  final int groupsEnd,
) extends _Term;

const _unlimited = 0x7fffffffffffffff;

/// Whether [body] matches after the place here, or before it.
final class _Look(final _Term body, final bool isAhead, final bool isNegative)
    extends _Term;

/// The text that one of the groups matched, of which no two match together.
final class _Reference(
  final String? name,

  /// Known at the end of the pattern if there is a [name].
  var List<int> groups,
  final bool ignoresCase,
) extends _Term;

/// A condition on the place, which is the operation [code]. One on the edge of
/// a word has the characters of [words].
final class _Assertion(final int code, [final List<int>? words]) extends _Term;
