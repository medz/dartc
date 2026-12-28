/// Finds and gets the packages that a program depends on, as `pub` does.
library;

export 'src/change.dart' show Addition, Change, additionOf;
export 'src/pubspec.dart' show PackageFailure;
export 'src/resolve.dart' show getPackages;
export 'src/solver.dart' show SolveFailure;
