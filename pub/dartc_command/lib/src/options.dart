import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart' show CodeSupply, parseAssets;
import 'package:dartc_sources/dartc_sources.dart' show Packages;

import 'usage.dart';

/// A command that cannot be understood.
final class UsageError(final String message) implements Exception;

/// What a command asks for.
final class CommandOptions._({
  required final Command command,
  required final String source,

  /// Where the result goes. Only [Command.build] has one.
  required final String output,

  /// What the program is given that [Command.run] runs, or where the tests are
  /// that [Command.test] runs.
  required final List<String> arguments,

  /// The most files whose tests run at once, if that is given.
  required final int? concurrency,

  /// The kind of library, or null for an executable.
  required final LibraryKind? kind,
  required final String? header,
  required final String? installName,
  required final Map<String, CodeSupply> supplies,
  required final bool runsHooks,
  required final bool reportsAssets,

  /// Whether the program loads what it imports deferred from files.
  required final bool splits,
  required final bool reportsTimes,
  required final CompileOptions compile,
}) {
  /// What the program that dartc runs is told, which is where its packages are.
  /// A program does not know where it was compiled.
  Map<String, String> get environment => {
    'DARTC_PACKAGE_CONFIG': ?Packages.fileAround(source)?.path,
  };

  /// Throws [UsageError] if [given] does not make a command.
  factory(Arguments given) {
    final command = given.command, output = given.last(.output);
    final sources = [
      if (command == .test) _tests,
      ...given.sources,
      if (command == .test && given.sources.isEmpty) 'test',
    ];
    final source = sources.firstOrNull;
    if (source == null) {
      throw given.error('Name a source file, such as app.dart.');
    }
    if (command != .test &&
        !source.endsWith('.dart') &&
        !File(source).existsSync()) {
      throw UsageError(
        'There is no command or file "$source".\n'
        '${source == 'upgrade' ? 'To update packages, run "dartc update".' : 'Run "dartc --help" for the commands.'}',
      );
    }
    if (sources.length > 1 && command != .run && command != .test) {
      throw given.error('Only one source file can be given: ${sources[1]}');
    }
    if (output == null && command == .build) {
      throw given.error('Name the file to write, such as -o app.');
    }
    final kind = _kindOf(given.last(.emit) ?? 'exe');
    final target = _targetOf(given.last(.target));
    _requireFitting(given, kind, target);
    return CommandOptions._(
      command: command,
      source: source,
      output:
          output ??
          (command != .test
              ? ''
              : Platform.isWindows
              ? '$_tests.exe'
              : '$_tests.program'),
      arguments: sources.sublist(1),
      concurrency: _numberOf(given, .concurrency),
      kind: kind,
      header: given.last(.header),
      installName: given.last(.installName),
      supplies: _suppliesOf(given.all(.asset)),
      runsHooks: !given.has(.noHooks),
      reportsAssets: given.has(.reportAssets),
      splits: given.has(.split),
      reportsTimes: given.has(.timings),
      compile: CompileOptions(
        target: target,
        define: {for (final text in given.all(.define)) ..._definition(text)},
        enableAsserts: command == .test || given.has(.enableAsserts),
        symbols: given.has(.symbols),
        threads: _numberOf(given, .threads),
        optimize: !given.has(.noOptimize),
      ),
    );
  }

  /// Throws [UsageError] if an option is not for the [kind] of result or not
  /// for the [target].
  static void _requireFitting(
    Arguments given,
    LibraryKind? kind,
    Target target,
  ) {
    if (kind == null) {
      if (given.has(.header)) throw UsageError('Only libraries have headers.');
    } else {
      for (final option in const [
        Option.asset,
        Option.noHooks,
        Option.reportAssets,
        Option.split,
      ]) {
        if (given.has(option)) {
          throw UsageError('${option.name} is for programs.');
        }
      }
    }
    if (given.command != .check && !target.makes(kind)) {
      throw UsageError(
        'dartc makes no ${kind == null ? 'executable' : '${kind.name} library'} '
        'for ${target.label}.',
      );
    }
    if (given.has(.installName) &&
        (kind != .shared || target.system != .macos)) {
      throw UsageError('Only macOS shared libraries have an install name.');
    }
  }

  static LibraryKind? _kindOf(String name) {
    if (name == 'exe') return null;
    for (final kind in LibraryKind.values) {
      if (kind.name == name) return kind;
    }
    throw UsageError('Expected --emit exe, object, static or shared: $name');
  }

  static Target _targetOf(String? name) {
    if (name == null) {
      return hostTarget ??
          (throw UsageError('Tell a --target; this machine is none.'));
    }
    final label = name.replaceAll('-', '_');
    for (final target in Target.values) {
      if (target.label == label) return target;
    }
    throw UsageError('Unknown target: $name');
  }

  /// The program that [Command.test] makes of all tests.
  static const _tests = '.dart_tool/dartc/test.dart';

  static int? _numberOf(Arguments given, Option option) {
    final text = given.last(option);
    if (text == null) return null;
    final number = int.tryParse(text, radix: 10);
    if (number == null || number < 1) {
      throw UsageError('Expected ${option.name} <number> of 1 or more: $text');
    }
    return number;
  }

  static Map<String, CodeSupply> _suppliesOf(List<String> assets) {
    try {
      return parseAssets(assets);
    } on FormatException catch (error) {
      throw UsageError(error.message);
    }
  }

  static Map<String, String> _definition(String text) {
    final at = text.indexOf('=');
    if (at <= 0) throw UsageError('Expected name=value: $text');
    final name = text.substring(0, at);
    if (name.startsWith('dart.')) {
      throw UsageError('Only the compiler tells what $name is.');
    }
    return {name: text.substring(at + 1)};
  }
}

