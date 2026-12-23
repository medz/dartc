import 'dart:async';
import 'dart:io';

import 'package:dartc/compiler_api.dart'
    show
        CompileOptions,
        LibraryKind,
        Optimization,
        Parallelism,
        hostTarget,
        writeExecutable,
        writeLibrary;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import 'compile.dart';

const _usage = '''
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
  --only-ssa           refuse a program that SSA cannot build completely
  --report-backend     tell which compiler built the output, ssa or legacy
  --no-simplify-mir    disable optional SSA MIR optimization
  --parallel[=auto]    schedule independent SSA work on native threads
                       (experimental, off by default). Counts exclude the caller.
  --parallel=0         disable automatic parallelism
  --parallel=N,auto    keep N workers on demand and expand automatically
  --parallel=N,none    use up to N workers without dynamic expansion
  --parallel=N,M       keep N workers on demand and expand up to M
  --asset <id>=<supply>
                       supply a code asset: a library file, which is placed
                       in lib/ beside the executable, system:<name> or process
  --no-hooks           run no build hooks of the program's packages
  --report-assets      report the build hooks and where each code asset is
                       found
  -h, --help           show this''';

/// A command that cannot be understood.
final class _UsageError(final String message) implements Exception;

/// Compiles as [arguments] tell, with the SDK that [sdk] gives. Gives the exit
/// code.
Future<int> runCommand(
  List<String> arguments, {
  required StringSink output,
  required StringSink errors,
  required FutureOr<SdkSources> Function(CompileOptions) sdk,
  SsaExecutableContract? executableContract,
}) async {
  if (arguments.contains('-h') || arguments.contains('--help')) {
    output.writeln(_usage);
    return 0;
  }
  try {
    await _Command(arguments, sdk).run(output, executableContract);
    return 0;
  } on _UsageError catch (error) {
    errors.writeln(error.message);
    return 64;
  } on CompileFailure catch (failure) {
    errors.writeln(failure);
    return 1;
  } on SsaVerificationError catch (failure) {
    errors.writeln(failure);
    return 1;
  } on AssetFailure catch (failure) {
    errors.writeln(failure);
    return 1;
  } on IOException catch (error) {
    errors.writeln(error);
    return 1;
  }
}

