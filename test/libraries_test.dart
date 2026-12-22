@Tags(['native'])
@Timeout(Duration(minutes: 6))
library;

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
  'typed_data': <String>{},
  'io/directories': <String>{},
  'io/files': <String>{},
  'io/http': {'processes', 'sockets', 'compression'},
  'io/processes': {'processes'},
  'io/sockets': {'processes', 'sockets'},
  'io/tls': {'processes', 'sockets'},
  'io/tls_versions': {'processes', 'sockets'},
  'io/watching': {'changes'},
  'io/web_sockets': {'sockets', 'compression'},
  'io/zlib': {'processes', 'compression'},
};

void main() {
  // Below the package, whose configuration names what the programs import.
  final work = Directory('.dart_tool').absolute.createTempSync('libraries-');
  tearDownAll(() => work.deleteSync(recursive: true));

  Future<String> buildSource(String source) {
    final file = File('${work.path}/main.dart')..writeAsStringSync(source);
    return buildByCommand(file.path, flags: ['--enable-asserts', '--symbols']);
  }

  Future<Set<String>> servicesOf(String executable) async {
    final names = await Process.run('nm', [executable]);
    expect(names.exitCode, 0, reason: '${names.stderr}');
    return {
      for (final MapEntry(key: service, value: name) in _services.entries)
        if ((names.stdout as String).contains(name)) service,
    };
  }

  for (final MapEntry(key: name, value: services) in _programs.entries) {
    test(name, () async {
      final executable = await buildSource(
        File('pub/dartc_libraries/test/vm/$name.dart')
            .readAsStringSync()
            .replaceAll('package:dartc_libraries/io/io.dart', 'dart:io')
            .replaceAll('package:dartc_libraries/math/math.dart', 'dart:math')
            .replaceAll(
              'package:test/test.dart',
              File('test/support/checks.dart').absolute.uri.toString(),
            ),
      );
      final result = await runTestProgram(executable);
      expect(result?.exitCode, 0, reason: result?.stderr);
      expect(await servicesOf(executable), services);
    });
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
    const input = r'one\r\ntwo\nth\303\251\n\nlast';
    final run = await Process.run('sh', [
      '-c',
      'printf "\$1" | "\$0"',
      executable,
      input,
    ]);
    expect(
      (run.exitCode, run.stdout, run.stderr),
      (
        0,
        'one\n"two\\n"\n116\nh\u00e9\n\n[last, -1]\n[true, true]\n',
        'error\n',
      ),
    );
    expect(await servicesOf(executable), isEmpty);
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
    final directory = Directory('${work.path}/a b%é?#')..createSync();
    const escaped = 'a%20b%25%C3%A9%3F%23';
    expect(await runTestProgram(executable, workingDirectory: directory.path), (
      exitCode: 0,
      stdout: 'true\n$root$escaped/\n$root$escaped/d%20e\n$root\n',
      stderr: '',
    ));
    expect(await servicesOf(executable), isEmpty);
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
    expect(await runTestProgram(executable), (
      exitCode: 0,
      stdout:
          '<p id="one" class="a b">'
          'Text <b>bold<i>both</i></b><i>rest</i></p>\n'
          '[A & B]\n[1, \u00e9]\n[if (a < b) c();]\n',
      stderr: '',
    ));
    expect(await servicesOf(executable), isEmpty);
  });
}
