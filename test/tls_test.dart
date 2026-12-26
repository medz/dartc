@Tags(['native', 'shared'])
@Timeout(Duration(minutes: 6))
library;

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/maps.dart';

/// What `pub/tls` says of itself on the Dart VM must be true of programs that
/// dartc builds, and here its use of secrets is judged too.
void main() {
  // Below the package, whose configuration names what the programs import.
  final work = Directory('.dart_tool/tls-suite').absolute
    ..createSync(recursive: true);
  tearDownAll(() => work.deleteSync(recursive: true));

  test('the tests of the package pass when dartc compiles them', () async {
    final files = [
      for (final file in Directory('pub/tls/test').listSync())
        if (file.path.endsWith('_test.dart')) file.absolute.uri,
    ];
    final main = File('${work.path}/main.dart')
      ..writeAsStringSync('''
${[for (final (i, file) in files.indexed) "import '$file' as t$i;"].join('\n')}

void main() {
${[for (var i = 0; i < files.length; i++) '  t$i.main();'].join('\n')}
}
''');
    expect(files, isNotEmpty);
    final executable = await buildByCommand(
      main.path,
      flags: ['--enable-asserts'],
    );
    await expectRuns(executable);
  });

  test('only a server holds the code of its side of a connection', () async {
    for (final isServer in [false, true]) {
      final call = isServer
          ? "HttpServer.bindSecure('::1', 0, SecurityContext())"
          : "HttpServer.bind('::1', 0)";
      final main = File('${work.path}/side.dart')
        ..writeAsStringSync('''
import 'dart:io';

Future<void> main(List<String> hosts) async {
  for (final host in hosts) {
    await HttpClient().getUrl(Uri.https(host));
    await $call;
  }
}
''');
      final program = File(await buildByCommand(main.path)).readAsBytesSync();
      expect(
        latin1.decode(program).contains('A server needs a certificate'),
        isServer,
      );
    }
  });

  // Every instruction and every address that a program reads or writes is the
  // same for some secrets, from its start to its end. No division takes a
  // secret. No branch and no address follows from one, even where these secrets
  // would all go the same way. So secrets do not show in the caches or in what
  // the processor learns of branches. `pub/tls/SECURITY.md` says what this
  // leaves open.
  group('no secret shows in', () {
    late final _Observer observer;
    setUpAll(() async => observer = await _Observer.build(work.path));

    for (final use in [
      'SHA-256',
      'SHA-384',
      'HKDF',
      'HKDF with SHA-384',
      'ChaCha20-Poly1305',
      'AES-128-GCM',
      'AES-256-GCM',
      'opening of ChaCha20-Poly1305',
      'opening of AES-256-GCM',
      'X25519',
      'P-256',
      'numbers of RSA',
      'numbers of P-384',
      'key of ML-KEM',
      'sealing of ML-KEM',
      'opening of ML-KEM',
      'records of TLS 1.3',
      'records of TLS 1.2',
      'secrets of TLS 1.3',
    ]) {
      test(use, () async {
        expect(await observer.leakOf(use), isNull);
        expect(await observer.choiceOf(use), isNull);
      });
    }

    // A processor may have no instructions for the cipher.
    for (final use in [
      'AES-128-GCM',
      'AES-256-GCM',
      'opening of AES-256-GCM',
    ]) {
      test('$use without instructions for it', () async {
        final plain = await observer.plain;
        expect(await plain.leakOf(use), isNull);
        expect(await plain.choiceOf(use), isNull);
      });
    }

    // That a tag is wrong shows, and which byte of it is must not. That random
    // bytes are a key shows, and nothing else of them.
    for (final use in [
      'public key of P-256',
      'signature of P-256',
      'refusal by ChaCha20-Poly1305',
      'refusal by AES-256-GCM',
    ]) {
      test(use, () async => expect(await observer.leakOf(use), isNull));
    }

    test('nothing but where a program shows it', () async {
      expect(await observer.leakOf('nothing'), isNull);
      expect(await observer.choiceOf('nothing'), isNull);
      for (final choice in ['a branch', 'a rare branch', 'an index']) {
        expect(await observer.choiceOf(choice), isNotNull, reason: choice);
      }
      for (final leak in ['a branch', 'an index', 'a division']) {
        expect(await observer.leakOf(leak), isNotNull, reason: leak);
      }
    });
  }, testOn: 'linux');

  test('a processor without instructions for the cipher', () async {
    final program = '${work.path}/portable';
    expect(
      await command([
        'pub/tls/test/support/constant_time.dart',
        '--target=linux-x64',
        '-o',
        program,
      ]),
      (code: 0, output: '', errors: ''),
    );
    final secret = File('${work.path}/portable.secret')
      ..writeAsBytesSync(_secrets.last);
    final results = <String>{};
    for (final processor in ['Nehalem', 'max']) {
      final result = File('${work.path}/portable.$processor');
      final run = ['AES-256-GCM', secret.path, result.path];
      await _read('qemu-x86_64-static', ['-cpu', processor, program, ...run]);
      results.add(base64.encode(result.readAsBytesSync()));
    }
    expect(results, hasLength(1));
  }, testOn: 'linux');
}

