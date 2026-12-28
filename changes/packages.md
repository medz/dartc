### ✨ New

- **dartc manages the packages of a project, without a Dart SDK.** `dartc install`, `add`, `remove` and `update` choose versions and write `pubspec.yaml` and `pubspec.lock`. `add` takes a name, a directory or the address of a Git repository. `build`, `run`, `test` and `check` install what is missing by themselves. Workspaces and overrides work, comments in `pubspec.yaml` stay, and the files and the cache are those of `dart pub`, so both work on the same project. For CI, `dartc install --locked` fails if the lock file does not fit.
