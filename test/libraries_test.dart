@Tags(['native'])
@Timeout(Duration(minutes: 6))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// A function of each service of the system that not every program needs.
const _services = {
  'processes': '_launch',
  'sockets': 'openSocket',
  'changes': 'watchChanges',
  'compression': '_Deflater',
};

/// What the tests of the libraries say on the Dart VM, for programs that
/// `pub/` builds, and the services that each of them needs. Some check their
/// results against another program, for which they start a process.
const _programs = {
  'convert': <String>{},
  'developer': <String>{},
  'elementary': <String>{},
  'math': <String>{},
  'names': <String>{},
  'typed_data': <String>{},
  'io/directories': <String>{},
  'io/files': <String>{},
  'io/http': {'processes', 'sockets', 'compression'},
  'io/http_digest': {'sockets', 'compression'},
  'io/http_endings': {'sockets', 'compression'},
  'io/http_values': {'sockets', 'compression'},
  'io/overrides': {'changes', 'sockets'},
  'io/named_pipes': {'processes'},
  'io/processes': {'processes'},
  'io/signals': {'processes'},
  'io/sockets': {'processes', 'sockets'},
  'io/sockets_values': {'sockets'},
  'io/tls': {'processes', 'sockets'},
  'io/tls_connections': {'processes', 'sockets', 'compression'},
  'io/tls_versions': {'processes', 'sockets'},
  'io/values': <String>{},
  'io/watching': {'changes'},
  'io/web_sockets': {'sockets', 'compression'},
  'io/zlib': {'processes', 'compression'},
};

/// Those whose files and commands Windows does not have.
/// `test/windows` says what is true there.
const _ofPosix = {
  'io/directories', 'io/files', 'io/named_pipes', 'io/processes', //
  'io/signals',
};

/// Those with secure connections. Their clients can use `package:tls`
/// everywhere.
const _secure = {
  'io/http', 'io/tls', 'io/tls_connections', 'io/tls_versions', //
  'io/web_sockets',
};