/// The arguments of a command by the options that they belong to.
final class Arguments._(final Command command) {
  /// Reads [arguments], which start with the name of a command, or else are
  /// for [Command.build].
  factory(List<String> arguments) {
    for (final command in Command.values) {
      if (command.name == arguments.first) {
        return Arguments._(command).._read(arguments.sublist(1).iterator);
      }
    }
    return Arguments._(.build).._read(arguments.iterator);
  }

  /// The source, and behind it all that is for the program that is run.
  final sources = <String>[];
  var wantsHelp = false;
  final _values = <Option, List<String>>{};

  void _read(Iterator<String> rest) {
    while (rest.moveNext()) {
      final argument = rest.current;
      final isForProgram = command == .run && sources.isNotEmpty;
      if (isForProgram || !argument.startsWith('-')) {
        sources.add(argument);
      } else if (argument == '-h' || argument == '--help') {
        wantsHelp = true;
      } else {
        _readOption(argument, rest);
      }
    }
  }

  void _readOption(String argument, Iterator<String> rest) {
    if (argument.startsWith('-D') && argument.length > 2) {
      return _add(.define, argument.substring(2));
    }
    final equals = argument.indexOf('=');
    final name = equals < 0 ? argument : argument.substring(0, equals);
    final option =
        _optionOf(name) ?? (throw error('Unknown option: $argument'));
    if (!option.commands.contains(command)) {
      throw error('dartc ${command.name} does not take ${option.name}.');
    }
    if (option.value == null) {
      if (equals >= 0) throw error('${option.name} takes no value: $argument');
      _add(option, '');
    } else if (equals >= 0) {
      _add(option, argument.substring(equals + 1));
    } else if (rest.moveNext()) {
      _add(option, rest.current);
    } else {
      throw error('Missing value for $argument.');
    }
  }

  static Option? _optionOf(String name) {
    for (final option in Option.values) {
      if (option.name == name || option.short == name) return option;
    }
    return null;
  }

  void _add(Option option, String value) => (_values[option] ??= []).add(value);

  bool has(Option option) => _values.containsKey(option);

  List<String> all(Option option) => _values[option] ?? const [];

  /// The value of [option], of which the last one counts.
  String? last(Option option) => _values[option]?.last;

  /// Whether errors are objects of JSON.
  bool get writesJson => switch (last(.diagnostics)) {
    null || 'text' => false,
    'json' => true,
    final other => throw error('Expected --diagnostics text or json: $other'),
  };

  UsageError error(String message) => UsageError(
    '$message\nRun "dartc ${command.name} --help" for its options.',
  );
}
