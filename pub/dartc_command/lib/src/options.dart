import 'dart:io';

import 'package:dartc/compiler.dart';
import 'package:dartc_driver/dartc_driver.dart' show CodeSupply, parseAssets;
import 'package:dartc_sources/dartc_sources.dart' show Packages;

import 'entry.dart';
import 'packages.dart';
import 'test_files.dart';
import 'usage.dart';

/// A command that cannot be understood.
final class UsageError(final String message) implements Exception;

/// What a command asks for.
final class CommandOptions._({
  required final Command command,
  required final Entry entry,

  /// Where the result goes. Only those of [Command.build] and [Command.test]
  /// have a place.
  required final String output,

  /// Whether the command does not tell the [output].
  required final bool choosesOutput,

  /// What the program is given that [Command.run] runs, or where the tests are
  /// that [Command.test] runs.
  required final List<String> arguments,

  /// What [Command.test] tells `package:test` about which tests run and how.
  required final List<String> choice,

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

  /// Where the lines of the calls go, if the command asks for them.
  required final String? debugFile,
  required final bool reportsTimes,

  /// Whether the program runs again each time that its source changes.
  required final bool watches,
  required final CompileOptions compile,
}) {
  String get source => entry.source;

  /// The configuration file that tells where the packages of the program are.
  late final String? configuration =
      entry.configuration ?? Packages.fileAround(source)?.path;

  /// The directory of the project, or else of the source.
  String get root =>
      '${switch (configuration) {
        final file? => File(file).absolute.parent.parent.uri,
        null => File(source).absolute.parent.uri,
      }}';

  /// What the program that dartc runs is told, which is where its packages are.
  /// A program does not know where it was compiled.
  Map<String, String> get environment => {
    'DARTC_PACKAGE_CONFIG': ?configuration,
  };

  /// Throws [UsageError] if [given] does not make a command for [entry].
  factory(Arguments given, Entry entry) {
    final Arguments(:command, :sources) = given;
    if (sources.length > 1 && command != .run && command != .test) {
      throw given.error('Only one source file can be given: ${sources[1]}');
    }
    final kind = _kindOf(given.last(.emit) ?? 'exe');
    final output = given.last(.output);
    if (output == null && command == .build && kind != null) {
      throw given.error('Name the library to write with -o.');
    }
    final target = _targetOf(given.last(.target));
    _requireFitting(given, kind, target);
    return CommandOptions._(
      command: command,
      entry: entry,
      output:
          output ??
          switch (command) {
            .test =>
              '${entry.source}${Platform.isWindows ? '.exe' : '.program'}',
            .build => _outputOf(entry, target),
            _ => '',
          },
      choosesOutput: output == null && command == .build,
      arguments: switch (command) {
        .test when sources.isEmpty => testsHere(),
        .test => sources,
        _ => sources.skip(1).toList(),
      },
      choice: [
        for (final option in const [
          Option.testName,
          Option.plainName,
          Option.tags,
          Option.excludeTags,
          Option.preset,
          Option.timeout,
        ])
          for (final value in given.all(option)) '${option.name}=$value',
      ],
      concurrency: _numberOf(given, .concurrency),
      kind: kind,
      header: given.last(.header),
      installName: given.last(.installName),
      supplies: _suppliesOf(given.all(.asset)),
      runsHooks: !given.has(.noHooks),
      reportsAssets: given.has(.reportAssets),
      splits: given.has(.split),
      debugFile: given.last(.saveDebuggingInfo),
      reportsTimes: given.has(.timings),
      watches: given.has(.watch),
      compile: CompileOptions(
        target: target,
        define: {
          for (final text in given.all(.define)) ..._definition(text),
          if (given.has(.saveDebuggingInfo)) 'dartc.addresses': 'true',
        },
        enableAsserts: command == .test || given.has(.enableAsserts),
        symbols: given.has(.symbols),
        threads: _numberOf(given, .threads),
        isolatePerThread: given.has(.isolatePerThread),
        optimize: !given.has(.noOptimize),
        libc: !given.has(.noLibc),
      ),
    );
  }

  /// Where the program goes if the command does not tell: `build/` of the
  /// project here.
  static String _outputOf(Entry entry, Target target) {
    final own = projectHere, here = Directory.current.path;
    final root = own == null || own == here ? '' : '$own/';
    final end = target.system == .windows ? '.exe' : '';
    return '${root}build/${entry.name}$end';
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
      if (given.has(.isolatePerThread)) {
        throw UsageError('Only a library has an isolate for each thread.');
      }
    } else {
      for (final option in const [
        Option.asset,
        Option.noHooks,
        Option.reportAssets,
        Option.split,
        Option.saveDebuggingInfo,
      ]) {
        if (given.has(option)) {
          throw UsageError('${option.name} is for programs.');
        }
      }
    }
    if (given.has(.split) && given.has(.saveDebuggingInfo)) {
      throw UsageError(
        '${Option.saveDebuggingInfo.name} is not supported with '
        '${Option.split.name} yet.',
      );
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
    if (name.startsWith('dart.') || name.startsWith('dartc.library.')) {
      throw UsageError('Only the compiler tells what $name is.');
    }
    return {name: text.substring(at + 1)};
  }
}

/// The arguments of a command by the options that they belong to.
final class Arguments._(
  final Command command, {

  /// Whether they start with the name of the [command].
  required final bool isNamed,
}) {
  /// Reads [arguments], which start with the name of a command, or else are
  /// for [Command.run].
  factory(List<String> arguments) {
    for (final command in Command.values) {
      if (command.name == arguments.first) {
        return Arguments._(command, isNamed: true)
          .._read(arguments.sublist(1).iterator);
      }
    }
    return Arguments._(.run, isNamed: false).._read(arguments.iterator);
  }

  /// The source or template, and behind it all that is for its program.
  final sources = <String>[];
  var wantsHelp = false;
  final _values = <Option, List<String>>{};

  void _read(Iterator<String> rest) {
    while (rest.moveNext()) {
      final argument = rest.current;
      final isForProgram =
          (command == .run || command == .create) && sources.isNotEmpty;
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
    '$message\n'
    '${isNamed ? '' : 'Without a command, dartc runs a program.\n'}Run "dartc ${command.name} --help" for its options.',
  );
}