/// Watches `pub/tls/test/support/constant_time.dart` compute with secrets.
final class _Observer._(
  final String _work,

  /// Where the file of the program says that it starts, and that it divides.
  final int _entry,
  final Set<int> _divisions,
) {
  static Future<_Observer> build(String work) async {
    final program = '$work/program';
    await writeMap([
      'pub/tls/test/support/constant_time.dart',
      '--threads=1',
      '-o',
      program,
    ]);
    final secrets = '$work/libsecrets.so';
    await _read('cc', [
      '-Wall',
      '-Werror',
      '-O2',
      '-fPIC',
      '-shared',
      'test/tls/undefined.c',
      '-o',
      secrets,
    ]);
    Directory('$work/undefined').createSync();
    await writeMap([
      'test/tls/undefined.dart',
      '--symbols',
      '--threads=1',
      '--asset=secrets=$secrets',
      '-o',
      '$work/undefined/program',
    ]);
    final header = await _read('readelf', ['-h', program]);
    final code = await _read('objdump', ['-d', '--no-show-raw-insn', program]);
    int address(RegExpMatch found) => int.parse(found[1]!, radix: 16);
    return _Observer._(
      work,
      address(RegExp('Entry point.* 0x([0-9a-f]+)').firstMatch(header)!),
      RegExp(
        r'^ *([0-9a-f]+):\s+(?:i?div[bwlq]?|[us]div)\s',
        multiLine: true,
      ).allMatches(code).map(address).toSet(),
    );
  }

  /// The same programs where the function that asks the processor for the
  /// instructions of ciphers says that it has none.
  late final Future<_Observer> plain = () async {
    final work = '$_work/plain';
    Directory(work).createSync();
    for (final part in ['program', 'undefined']) {
      await _read('cp', ['-r', '$_work/$part', work]);
    }
    for (final program in ['program', 'undefined/program']) {
      final row = File('$_work/$program.map')
          .readAsLinesSync()
          .map((line) => line.split('\t'))
          .singleWhere((row) => row[4] == 'dartc:processor.cipherInstructions');
      final file = File('$work/$program').openSync(mode: .append);
      file
        ..setPositionSync(int.parse(row[0]))
        ..writeFromSync(
          Abi.current() == Abi.linuxX64
              ? const [0x31, 0xc0, 0xc3] // XOR EAX, EAX and RET
              : const [0, 0, 0x80, 0xd2, 0xc0, 3, 0x5f, 0xd6], // MOV X0, 0
        )
        ..closeSync();
    }
    return _Observer._(work, _entry, _divisions);
  }();

  /// The divisions of the program that does nothing with its secret.
  late final _harmless = _divisionsOf('nothing', '$_work/nothing');

  /// The first sign of a secret in what the program does for [use], or null.
  Future<String?> leakOf(String use) async {
    final [first, other] = ['$_work/first', '$_work/other'];
    final divisions = await _divisionsOf(use, first);
    for (final division in divisions.difference(await _harmless)) {
      return 'the division at 0x${division.toRadixString(16)}';
    }
    for (final secret in _secrets.skip(1)) {
      await _trace(use, secret, other);
      final compared = await Process.run('cmp', [first, other]);
      if (compared.exitCode != 0) return '${compared.stdout}';
    }
    return null;
  }

  /// The first branch or address of the program that follows from a secret when
  /// it does [use], or null.
  Future<String?> choiceOf(String use) async {
    // The search for leaks of memory would read all that the heap reserves.
    final run = await Process.run('valgrind', [
      '--quiet',
      '--leak-check=no',
      '--error-exitcode=9',
      '$_work/undefined/program',
      use,
    ]);
    if (run.exitCode == 9) return run.stderr as String;
    expect(run.exitCode, 0, reason: '${run.stderr}');
    return null;
  }

  /// Lets the program use [secret] and writes its instructions, reads and
  /// writes to [log], a line for each.
  Future<void> _trace(String use, List<int> secret, String log) async {
    final given = File('$_work/secret')..writeAsBytesSync(secret);
    // Each run has the program and its memory at the same addresses.
    await _read('setarch', [
      '--addr-no-randomize',
      'valgrind',
      '--quiet',
      '--tool=lackey',
      '--basic-counts=no',
      '--trace-mem=yes',
      '--log-file=$log',
      '$_work/program',
      use,
      given.path,
      '$_work/result',
    ]);
  }

  /// The divisions that the program executes for [use]. It leaves its trace in
  /// [log].
  Future<Set<int>> _divisionsOf(String use, String log) async {
    await _trace(use, _secrets.first, log);
    final found = <int>{};
    int? base;
    await for (final line in File(
      log,
    ).openRead().transform(ascii.decoder).transform(const LineSplitter())) {
      if (!line.startsWith('I')) continue;
      final at = int.parse(line.substring(3, line.indexOf(',')), radix: 16);
      base ??= at - _entry;
      if (_divisions.contains(at - base)) found.add(at - base);
    }
    return found;
  }
}

/// All zeros, all ones, and some of both.
final _secrets = [
  List.filled(32, 0),
  List.filled(32, 255),
  for (final seed in [1, 2])
    [
      for (var (i, random) = (0, Random(seed)); i < 32; i++)
        random.nextInt(256),
    ],
];

/// What [executable] prints, which must exit normally.
Future<String> _read(String executable, List<String> arguments) async {
  final run = await Process.run(executable, arguments);
  expect(run.exitCode, 0, reason: '$executable: ${run.stderr}');
  return run.stdout as String;
}
