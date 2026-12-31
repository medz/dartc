import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:dartc_packages/yaml.dart';

import 'fetched.dart';
import 'init.dart';
import 'options.dart';

/// The program that makes a project if [given] names a package as the template,
/// or null if that is a place. Asks before it runs for the first time, as who
/// is used to other tools may have meant the name of a project.
String? templateProgram(Arguments given) {
  if (given.sources.isEmpty) {
    throw given.error('Name a template. For an empty project: dartc init');
  }
  final template = given.sources.first;
  if (template.contains(RegExp(r'^\.|[/\\:]'))) return null;
  final [name, ...rest] = template.split('@');
  final instead = 'For an empty project: dartc init $name';
  if (!_isPackage(name)) {
    throw UsageError('There is no template $name.\n$instead');
  }
  // With a version, that of the project here does not count.
  final versions = rest.isEmpty ? 'any' : rest.join('@');
  if (!given.has(.yes) && !wasFetched(name, versions)) {
    final what =
        'This runs a program of the package $name, which anyone can have '
        'published.\n$instead';
    if (!stdin.hasTerminal || !stderr.hasTerminal) {
      throw UsageError('$what\nTo run it: dartc create --yes $template');
    }
    stderr.write('$what\nRun it? [y/N] ');
    final answer = stdin.readLineSync()?.trim().toLowerCase();
    if (answer != 'y' && answer != 'yes') throw UsageError('Nothing was run.');
  }
  return '$name:create@$versions';
}

bool _isPackage(String name) => name.contains(RegExp(r'^[A-Za-z_]\w*$'));

/// Copies the template that [given] names, which is a place, and tells
/// [output]. The project has the name of its directory.
Future<void> copyTemplate(Arguments given, StringSink output) async {
  final [template, ...directories] = given.sources;
  if (directories.length > 1) {
    throw given.error('Only one directory can be given: ${directories[1]}');
  }
  final isHere = template.contains(RegExp(r'^[./]|\\|^[A-Za-z]:/'));
  final hash = isHere ? -1 : template.indexOf('#');
  final ref = hash < 0 ? 'HEAD' : template.substring(hash + 1);
  var from = hash < 0 ? template : template.substring(0, hash), inside = '';
  if (isHere) {
    from = Directory(from).absolute.uri.normalizePath().toFilePath();
  } else if (!from.contains(':')) {
    final [user, repository, ...path] = from.split('/');
    from = 'https://github.com/$user/$repository';
    inside = path.join('/');
    if (path.contains('..')) throw UsageError('$inside leads out of $from.');
  }
  final place =
      directories.firstOrNull ??
      '$from/$inside'
          .split(RegExp(r'[/\\:]'))
          .lastWhere((part) => part != '', orElse: () => '.')
          .replaceFirst(RegExp(r'\.git$'), '');
  final (:root, :name) = projectAt(place);
  final target = Directory.fromUri(root);
  if (target.existsSync() && target.listSync().isNotEmpty) {
    throw UsageError('There are files in $place already.');
  }
  final made = isHere ? null : Directory.systemTemp.createTempSync('dartc-');
  try {
    var source = from;
    if (made != null) {
      final commit = await Repositories.copy(from, ref, made.path);
      source = '${made.path}/$inside';
      from = '$from at $commit';
    }
    final pubspec = File('$source/pubspec.yaml');
    final old = pubspec.existsSync()
        ? '${valueInYaml(pubspec.readAsStringSync(), 'name')}'
        : '';
    if (!_isPackage(old)) {
      throw UsageError('$template is no template, as it is no package.');
    }
    try {
      _copy(Directory(source), target, old, name);
    } catch (_) {
      // The next try finds no half of a project.
      if (target.existsSync()) target.deleteSync(recursive: true);
      rethrow;
    }
  } finally {
    made?.deleteSync(recursive: true);
  }
  output.writeln('Created $name in $place from $from.');
  await finishProject(place, output, 'dartc install', [
    if (Directory('${target.path}/bin').existsSync()) 'dartc run',
    if (Directory('${target.path}/test').existsSync()) 'dartc test',
  ]);
}