final class _Command(
  List<String> arguments,
  final FutureOr<SdkSources> Function(CompileOptions) _sdk,
) {
  late final String _source, _output;
  String? _header, _installName;
  LibraryKind? _kind;
  Target? _target = hostTarget;
  bool _checksAssertions = false;
  bool _namesFunctions = false;
  bool _onlySsa = false;
  bool _reportBackend = false;
  var _parallel = Parallelism.off;
  late final Map<String, CodeSupply> _supplies;
  bool _reportsAssets = false;
  bool _runsHooks = true;
  final _optimizations = {...Optimization.values};
  final _environment = <String, String>{};

  this {
    final sources = <String>[], assets = <String>[];
    String? output;
    final rest = arguments.iterator;
    while (rest.moveNext()) {
      final argument = rest.current;
      // What follows the name of an option, in the same argument or the next.
      String value(String name) {
        if (argument.startsWith('$name=')) {
          return argument.substring(name.length + 1);
        }
        if (rest.moveNext()) return rest.current;
        throw _UsageError('Missing value for $name.');
      }

      switch (argument.split('=').first) {
        case '-o':
          output = value('-o');
        case '--install-name':
          _installName = value('--install-name');
        case '--header':
          _header = value('--header');
        case '--kind':
          _kind = _kindOf(value('--kind'));
        case '--target':
          _target = _targetOf(value('--target'));
        case '--define':
          _define(value('--define'));
        case '-D':
          _define(value('-D'));
        case '--enable-asserts':
          _checksAssertions = true;
        case '--symbols':
          _namesFunctions = true;
        case '--only-ssa':
          _onlySsa = true;
        case '--report-backend':
          _reportBackend = true;
        case '--asset':
          assets.add(value('--asset'));
        case '--report-assets':
          _reportsAssets = true;
        case '--no-hooks':
          _runsHooks = false;
        case '--no-simplify-mir':
          _optimizations.remove(Optimization.simplifyMir);
        case '--parallel':
          _parallel = argument == '--parallel'
              ? Parallelism.auto
              : Parallelism.tryParse(value('--parallel')) ??
                    (throw _UsageError(
                      'Invalid --parallel policy: $argument\n$_usage',
                    ));
        case final name when name.startsWith('-D'):
          _define(argument.substring(2));
        case final name when name.startsWith('-'):
          throw _UsageError('Unknown option: $argument\n$_usage');
        default:
          sources.add(argument);
      }
    }
    if (sources.length != 1 || output == null) throw _UsageError(_usage);
    if (_kind != null && (assets.isNotEmpty || _reportsAssets || !_runsHooks)) {
      throw _UsageError(
        '--asset, --no-hooks and --report-assets are for executables.',
      );
    }
    try {
      _supplies = parseAssets(assets);
    } on FormatException catch (error) {
      throw _UsageError(error.message);
    }
    if (_header != null && _kind == null) {
      throw _UsageError('Only libraries have headers.');
    }
    if (_target case final target? when !target.makes(_kind)) {
      throw _UsageError(
        'dartc makes no ${_kind == null ? 'executable' : '${_kind!.name} library'} '
        'for ${target.label}.',
      );
    }
    if (_installName != null &&
        (_kind != LibraryKind.shared ||
            _target?.system != OperatingSystem.macos)) {
      throw _UsageError('Only macOS shared libraries have an install name.');
    }
    _source = sources.single;
    _output = output;
  }

  static LibraryKind? _kindOf(String name) {
    if (name == 'exe') return null;
    return LibraryKind.values.where((kind) => kind.name == name).firstOrNull ??
        (throw _UsageError('Unknown kind of output: $name'));
  }

  static Target _targetOf(String name) =>
      Target.values
          .where((target) => target.label == name.replaceAll('-', '_'))
          .firstOrNull ??
      (throw _UsageError('Unknown target: $name'));

  void _define(String declaration) {
    final at = declaration.indexOf('=');
    if (at <= 0) throw _UsageError('Expected name=value: $declaration');
    final name = declaration.substring(0, at);
    if (name.startsWith('dart.')) {
      throw _UsageError('Only the compiler tells what $name is.');
    }
    _environment[name] = declaration.substring(at + 1);
  }

  Future<void> run(StringSink output, SsaExecutableContract? contract) async {
    final target =
        _target ??
        (throw _UsageError('Tell a --target; this machine is none.'));
    final options = CompileOptions(
      target: target,
      environment: _environment,
      checksAssertions: _checksAssertions,
      namesFunctions: _namesFunctions,
      parallel: _parallel,
      optimizations: _optimizations,
    );
    final sdk = await _sdk(options);
    final kind = _kind, header = _header;
    if (kind == null) {
      final hooks = _runsHooks
          ? await runBuildHooks(
              _source,
              target.label,
              _supplies,
              _compileHook,
              parallel: _parallel.toString(),
            )
          : null;
      final demands = AssetDemands(hooks?.supplies ?? _supplies);
      final build = await buildExecutable(
        _source,
        sdk.withAssets(demands.placementsFor(target.label)),
        options,
        onlySsa: _onlySsa,
        contract: contract,
        assets: demands,
      );
      final assets = demands.assemble(target.label);
      final image = build.image.stream;
      await assets.placeBeside(_output, () => writeExecutable(image, _output));
      if (_reportsAssets) {
        [...?hooks?.report, ...assets.report].forEach(output.writeln);
      }
      if (_reportBackend) _report(output, build.backend, build.fallback);
      return;
    }
    final library = await buildLibrary(
      _source,
      kind,
      sdk,
      name: _output,
      installName: _installName,
      options: options,
      onlySsa: _onlySsa,
    );
    if (header != null) File(header).writeAsStringSync(library.header);
    writeLibrary(library.bytes, library.linkedNames, _output, kind);
    if (_reportBackend) _report(output, library.backend, library.fallback);
  }

  void _report(StringSink output, Backend backend, SourceProblem? fallback) {
    final target = _target!.label.replaceAll('_', '-');
    output.writeln('backend=${backend.name} target=$target');
    if (fallback != null) output.writeln(fallback);
  }

  /// Builds a build hook for this machine, as `dart` runs hooks, and gives
  /// the files it read.
  Future<({Iterable<String> files, String backend})> _compileHook(
    String source,
    String packages,
    String executable,
  ) async {
    final options = CompileOptions(
      target:
          hostTarget ??
          (throw AssetFailure('dartc builds no programs for this machine.')),
      parallel: _parallel,
    );
    final sources = <String>{};
    final build = await buildExecutable(
      source,
      await _sdk(options),
      options,
      packages: packages,
      sources: sources,
    );
    await writeExecutable(build.image.stream, executable);
    return (files: sources, backend: build.backend.name);
  }
}
