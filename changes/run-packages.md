### ⚠️ Breaking changes

- **`dartc app.dart` runs the program.** It built it before. To build it, write `dartc build app.dart -o app`. dartc says so on standard error if the old command is used.

### ✨ New

- **`dartc <package>` runs the program of a package.** `dartc build_runner build` passes everything behind the name on. `dartc coverage:format_coverage` names one of several programs, and `dartc sass@1.97.0` a version. A package that the project does not have runs too: dartc gets it for itself, says how to add it and leaves `pubspec.yaml` as it is. If the name is one slip away from a command, as `biuld`, dartc asks first.
- **`dartc run`, `build` and `check` need no file in a project.** They run its program, write it to `build/`, and check all of its files. `dartc build app.dart` writes to `build/` too if `-o` does not say where.
- **`dartc run` starts at once if nothing changed.** The compiled program stays in `.dart_tool`.
