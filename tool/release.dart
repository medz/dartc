import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

const _usage = '''
Usage: dart tool/release.dart <command>

Packages the release and checks it on its target. It uses only dart:
libraries, so the consumer checks need no resolved workspace.

  smoke <catalog.json> <library> [--debug-signal]
      runs the packaged compiler and library on this host
  pub <dartc-pub.tar.gz>
      installs the Pub package into a separate consumer and uses it''';

Future<void> main(List<String> arguments) async {
  switch (arguments) {
    case ['smoke', final catalog, final library, ...final rest]
        when rest.every((option) => option == '--debug-signal'):
      final work = Directory.systemTemp.createTempSync('dartc-release-');
      try {
        final report = await _smoke(
          File(catalog).absolute,
          File(library).absolute,
          Directory(work.resolveSymbolicLinksSync()),
          debug: rest.isNotEmpty,
        );
        stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
      } finally {
        work.deleteSync(recursive: true);
      }
    case ['pub', final archive]:
      final work = Directory.systemTemp.createTempSync('dartc-pub-');
      try {
        await _pub(
          File(archive).absolute,
          Directory(work.resolveSymbolicLinksSync()),
        );
      } finally {
        work.deleteSync(recursive: true);
      }
    default:
      stderr.writeln(_usage);
      exit(64);
  }
}

/// Writes [executable] as the release archive [output] with fixed metadata,
/// and beside it the catalog of its build IDs with those of [library].
Future<void> writeRelease(File executable, File library, File output) async {
  final target = executable.parent.path.split('/').last;
  final version = RegExp(
    r'^version: (\S+)$',
    multiLine: true,
  ).firstMatch(File('pub/dartc/pubspec.yaml').readAsStringSync())![1];
  final artifacts = [
    for (final file in [executable, library]) _artifact(file, target),
  ];
  await _archive(executable, output);
  File('${output.parent.path}/dartc-$target.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({'release': version, 'target': target, 'symbols': 'embedded', 'archive_sha256': _sha256(output), 'artifacts': artifacts})}\n',
  );
}

/// Writes one USTAR entry, `dartc`, compressed by xz.
Future<void> _archive(File executable, File output) async {
  final bytes = executable.readAsBytesSync();
  final header = Uint8List(512);
  void field(int at, int width, String text) =>
      header.setAll(at, ascii.encode(text));
  String octal(int value, int width) =>
      '${value.toRadixString(8).padLeft(width - 1, '0')}\x00';
  field(0, 100, 'dartc');
  field(100, 8, octal(0x1ed, 8));
  field(108, 8, octal(0, 8));
  field(116, 8, octal(0, 8));
  field(124, 12, octal(bytes.length, 12));
  field(136, 12, octal(0, 12));
  field(148, 8, ' ' * 8);
  field(156, 1, '0');
  field(257, 8, 'ustar\x0000');
  final sum = header.fold(0, (sum, byte) => sum + byte);
  field(148, 8, '${sum.toRadixString(8).padLeft(6, '0')}\x00 ');
  final blocks = (bytes.length + 511) ~/ 512;
  // Two zero blocks end the archive, padded to whole 10240-byte records.
  final length = ((1 + blocks + 2) * 512 + 10239) ~/ 10240 * 10240;
  final tar = Uint8List(length)
    ..setAll(0, header)
    ..setAll(512, bytes);
  final xz = await Process.start('xz', ['-6', '-T1', '-c']);
  final compressed = xz.stdout.fold(
    BytesBuilder(copy: false),
    (builder, chunk) => builder..add(chunk),
  );
  xz.stderr.drain<void>();
  xz.stdin.add(tar);
  await xz.stdin.close();
  if (await xz.exitCode != 0) throw StateError('xz failed for ${output.path}');
  output.writeAsBytesSync((await compressed).takeBytes());
}

String _sha256(File file) {
  final result = Process.runSync(Platform.isMacOS ? 'shasum' : 'sha256sum', [
    if (Platform.isMacOS) ...['-a', '256'],
    file.path,
  ]);
  return '${result.stdout}'.split(' ').first;
}

