/// What it took to get packages, in lines for the user.
final class Outcome({
  /// Each package that the user named and that is not as it was before.
  required final List<String> named,

  /// Those that only other packages need.
  required final List<String> others,

  /// The packages that were updated and have a newer version still.
  required final List<String> newer,

  /// How many packages there are, without those of the user.
  required final int count,

  /// Whether there was no lock file.
  required final bool isFirst,
}) {
  /// What changed: of the [others] only how many.
  late final List<String> lines = switch ((named, others.length)) {
    (_, 0) => named,
    ([], final count) => ['${_packages(count)} that others need changed.'],
    ([final one], final count) => [
      '$one, with ${_packages(count)} that it needs',
    ],
    (_, final count) => [...named, 'with ${_packages(count)} that they need'],
  };

  static String _packages(int count) =>
      count == 1 ? '1 package' : '$count packages';

  /// How many there are.
  String get total => count == 0
      ? 'No packages are needed.'
      : '${_packages(count)} ${count == 1 ? 'is' : 'are'} installed.';
}
