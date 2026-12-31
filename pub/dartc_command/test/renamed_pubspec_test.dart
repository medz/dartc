import 'package:dartc_command/src/renamed_pubspec.dart';
import 'package:test/test.dart';

/// Which words of a `pubspec.yaml` are the name of the package that it is of.
void main() {
  for (final (what, old, isOwn, text, expected) in [
    (
      'keys of the format',
      'name',
      true,
      'name: name\nexecutables:\n  name: name\n',
      'name: new\nexecutables:\n  new: new\n',
    ),
    (
      'where a dependency comes from',
      'path',
      false,
      'dependencies:\n  path:\n    path: ../\n  b: {path: ../path}\n'
          'dev_dependencies: {path: {path: ../}, c: {git: {url: a, path: b}}}\n',
      'dependencies:\n  new:\n    path: ../\n  b: {path: ../path}\n'
          'dev_dependencies: {new: {path: ../}, c: {git: {url: a, path: b}}}\n',
    ),
    (
      'the same in brackets alone',
      'path',
      false,
      '{"dependencies":{"path":{"path":"../"}},"name":"path"}',
      '{"dependencies":{"new":{"path":"../"}},"name":"path"}',
    ),
    (
      'text and comments',
      'old',
      true,
      'description: >-\n  "An {old\n  name: old\nname: old # old\n'
          'topics:\n  - {old: old}\n  - old\n'
          "homepage: don't [old\ndependency_overrides:\n# old:\n  'old' : any\n",
      'description: >-\n  "An {old\n  name: old\nname: new # old\n'
          'topics:\n  - {old: old}\n  - old\n'
          "homepage: don't [old\ndependency_overrides:\n# old:\n  'new' : any\n",
    ),
    (
      'commands of other files',
      'old',
      true,
      'executables:\n  cli: old.tool\n  old.more:\n  old-b: old_c\n',
      'executables:\n  cli: new.tool\n  new.more:\n  old-b: old_c\n',
    ),
  ]) {
    test('a new name leaves $what', () {
      expect(renamedPubspec(text, old, 'new', isOwn: isOwn), expected);
    });
  }
}
