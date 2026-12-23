import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart' show CodeSupply, parseAssets;

const usage = '''
Usage: dartc <source.dart> -o <output> [options]

  --kind <kind>        exe, which is the default, object, static or shared
  --target <target>    macos-arm64, macos-x64, linux-arm64, linux-x64,
                       windows-arm64, windows-x64, ios-arm64,
                       ios-simulator-arm64, android-arm64 or android-x64;
                       iOS takes objects and static libraries, and Android
                       libraries of every kind. A shared library of Windows
                       gets an import library beside it
  --install-name <id>  name used to load a macOS shared library
  --header <file.h>    where to write declarations for C
  -D<name>=<value>     what fromEnvironment knows; also --define <name>=<value>
  --enable-asserts     check assertions
  --symbols            keep the names of functions for profilers and debuggers
  --no-simplify-mir    leave out optional optimization
  --parallel[=auto]    schedule independent work on native threads
                       (experimental, off by default). Counts exclude the caller.
  --parallel=0         disable automatic parallelism
  --parallel=N,auto    keep N workers on demand and expand automatically
  --parallel=N,none    use up to N workers without dynamic expansion
  --parallel=N,M       keep N workers on demand and expand up to M
  --split              write what the program imports deferred to files in
                       <output>.features, which it loads when they are needed;
                       for macOS and Linux
  --asset <id>=<supply>
                       supply a code asset: a library file, which is placed
                       in lib/ beside the executable, system:<name> or process
  --no-hooks           run no build hooks of the program's packages
  --report-assets      report the build hooks and where each code asset is
                       found
  -h, --help           show this''';

/// A command that cannot be understood.
final class UsageError(final String message) implements Exception;

/// The options that take no value.
const _switches = {
  '--enable-asserts',
  '--symbols',
  '--no-simplify-mir',
  '--no-hooks',
  '--report-assets',
  '--split',
};

/// The options whose value follows, in the same argument after `=` or as the
/// next argument.
const _valued = {
  '-o',
  '--kind',
  '--target',
  '--install-name',
  '--header',
  '--define',
  '--asset',
};

/// What a command asks for.
final class CommandOptions._({
  required final String source,
  required final String output,

  /// The kind of library, or null for an executable.
  required final LibraryKind? kind,
  required final String? header,
  required final String? installName,
  required final Map<String, CodeSupply> supplies,
  required final bool runsHooks,
  required final bool reportsAssets,

  /// Whether the program loads what it imports deferred from files.
  required final bool splits,
  required final CompileOptions compile,
}) {
  /// Throws [UsageError] if [arguments] do not make a command.
  factory(List<String> arguments) {
    final given = _Arguments(arguments);
    final source = given.sources.singleOrNull, output = given.last('-o');
    if (source == null || output == null) throw UsageError(usage);
    final kind = _kindOf(given.last('--kind') ?? 'exe');
    final target = _targetOf(given.last('--target'));
    final assets = given.values['--asset'] ?? const [];
    final header = given.last('--header');
    final installName = given.last('--install-name');
    final runsHooks = !given.has('--no-hooks');
    final reportsAssets = given.has('--report-assets');
    if (kind == null) {
      if (header != null) throw UsageError('Only libraries have headers.');
    } else if (assets.isNotEmpty || reportsAssets || !runsHooks) {
      throw UsageError(
        '--asset, --no-hooks and --report-assets are for executables.',
      );
    }
    if (!target.makes(kind)) {
      throw UsageError(
        'dartc makes no ${kind == null ? 'executable' : '${kind.name} library'} '
        'for ${target.label}.',
      );
    }
    final splits = given.has('--split');
    if (splits &&
        (kind != null || target.system != .macos && target.system != .linux)) {
      throw UsageError('--split is for executables for macOS and Linux.');
    }
    if (installName != null && (kind != .shared || target.system != .macos)) {
      throw UsageError('Only macOS shared libraries have an install name.');
    }
    return CommandOptions._(
      source: source,
      output: output,
      kind: kind,
      header: header,
      installName: installName,
      supplies: _suppliesOf(assets),
      runsHooks: runsHooks,
      reportsAssets: reportsAssets,
      splits: splits,
      compile: CompileOptions(
        target: target,
        environment: {
          for (final given in given.values['--define'] ?? const <String>[])
            ..._definition(given),
        },
        checksAssertions: given.has('--enable-asserts'),
        namesFunctions: given.has('--symbols'),
        parallel: given.parallel,
        optimizations: {
          for (final pass in Optimization.values)
            if (pass != .simplifyMir || !given.has('--no-simplify-mir')) pass,
        },
      ),
    );
  }

  static LibraryKind? _kindOf(String name) => name == 'exe'
      ? null
      : LibraryKind.values.where((kind) => kind.name == name).firstOrNull ??
            (throw UsageError('Unknown kind of output: $name'));

  static Target _targetOf(String? name) {
    if (name == null) {
      return hostTarget ??
          (throw UsageError('Tell a --target; this machine is none.'));
    }
    final label = name.replaceAll('-', '_');
    return Target.values.where((target) => target.label == label).firstOrNull ??
        (throw UsageError('Unknown target: $name'));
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
final class _Arguments(List<String> arguments) {
  final sources = <String>[];
  final switches = <String>{};
  final values = <String, List<String>>{};
  Parallelism parallel = .off;

  this {
    final rest = arguments.iterator;
    while (rest.moveNext()) {
      final argument = rest.current;
      if (!argument.startsWith('-')) {
        sources.add(argument);
        continue;
      }
      if (argument.startsWith('-D')) {
        final text = argument.substring(2);
        _add('--define', text.isEmpty ? _next(rest, '-D') : text);
        continue;
      }
      final equals = argument.indexOf('=');
      final name = equals < 0 ? argument : argument.substring(0, equals);
      final value = equals < 0 ? null : argument.substring(equals + 1);
      if (name == '--parallel') {
        parallel =
            Parallelism.tryParse(value ?? 'auto') ??
            (throw UsageError('Invalid --parallel policy: $argument\n$usage'));
      } else if (_valued.contains(name)) {
        _add(name, value ?? _next(rest, name));
      } else if (_switches.contains(argument)) {
        switches.add(argument);
      } else {
        throw UsageError('Unknown option: $argument\n$usage');
      }
    }
  }

  static String _next(Iterator<String> rest, String name) => rest.moveNext()
      ? rest.current
      : throw UsageError('Missing value for $name.');

  void _add(String name, String value) => (values[name] ??= []).add(value);

  bool has(String name) => switches.contains(name);

  /// The value of [name], of which the last one counts.
  String? last(String name) => values[name]?.last;
}
