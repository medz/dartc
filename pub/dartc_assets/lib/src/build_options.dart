import 'dart:io';

const buildUsage = '''
Usage: dartc build cli [options]

Builds a program and what the build hooks of its packages make, as
`dart build cli` does:

  <output>/bundle/bin/<program>
  <output>/bundle/lib/<dynamic libraries>

  -o, --output <path>    where the bundle goes; build/cli/<os>_<arch>/ by default
  -t, --target <path>    the entry point; the only Dart file in bin/ by default
  --target-os <os>       macos or linux; this machine's by default
  --target-arch <arch>   arm64 or x64; this machine's by default
  --root-package <name>  the package whose hooks run, with its dependencies
  --enable-asserts       check assertions
  -h, --help             show this''';

/// A build that cannot be done, with its exit code.
final class BuildRefusal(final String message, [final int code = 255])
    implements Exception;

/// What `dartc build cli` is told in its arguments. The targets are what the
/// compiler builds for, such as `linux_x64`, and the host is the one this
/// machine is, if any.
final class BuildOptions(
  List<String> arguments,
  List<String> targets,
  String? host,
) {
  late final String entry, output, os, architecture;
  String? rootPackage;
  bool checksAssertions = false;

  this {
    String? entry, output, os, architecture;
    final rest = arguments.iterator;
    while (rest.moveNext()) {
      final argument = rest.current;
      // A short option can have its value right after it, as in `-obuild`.
      final isJoined = RegExp(r'^-[ot][^=]').hasMatch(argument);
      final name = isJoined
          ? argument.substring(0, 2)
          : argument.split('=').first;
      // What follows the name of an option, in the same argument or the next.
      String value() {
        if (isJoined) return argument.substring(2);
        if (argument.length > name.length) {
          return argument.substring(name.length + 1);
        }
        if (rest.moveNext()) return rest.current;
        throw BuildRefusal('Missing value for $name.', 64);
      }

      switch (name) {
        case '-o' || '--output':
          output = value();
        case '-t' || '--target':
          entry = value();
        case '--target-os':
          os = value();
        case '--target-arch':
          architecture = value();
        case '--root-package':
          rootPackage = value();
        case '--enable-asserts' when argument == name:
          checksAssertions = true;
        case '--no-enable-asserts' when argument == name:
          checksAssertions = false;
        default:
          throw BuildRefusal('Unexpected argument: $argument\n$buildUsage', 64);
      }
    }
    final [hostOs, hostArchitecture] = host?.split('_') ?? [null, null];
    this.os = os ?? hostOs ?? (throw _noTarget);
    this.architecture = architecture ?? hostArchitecture ?? (throw _noTarget);
    if (!targets.contains(target)) {
      throw BuildRefusal(
        'Unsupported target platform ${this.os}-${this.architecture}.\n'
        'Supported target platforms: '
        '${[for (final target in targets) target.replaceAll('_', '-')].join(', ')}',
        64,
      );
    }
    this.entry = entry ?? _onlyProgram();
    this.output = output ?? 'build/cli/$target/';
  }

  static final _noTarget = BuildRefusal(
    'Tell --target-os and --target-arch; this machine is none.',
    64,
  );

  /// The target as the compiler and native assets files name it.
  String get target => '${os}_$architecture';

  static String _onlyProgram() {
    final bin = Directory('bin');
    final programs = bin.existsSync()
        ? [
            for (final file in bin.listSync().whereType<File>())
              if (file.path.endsWith('.dart')) file.path,
          ]
        : const <String>[];
    if (programs case [final program]) return program;
    throw BuildRefusal(
      programs.isEmpty
          ? "No entry point was specified. Use '--target <path>'."
          : 'There are multiple possible targets in the `bin/` directory, '
                "and the target wasn't specified.",
    );
  }
}
