import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart'
    show CompileOptions, LibraryKind, Optimization, hostTarget, writeOutput;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_driver/dartc_driver.dart' show buildCli, readNativeAssets;
import 'package:dartc_compiler/source.dart';

import 'compile.dart';

const _usage = '''
Usage: dartc <source.dart> -o <output> [options]
       dartc build cli [options]  build with what build hooks make; see -h

  --kind <kind>        exe, which is the default, object, static or shared
  --target <target>    macos-arm64, linux-arm64 or linux-x64
  --install-name <id>  name used to load a macOS shared library
  --header <file.h>    where to write declarations for C
  --native-assets <file>  where @Native finds assets, as dart build writes it
  -D<name>=<value>     what fromEnvironment knows; also --define <name>=<value>
  --enable-asserts     check assertions
  --symbols            keep the names of functions for profilers and debuggers
  --experimental-ssa   use the SSA compiler for macOS ARM64 objects and executables
  --no-simplify-mir    disable optional SSA MIR optimization
  --workers <count>    SSA compiler workers (default: automatic, up to host CPUs)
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
}) async {
  if (arguments case ['build', 'cli', ...final rest]) {
    return buildCli(
      rest,
      output: output,
      errors: errors,
      targets: [for (final target in Target.values) target.label],
      host: hostTarget?.label,
      compile: (arguments) =>
          runCommand(arguments, output: output, errors: errors, sdk: sdk),
    );
  }
  if (arguments.contains('-h') || arguments.contains('--help')) {
    output.writeln(_usage);
    return 0;
  }
  try {
    await _Command(arguments, sdk).run();
    return 0;
  } on _UsageError catch (error) {
    errors.writeln(error.message);
    return 64;
  } on CompileFailure catch (failure) {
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
  String? _header, _installName, _nativeAssets;
  LibraryKind? _kind;
  Target? _target = hostTarget;
  bool _checksAssertions = false;
  bool _namesFunctions = false;
  bool _experimentalSsa = false;
  int? _workers;
  final _optimizations = {...Optimization.values};
  final _environment = <String, String>{};

  this {
    final sources = <String>[];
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
        case '--native-assets':
          _nativeAssets = value('--native-assets');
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
        case '--experimental-ssa':
          _experimentalSsa = true;
        case '--no-simplify-mir':
          _optimizations.remove(Optimization.simplifyMir);
        case '--workers':
          final count = int.tryParse(value('--workers'));
          if (count == null || count < 1) {
            throw _UsageError('--workers requires a positive integer.');
          }
          _workers = count;
        case final name when name.startsWith('-D'):
          _define(argument.substring(2));
        case final name when name.startsWith('-'):
          throw _UsageError('Unknown option: $argument\n$_usage');
        default:
          sources.add(argument);
      }
    }
    if (sources.length != 1 || output == null) throw _UsageError(_usage);
    if (_header != null && _kind == null) {
      throw _UsageError('Only libraries have headers.');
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

  Future<void> run() async {
    final target =
        _target ??
        (throw _UsageError('Tell a --target; this machine is none.'));
    if (_nativeAssets case final path?) {
      try {
        _environment['dart.dartc.native-assets'] = readNativeAssets(
          File(path).readAsStringSync(),
          target.label,
          isProgram: _kind == null,
        );
      } on FormatException catch (error) {
        throw _UsageError('Not native assets: $path: ${error.message}');
      } on FileSystemException catch (error) {
        throw _UsageError('Not native assets: $path: ${error.message}');
      }
    }
    final options = CompileOptions(
      target: target,
      environment: _environment,
      checksAssertions: _checksAssertions,
      namesFunctions: _namesFunctions,
      experimentalSsa: _experimentalSsa,
      workers: _workers,
      optimizations: _optimizations,
    );
    final sdk = await _sdk(options);
    final Uint8List bytes;
    final kind = _kind, header = _header;
    if (kind == null) {
      bytes = await buildProgram(_source, sdk, options);
    } else {
      final library = await buildLibrary(
        _source,
        kind,
        sdk,
        name: _output,
        installName: _installName,
        options: options,
      );
      bytes = library.bytes;
      if (header != null) File(header).writeAsStringSync(library.header);
    }
    final isExecutable = kind == null || kind == .shared;
    writeOutput(bytes, _output, isExecutable: isExecutable);
  }
}
