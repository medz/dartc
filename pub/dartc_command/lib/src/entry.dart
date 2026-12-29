import 'dart:io';

import 'package:dartc_packages/yaml.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'fetched.dart';
import 'names.dart';
import 'options.dart';
import 'packages.dart';
import 'usage.dart';
import 'whole.dart';

/// The program or library that a command is for.
final class Entry(
  final String source, {

  /// What it is called without the `.dart`, or as its package names it.
  String? name,

  /// The configuration file that tells where its packages are, if that is not
  /// the nearest one around it.
  final String? configuration,

  /// The package that has it, if the command names that.
  final String? package,
}) {
  final String name = name ?? _nameOf(source);

  static String _nameOf(String source) {
    final file = Uri.file(source).pathSegments.last;
    return file.endsWith('.dart') ? file.substring(0, file.length - 5) : file;
  }

  /// The program that [Command.test] makes of all tests.
  static const _tests = '.dart_tool/dartc/test.dart';

  /// The one that [given] names or else that of the project here. What it needs
  /// is installed, which [tells] says.
  ///
  /// Throws [UsageError] if there is none and [Mistaken] if a name was meant to
  /// be that of a command.
  static Future<Entry> of(Arguments given, StringSink tells) async {
    final Arguments(:command, :sources) = given;
    final first = sources.firstOrNull;
    if (command == .test) {
      final own = projectHere;
      final isHere = own == null || own == Directory.current.path;
      final source = isHere ? _tests : '$own/$_tests';
      await installFor(source, tells);
      return Entry(source);
    }
    if (first == null) {
      final own =
          projectHere ??
          (throw given.error('Name a source file, such as app.dart.'));
      await installFor('$own/pubspec.yaml', tells);
      if (command == .check) return Entry(wholeOf(own));
      final text = File('$own/pubspec.yaml').readAsStringSync();
      return _programOf('${valueInYaml(text, 'name')}', '$own/', null, null);
    }
    if (command == .run) {
      if (_package.firstMatch(first) case final match?) {
        return _ofPackage(given, match, tells);
      }
    }
    if (!first.endsWith('.dart') && !File(first).existsSync()) {
      throw UsageError(
        'There is no file "$first".\nRun "dartc --help" for the commands.',
      );
    }
    await installFor(first, tells);
    return Entry(first);
  }

  /// A package, then one of its programs, and then its versions. What ends in
  /// `.dart` is a file.
  static final _package = RegExp(
    r'^(?!.*\.dart$)([A-Za-z_]\w*)(?::([\w.-]+))?(?:@([^"\\]+))?$',
  );

  static Future<Entry> _ofPackage(
    Arguments given,
    RegExpMatch match,
    StringSink tells,
  ) async {
    final name = match[1]!, program = match[2], versions = match[3];
    final project = projectHere;
    var near = const <String>[];
    if (versions == null) {
      if (project != null) await installFor('$project/pubspec.yaml', tells);
      final around = '${project ?? Directory.current.path}/pubspec.yaml';
      if (Packages.fileAround(around) case final file?) {
        final packages = Packages.read(file.path);
        if (packages[name] case final package?) {
          return _programOf(
            name,
            package.root.toFilePath(),
            program,
            file.path,
          );
        }
        near = [
          for (final other in packages.names)
            if (isNear(name, other)) other,
        ];
      }
    }
    // Who asks for a package or a program of it does not mean a command.
    if (!given.isNamed && match[0] == name) {
      if (File('$name.dart').existsSync()) {
        throw UsageError(
          'There is no command or package "$name" here.\n'
          'To run the file, run "dartc $name.dart".\n'
          'To run a package from the server, run "dartc run $name".',
        );
      }
      heedMistake(name);
    }
    final String directory;
    try {
      directory = await fetch(name, versions, near);
    } on Exception catch (failure) {
      // Other tools take what follows `run` for the program of the project.
      // That is for people, and not for who reads the failure as JSON.
      if (!given.isNamed ||
          given.writesJson ||
          project == null ||
          match[0] != name) {
        rethrow;
      }
      final text = File('$project/pubspec.yaml').readAsStringSync();
      throw UsageError(
        '${failure is UsageError ? failure.message : failure}\n'
        'To give "$name" to the program of this project, '
        'run "dartc run ${valueInYaml(text, 'name')} $name".',
      );
    }
    final configuration = '$directory/.dart_tool/package_config.json';
    final root = Packages.read(configuration)[name]!.root.toFilePath();
    final entry = _programOf(name, root, program, configuration);
    if (versions == null && project != null) {
      final text = File('${root}pubspec.yaml').readAsStringSync();
      tells.writeln(
        '$name ${valueInYaml(text, 'version')} is not in this project. '
        'To keep it: dartc add -d $name',
      );
    }
    return entry;
  }

  /// The [program] of [package], whose directory is [root], or else its only
  /// one or the one with its name.
  static Entry _programOf(
    String package,
    String root,
    String? program,
    String? configuration,
  ) {
    final text = File('${root}pubspec.yaml').readAsStringSync();
    final offered = <String, String>{}, all = <String, String>{};
    if (valueInYaml(text, 'executables') case final Map<String, Object?> own) {
      own.forEach((name, script) => offered[name] = '${script ?? name}');
    }
    final directory = Directory('${root}bin');
    if (directory.existsSync()) {
      for (final file in directory.listSync()) {
        if (file is File && file.path.endsWith('.dart')) {
          all[_nameOf(file.path)] = _nameOf(file.path);
        }
      }
    }
    offered.removeWhere((_, script) => !all.containsKey(script));
    final shown = offered.isEmpty ? all : offered;
    final wanted = program ?? (shown.length == 1 ? shown.keys.first : package);
    final script = offered[wanted] ?? all[wanted];
    if (script != null) {
      return Entry(
        '${root}bin/$script.dart',
        name: program ?? package,
        configuration: configuration,
        package: configuration == null ? null : package,
      );
    }
    final isOwn = configuration == null;
    if (shown.isEmpty) {
      throw UsageError(
        isOwn
            ? '$package has no program in bin/. Name a source file, such as app.dart.'
            : '$package has no program.',
      );
    }
    final names = shown.keys.toList()..sort();
    final told = program == null
        ? '$package has ${names.length} programs'
        : '$package has no program "$program", but';
    throw UsageError(
      [
        '$told:',
        for (final name in names)
          isOwn ? '  bin/${shown[name]}.dart' : '  dartc $package:$name',
      ].join('\n'),
    );
  }
}
