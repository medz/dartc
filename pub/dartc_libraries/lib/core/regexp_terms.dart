part of 'core.dart';

/// A part of a regular expression.
sealed class _Term() {
  /// A number of units that every match of this has at least.
  int get least;
}

/// One character of a set.
final class _SetTerm(final _CharSet set) extends _Term {
  @override
  int get least => 1;
}

final class _Sequence(final List<_Term> terms) extends _Term {
  @override
  int get least => terms.fold(0, (sum, term) => sum + term.least);
}

/// The first of the options that lets the rest match.
final class _Choice(final List<_Term> options) extends _Term {
  @override
  int get least => options.map((option) => option.least).reduce(min);
}

final class _GroupTerm(final int index, final _Term body) extends _Term {
  @override
  int get least => body.least;
}

final class _Repeat(
  final _Term body,
  final int min,

  /// [_unlimited] if there is no limit.
  final int max,
  final bool isGreedy,

  /// The groups inside, which each repetition starts without.
  final int firstGroup,
  final int groupsEnd,
) extends _Term {
  @override
  int get least => min == 0 ? 0 : body.least;
}

const _unlimited = 0x7fffffffffffffff;

/// Whether [body] matches after the place here, or before it.
final class _Look(final _Term body, final bool isAhead, final bool isNegative)
    extends _Term {
  @override
  int get least => 0;
}

/// The text that a group matched.
final class _Reference(final String? name, int index) extends _Term {
  /// Known at the end of the pattern if there is a [name].
  int index = index;

  @override
  int get least => 0;
}

/// A condition on the place, which is the operation [code].
final class _Assertion(final int code) extends _Term {
  @override
  int get least => 0;
}