void main() {
  // Below the package, whose configuration names what the programs import. The
  // path is in what is built, so it is the same in every run.
  final work = Directory('.dart_tool/libraries-suite').absolute
    ..createSync(recursive: true);
  tearDownAll(() => work.deleteSync(recursive: true));

  Future<String> buildSource(String source, [List<String> flags = const []]) {
    final file = File('${work.path}/main.dart')..writeAsStringSync(source);
    return buildByCommand(
      file.path,
      flags: ['--enable-asserts', '--symbols', ...flags],
    );
  }

  Future<void> expectServices(String executable, Set<String> expected) async {
    // An executable of Windows has no names.
    if (Platform.isWindows || preparing) return;
    final names = await Process.run('nm', [executable]);
    expect(names.exitCode, 0, reason: '${names.stderr}');
    expect({
      for (final MapEntry(key: service, value: name) in _services.entries)
        if ((names.stdout as String).contains(name)) service,
    }, expected);
  }

  // What a date needs to show its parts is small: the rules of the zones only
  // for local time, and no regular expression to read them.
  test('a date brings the time zone only for local time', () async {
    Future<String> names(String date) async {
      final executable = await buildSource('void main() => print($date.day);');
      if (Platform.isWindows || preparing) return '';
      final symbols = await Process.run('nm', [executable]);
      expect(symbols.exitCode, 0, reason: '${symbols.stderr}');
      expect(symbols.stdout, contains('main'));
      return symbols.stdout as String;
    }

    expect(await names('DateTime.utc(2024)'), isNot(contains('Zone')));
    expect(await names('DateTime.now()'), isNot(contains('RegExp')));
  });

  Future<void> expectPasses(
    String name,
    Set<String> services, [
    List<String> flags = const [],
  ]) async {
    final executable = await buildSource(
      File('pub/dartc_libraries/test/vm/$name.dart')
          .readAsStringSync()
          .replaceAll('package:dartc_libraries/io/io.dart', 'dart:io')
          .replaceAll('package:dartc_libraries/math/math.dart', 'dart:math')
          .replaceAll(
            'package:test/test.dart',
            File('test/support/checks.dart').absolute.uri.toString(),
          ),
      flags,
    );
    final result = await runTestProgram(executable);
    if (result != null) {
      expect(result.exitCode, 0, reason: result.stderr);
    }
    await expectServices(executable, services);
  }

  for (final MapEntry(key: name, value: services) in _programs.entries) {
    test(
      name,
      () => expectPasses(name, services),
      testOn: _ofPosix.contains(name) ? '!windows' : null,
    );
    if (!_secure.contains(name)) continue;
    test(
      '$name with the TLS of Android',
      () => expectPasses(name, services, ['-Ddartc.tls.own=true']),
    );
  }

  test('the standard input is read synchronously up to its end', () async {
    final executable = await buildSource('''
import 'dart:convert';
import 'dart:io';

void main() {
  print(stdin.readLineSync());
  print(jsonEncode(stdin.readLineSync(retainNewlines: true)));
  print(stdin.readByteSync());
  print(stdin.readLineSync(encoding: utf8));
  print(stdin.readLineSync());
  print([stdin.readLineSync(), stdin.readByteSync()]);
  print([stdioType(stdin) == .pipe, stdioType(stdout) == .pipe]);
  stderr.writeln('error');
}
''');
    if (preparing) return;
    final process = await Process.start(executable, const []);
    process.stdin.write('one\r\ntwo\nth\u00e9\n\nlast');
    await process.stdin.close();
    final (code, output, errors) = await (
      process.exitCode,
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.transform(utf8.decoder).join(),
    ).wait;
    expect(
      (code, output.replaceAll('\r\n', '\n'), errors),
      (
        0,
        'one\n"two\\n"\n116\nh\u00e9\n\n[last, -1]\n[true, true]\n',
        'error\n',
      ),
    );
    await expectServices(executable, const {});
  });

  test('each constant of a shuffle names the lanes that it gives', () async {
    final source = StringBuffer("import 'dart:typed_data';\nvoid main() {");
    for (final type in ['Float32x4', 'Int32x4']) {
      source.writeln('  final v$type = $type(0, 1, 2, 3);');
      for (var mask = 0; mask < 256; mask++) {
        final name = [
          for (final i in const [0, 1, 2, 3]) 'xyzw'[mask >> 2 * i & 3],
        ].join();
        source.writeln('  final $name$type = v$type.shuffle($type.$name);');
        for (final i in const [0, 1, 2, 3]) {
          source.writeln(
            '  assert($name$type.${'xyzw'[i]} == ${mask >> 2 * i & 3});',
          );
        }
      }
    }
    final result = await runTestProgram(await buildSource('$source}\n'));
    if (result != null) expect(result.exitCode, 0, reason: result.stderr);
  });

  // RFC 3986 leaves only the slashes of this path as they are.
  test('Uri.base is the current directory, without dart:io', () async {
    final executable = await buildSource('''
void main() {
  final base = Uri.base;
  print(base.isScheme('file'));
  for (final uri in [base, base.resolve('c/../d e'), base.resolve('..')]) {
    print(uri);
  }
}
''');
    final root = Uri.directory(work.resolveSymbolicLinksSync());
    // Windows has names for files with fewer signs.
    final name = 'a b%é#${Platform.isWindows ? '' : '?'}';
    final directory = Directory('${work.path}/$name')..createSync();
    final escaped = 'a%20b%25%C3%A9%23${Platform.isWindows ? '' : '%3F'}';
    await expectResult(executable, (
      exitCode: 0,
      stdout: 'true\n$root$escaped/\n$root$escaped/d%20e\n$root\n',
      stderr: '',
    ), workingDirectory: directory.path);
    await expectServices(executable, const {});
  });

  // The HTML standard says what a parser makes of tags that are left out or
  // closed out of order.
  test('package:html parses a document', () async {
    final executable = await buildSource('''
import 'package:html/parser.dart';

void main() {
  final document = parse("""<!DOCTYPE html><title>A &amp; B</title>
<p id=one class="a b">Text <b>bold<i>both</b>rest</i><p>Next
<table><tr><td>1<td>&eacute;</table><script>if (a < b) c();</script>""");
  print(document.querySelector('p.b')!.outerHtml);
  for (final name in ['title', 'td', 'script']) {
    print([for (final e in document.querySelectorAll(name)) e.text]);
  }
}
''');
    await expectResult(executable, (
      exitCode: 0,
      stdout:
          '<p id="one" class="a b">'
          'Text <b>bold<i>both</i></b><i>rest</i></p>\n'
          '[A & B]\n[1, \u00e9]\n[if (a < b) c();]\n',
      stderr: '',
    ));
    await expectServices(executable, const {});
  });
}