/// The target and platform build ID of [image], from its load command or its
/// named ELF note.
(String, String) _identity(Uint8List image) {
  final data = ByteData.sublistView(image);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);
  int u64(int at) => data.getUint64(at, Endian.little);
  String hex(int at) => [
    for (final byte in image.sublist(at, at + 16))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  if (u32(0) == 0xfeedfacf && u32(4) == 0x100000c) {
    for (var at = 32, i = 0; i < u32(16); i++, at += u32(at + 4)) {
      if (u32(at) == 0x1b && u32(at + 4) == 24) {
        return ('macos_arm64', hex(at + 8));
      }
    }
  } else if (u32(0) == 0x464c457f && image[4] == 2 && image[5] == 1) {
    final table = u64(40), stride = u16(58), count = u16(60);
    final names = u64(table + stride * u16(62) + 24);
    const wanted = '.note.gnu.build-id\x00';
    for (var i = 0; i < count; i++) {
      final at = table + stride * i;
      final name = names + u32(at);
      final named = image.sublist(name, name + wanted.length);
      if (u32(at + 4) != 7 || String.fromCharCodes(named) != wanted) continue;
      final note = u64(at + 24);
      if ((u32(note), u32(note + 4), u32(note + 8), u64(at + 32)) ==
              (4, 16, 3, 32) &&
          u32(note + 12) == 0x00554e47) {
        return (u16(18) == 62 ? 'linux_x64' : 'linux_arm64', hex(note + 16));
      }
    }
  }
  throw StateError('missing dartc image build ID');
}

Map<String, String> _artifact(File file, String target) {
  final image = file.readAsBytesSync();
  final (actual, buildId) = _identity(image);
  if (actual != target) {
    throw StateError('${file.path}: expected $target, got $actual');
  }
  return {
    'file': file.uri.pathSegments.last,
    'build_id': buildId,
    'sha256': _sha256(file),
  };
}

String get _hostTarget {
  final machine = '${Process.runSync('uname', ['-m']).stdout}'.trim();
  final system = Platform.isMacOS ? 'macos' : 'linux';
  return '${system}_${machine == 'x86_64' ? 'x64' : 'arm64'}';
}

Future<String> _output(
  List<String> command, {
  String? directory,
  Map<String, String>? environment,
  bool includeParentEnvironment = true,
}) async {
  final result = await Process.run(
    command.first,
    command.sublist(1),
    workingDirectory: directory,
    environment: environment,
    includeParentEnvironment: includeParentEnvironment,
  );
  if (result.exitCode != 0) {
    throw StateError('$command (${result.exitCode}):\n${result.stderr}');
  }
  return '${result.stdout}';
}

/// Runs the packaged compiler and [library] described by [catalog].
Future<Map<String, Object?>> _smoke(
  File catalog,
  File library,
  Directory work, {
  required bool debug,
}) async {
  final record = jsonDecode(catalog.readAsStringSync()) as Map<String, Object?>;
  final target = _hostTarget;
  final archive = File('${catalog.parent.path}/dartc-$target.tar.xz');
  if (record['target'] != target ||
      _sha256(archive) != record['archive_sha256']) {
    throw StateError(
      '${archive.path} and ${catalog.path} do not match $target',
    );
  }
  await _output(['tar', '-xf', archive.path, '-C', work.path, 'dartc']);
  final compiler = File('${work.path}/dartc');
  final artifacts = record['artifacts'] as List<Object?>;
  final built = [
    for (final file in [compiler, library]) _artifact(file, target),
  ];
  if (jsonEncode(built) != jsonEncode(artifacts)) {
    throw StateError('release build ID or artifact hash mismatch');
  }
  final names = {
    for (final (i, file) in [compiler, library].indexed)
      file.uri.pathSegments.last: await _namedFunctions(
        file,
        built[i]['build_id']!,
      ),
  };
  final environment = {
    'PATH': Platform.environment['PATH']!,
    'HOME': work.path,
    'TMPDIR': work.path,
  };
  final source = File('test/driver/build_identity.dart')
      .copySync('${work.path}/main.dart');
  final program = '${work.path}/probe';
  await _output(
    [compiler.path, source.path, '--symbols', '-o', program],
    directory: work.path,
    environment: environment,
    includeParentEnvironment: false,
  );
  final image = _artifact(File(program), target);
  final outcomes = <String, Map<String, Object?>>{};
  for (final (action, expected) in [
    ('normal', 0),
    ('error', 255),
    ('signal', -ProcessSignal.sigabrt.signalNumber),
  ]) {
    final run = await Process.run(
      program,
      [if (action != 'normal') action],
      workingDirectory: work.path,
      environment: environment,
      includeParentEnvironment: false,
    );
    if (run.exitCode != expected ||
        '${run.stdout}'.trim() != image['build_id']) {
      throw StateError(
        '$action: ${run.exitCode}, ${run.stdout}, ${run.stderr}',
      );
    }
    outcomes[action] = {'exit': run.exitCode};
    if (action == 'error') {
      final frame = RegExp(
        r'^#0\s+(deliberateError) \(.*main\.dart:(\d+)\)',
        multiLine: true,
      ).firstMatch('${run.stderr}');
      if (frame == null || !'${run.stderr}'.contains('release smoke')) {
        throw StateError('${run.stderr}');
      }
      outcomes[action]!.addAll({
        'function': frame[1],
        'line': int.parse(frame[2]!),
      });
    }
  }
  source.writeAsStringSync('void main() => missing();\n');
  outcomes['compile_failure'] = {
    'exit': _compileFailure(library, source, File('${work.path}/invalid')),
  };
  if (debug) {
    outcomes['signal']!.addAll(
      await _symbolizeSignal(program, work, environment),
    );
  }
  return {
    'release': record['release'],
    'target': target,
    'artifacts': artifacts,
    'named_functions': names,
    'program': image,
    'outcomes': outcomes,
  };
}