/// Copies the package [old] in [from] to [to], where it is called [name], and so
/// are files with its name, as `lib/old.dart` and `test/old_test.dart`.
void _copy(Directory from, Directory to, String old, String name) {
  final file = RegExp('(^|[/\\\\])$old$_ends');
  String renamed(String path) =>
      path.replaceFirstMapped(file, (match) => '${match[1]}$name');
  // All are known before the first is made, as [to] can be in [from].
  final all = <FileSystemEntity>[];
  _addAll(all, from, isRoot: true);
  to.createSync(recursive: true);
  for (final it in all) {
    final path = it.path
        .substring(from.path.length)
        .replaceFirst(RegExp(r'^[/\\]'), '');
    final place = '${to.path}${renamed(path)}';
    if (it is Directory) {
      Directory(place).createSync();
    } else if (it is Link) {
      final target = it.targetSync();
      Link(place).createSync(target.startsWith('/') ? target : renamed(target));
    } else if (File(place).existsSync()) {
      throw UsageError('The template has another file $place.');
    } else {
      final copy = (it as File).copySync(place);
      if (!path.contains(RegExp(r'\.(?:dart|yaml|md)$'))) continue;
      final text = copy.readAsStringSync();
      var made = _renamed(text, old, name);
      if (path.contains(RegExp(r'\bpubspec\w*\.yaml$'))) {
        made = _renamedKeys(made, old, name);
      }
      if (path.startsWith('pubspec')) made = _renamedPackage(made, old, name);
      if (made != text) copy.writeAsStringSync(made);
    }
  }
}

/// Adds what is in [directory] to [all], apart from what tools left there. Each
/// directory comes before what it has.
void _addAll(
  List<FileSystemEntity> all,
  Directory directory, {
  bool isRoot = false,
}) {
  for (final it in directory.listSync(followLinks: false)) {
    final called = it.uri.pathSegments.lastWhere((part) => part != '');
    if (called == '.git' ||
        called == '.dart_tool' ||
        isRoot && called == 'build') {
      continue;
    }
    all.add(it);
    if (it is Directory) _addAll(all, it);
  }
}

/// What stands behind the name of a package in that of a file.
const _ends = r'(?=(?:_test)?(?:\.\w+)*\.dart\b)';

/// The [text] of a file with [name] in place of the package [old].
String _renamed(String text, String old, String name) => text
    .replaceAllMapped(
      RegExp('(package:$old/|["\'])([\\w./-]*/)?$old$_ends'),
      (match) => '${match[1]}${match[2] ?? ''}$name',
    )
    .replaceAll('package:$old/', 'package:$name/');

/// The [text] of a `pubspec.yaml` with [name] for the key [old], as an example
/// has it that depends on the package.
String _renamedKeys(String text, String old, String name) =>
    text.replaceAllMapped(
      RegExp('(^[ \\t]+|[{,]\\s*)(["\']?)$old(?=\\2\\s*:)', multiLine: true),
      (match) => '${match[1]}${match[2]}$name',
    );

/// The [text] of the `pubspec.yaml` of the package [old], or of what stands in
/// for it, for that called [name].
String _renamedPackage(String text, String old, String name) => text
    // The workspace that it was in stays behind.
    .replaceFirstMapped(
      RegExp(
        r"""(^|[{,]\s*)["']?resolution["']?\s*:\s*["']?workspace["']?[ \t]*,?\r?\n?""",
        multiLine: true,
      ),
      (match) => match[1]!,
    )
    .replaceAllMapped(
      RegExp(
        '(?:^|[{,]\\s*)["\']?(?:name["\']?\\s*:\\s*["\']?$old\\b|'
        'executables["\']?\\s*:(?:\\s*\\{[^}]*\\}|.*(?:\\r?\\n[ \\t].*)*))',
        multiLine: true,
      ),
      (match) => match[0]!.replaceAll(RegExp('(?<!-)\\b$old\\b(?!-)'), name),
    );
