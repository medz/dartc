/// Finds and gets the packages that a program depends on, as `pub` does.
library;

export 'src/change.dart' show Change;
export 'src/configuration.dart' show isConfigured, publish, replace, stagedFor;
export 'src/git.dart' show Repositories;
export 'src/outcome.dart' show Outcome;
export 'src/pubspec.dart' show PackageFailure;
export 'src/resolve.dart' show getPackages;
export 'src/solver.dart' show SolveFailure;
export 'src/workspace.dart' show Workspace;