/// How many Dart functions [file] names, once native tools confirm its ID.
Future<int> _namedFunctions(File file, String buildId) async {
  final String identifier;
  if (Platform.isMacOS) {
    final uuid = await _output(['dwarfdump', '--uuid', file.path]);
    identifier = RegExp(r'UUID: ([\dA-Fa-f-]+)')
        .firstMatch(uuid)![1]!
        .replaceAll('-', '')
        .toLowerCase();
  } else {
    final notes = await _output(['readelf', '-n', file.path]);
    identifier = RegExp(r'Build ID: ([\da-f]+)').firstMatch(notes)![1]!;
  }
  final symbols = await _output(['nm', '-n', file.path]);
  final names = RegExp(
    r'^[\da-f]+ [tT] dart\.\d+\.',
    multiLine: true,
  ).allMatches(symbols).length;
  if (identifier != buildId || names == 0) {
    throw StateError(
      '${file.path}: native tools could not confirm its ID and function names',
    );
  }
  return names;
}

typedef _Invoke = Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>);

/// Compiles [source], which does not compile, through the C entry point.
int _compileFailure(File library, File source, File output) {
  final libc = DynamicLibrary.process();
  final malloc = libc
      .lookupFunction<
        Pointer<Uint8> Function(IntPtr),
        Pointer<Uint8> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final invoke = DynamicLibrary.open(library.path)
      .lookupFunction<
        _Invoke,
        void Function(Pointer<Uint8>, int, Pointer<UintPtr>)
      >('dartc_invoke');
  final request = utf8.encode(
    jsonEncode({
      'command': 'cli',
      'arguments': [source.path, '-o', output.path],
    }),
  );
  final input = malloc(request.length)
    ..asTypedList(request.length).setAll(0, request);
  final out = malloc(4 * sizeOf<UintPtr>()).cast<UintPtr>();
  invoke(input, request.length, out);
  final reply = utf8.decode(
    Pointer<Uint8>.fromAddress(out[0]).asTypedList(out[1]),
  );
  free(Pointer.fromAddress(out[0]));
  free(Pointer.fromAddress(out[2]));
  final answer = jsonDecode(reply) as Map<String, Object?>;
  if (answer['exitCode'] != 1 ||
      !'${answer['stderr']}'.contains(':1:16:') ||
      output.existsSync()) {
    throw StateError('expected a positioned compile failure: $reply');
  }
  return 1;
}

/// The function and offset that lldb shows where [program] raises its signal.
Future<Map<String, Object?>> _symbolizeSignal(
  String program,
  Directory work,
  Map<String, String> environment,
) async {
  final debugger = await _output(
    [
      'lldb',
      '--batch',
      '-o',
      'settings set target.disable-aslr false',
      '-o',
      'run signal',
      '-k',
      'thread backtrace',
      '-k',
      'image list -o -f probe',
      program,
    ],
    directory: work.path,
    environment: environment,
    includeParentEnvironment: false,
  );
  final frame = RegExp(
    r'frame #\d+: (0x[\da-f]+) probe`[^\n]*?\.deliberateSignal\b',
  ).firstMatch(debugger);
  final slide = RegExp(r'\[\s*0\]\s+(0x[\da-f]+) [^\n]*/probe')
      .firstMatch(debugger);
  if (!debugger.contains('signal SIGABRT') || frame == null || slide == null) {
    throw StateError(debugger);
  }
  final address = int.parse(frame[1]!) - int.parse(slide[1]!);
  final symbols = await _output(['nm', '-n', program]);
  final (start, name) =
      [
            for (final match in RegExp(
              r'^([\da-f]+) [tT] (.+)$',
              multiLine: true,
            ).allMatches(symbols))
              (int.parse(match[1]!, radix: 16), match[2]!),
          ]
          .where((symbol) => symbol.$1 <= address)
          .reduce((a, b) => a.$1 >= b.$1 ? a : b);
  if (!name.endsWith('.deliberateSignal')) {
    throw StateError('PC ${address.toRadixString(16)} resolved to $name');
  }
  return {
    'function': name,
    'file_address': '0x${address.toRadixString(16)}',
    'offset': address - start,
  };
}

/// Unpacks the Pub [archive] and uses it from projects outside the checkout.
Future<void> _pub(File archive, Directory root) async {
  final checkout = Directory.current.resolveSymbolicLinksSync();
  if (root.path.startsWith('$checkout/')) {
    throw StateError('set TMPDIR outside the checkout for the Pub consumer');
  }
  final package = Directory('${root.path}/dartc')..createSync();
  await _output(['tar', '-xzf', archive.path, '-C', package.path]);
  if (File('${package.path}/.pubignore').existsSync() ||
      Directory('${package.path}/src').existsSync()) {
    throw StateError('the Pub archive includes checkout-only files');
  }
  final environment = {
    'PUB_CACHE': '${root.path}/cache',
    'DART_SUPPRESS_ANALYTICS': 'true',
  };
  final project = Directory('${root.path}/consumer');
  await _consumer(project, package, environment);
  Future<void> expectOutput(String program, String expected) async {
    final actual = await _output([
      '${project.path}/$program',
    ], directory: project.path);
    if (actual != expected) {
      throw StateError('$program printed $actual, expected $expected');
    }
    stdout.write('$program: $actual');
  }

  await _output(
    ['dart', 'run', 'dartc', 'program.dart', '-DBUILDER=cli', '-o', 'from_cli'],
    directory: project.path,
    environment: environment,
  );
  await expectOutput('from_cli', 'cli: 42\n');
  await _output(
    ['dart', 'run', 'compile.dart'],
    directory: project.path,
    environment: environment,
  );
  await expectOutput('from_api', 'api: 42\n');
  await _output([
    'cc',
    '-std=c11',
    '-Werror=implicit-function-declaration',
    'caller.c',
    'add.o',
    '-lm',
    '-o',
    'from_c',
  ], directory: project.path);
  await expectOutput('from_c', '-4\n');

  final target = _hostTarget;
  final asset =
      'native/$target/${Platform.isMacOS ? 'libdartc.dylib' : 'libdartc.so'}';
  File('${package.path}/$asset').deleteSync();
  // A second project cannot reuse the first project's native hook output.
  final broken = Directory('${root.path}/missing_asset');
  await _consumer(broken, package, environment, offline: true);
  final run = await Process.run(
    'dart',
    ['run', 'dartc', 'program.dart', '-o', 'unexpected'],
    workingDirectory: broken.path,
    environment: environment,
  );
  final told = '${run.stdout}${run.stderr}';
  if (run.exitCode == 0 ||
      !told.contains(asset) ||
      File('${broken.path}/unexpected').existsSync()) {
    throw StateError(
      'expected a missing $asset failure with no output: '
      '${run.exitCode}\n$told',
    );
  }
  stdout.writeln(
    '$target: missing $asset refused (exit ${run.exitCode}), '
    'no executable',
  );
}

/// Resolves [project], a copy of the Pub fixture that depends on [package].
Future<void> _consumer(
  Directory project,
  Directory package,
  Map<String, String> environment, {
  bool offline = false,
}) async {
  project.createSync();
  for (final file in Directory('test/driver/release_pub').listSync()) {
    (file as File).copySync('${project.path}/${file.uri.pathSegments.last}');
  }
  File('${project.path}/pubspec.yaml').writeAsStringSync(
    'name: release_consumer\nenvironment:\n  sdk: ^3.14.0\n'
    'dependencies:\n  dartc:\n    path: ../dartc\n',
  );
  await _output(
    ['dart', 'pub', 'get', if (offline) '--offline'],
    directory: project.path,
    environment: environment,
  );
  final config = File('${project.path}/.dart_tool/package_config.json');
  final packages = (jsonDecode(config.readAsStringSync()) as Map)['packages'];
  final roots = {
    for (final entry in (packages as List).cast<Map<String, Object?>>())
      entry['name']: Directory.fromUri(
        config.uri.resolve(entry['rootUri'] as String),
      ).resolveSymbolicLinksSync(),
  };
  if (roots.remove('dartc') != package.path ||
      roots.remove('release_consumer') != project.path) {
    throw StateError(
      '${config.path}: Pub did not resolve the staged package '
      'and external consumer',
    );
  }
  final cache = environment['PUB_CACHE']!;
  if (roots.values.any((root) => !root.startsWith('$cache/'))) {
    throw StateError(
      '${config.path}: resolved a dependency outside the fresh '
      'Pub cache',
    );
  }
}
