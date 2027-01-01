/// The file that `--save-debugging-info` writes beside a program.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_driver/dartc_driver.dart' show Symbolizer;
import 'package:test/test.dart';

import 'support/compile.dart';

const _failing = r'''
int fail(List<int> list, int n) {
  if (n > 0) return fail(list, n - 1) + 1;
  throw StateError('$list');
}

// It calls itself, so it does not become a part of its caller.
int check(List<int> list, int n) {
  if (n > 100) return check(list, n - 1) + 1;
  if (n > 3) return fail(list, 1) + n;
  return list.length + n;
}

void show(List<int> list, int Function() run) {
  try {
    print(run());
  } catch (_, trace) {
    print(trace);
  }
}

void main(List<String> arguments) {
  final list = [1, 2, arguments.length];
  show(list, () => check(list, 1) + check(list, 4) + check(list, 5));
}
''';

/// Functions with [names] and the same code, which fail in a call.
String _equal(List<String> names) =>
    '''
int fail(List<int> list, int n) => n > 9 ? fail(list, 1) + 1 : throw '\$n';
${[for (final name in names) '''
int $name(List<int> list, int n) {
  if (n < 9) return fail(list, n) + list.length;
  if (n > 99) return $name(list, n - 1) + 1;
  return list.length;
}

'''].join()}
void main(List<String> arguments) {
  final list = [arguments.length, 2], n = arguments.length;
  for (final run in [${names.join(', ')}]) {
    try {
      print(run(list, n));
    } catch (_, trace) {
      print(trace);
    }
  }
}
''';

/// Equal functions, blocks and starts of arms on several lines, functions that
/// only pass on what they get, and bodies with `async`.
const _merging = r'''
import 'dart:async';

int one(List<int> list, int n) {
  if (n > 9) return one(list, n - 1) + 1;
  return list.elementAt(n).compareTo(list.length);
}

int two(List<int> list, int n) {
  if (n > 9) return two(list, n - 1) + 1;

  return list.elementAt(n).compareTo(list.length);
}

int passed(List<int> list, int n) => one(list, n);

int arms(List<int> list, int n) {
  if (n.isEven) {
    print(list);
    return two(list, n);
  } else {
    print(list);
    return passed(list, n) * 3;
  }
}

class Sink {
  final List<int> list;
  Sink(this.list) {
    print(list);
    if (list.length > 9) print('many');
  }

  Future<void> close() async {
    await null;
    print(list);
  }

  Future<void> Function() get closing => close;
}

Future<void> main(List<String> arguments) async {
  final list = [1, 2, arguments.length];
  for (var i = 0; i < 3; i++) {
    print(arms(list, i));
  }
  final sink = Sink(list);
  await sink.closing();
  await sink.close();
  try {
    print(arms(list, 7));
  } catch (error, trace) {
    print('$error ${'$trace'.isEmpty}');
  }
}
''';

void main() {
  late Directory work;
  setUp(
    () => work = Directory(
      Directory.systemTemp
          .createTempSync('dartc-debugging-')
          .resolveSymbolicLinksSync(),
    ),
  );
  tearDown(() => work.deleteSync(recursive: true));
  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  test('the code is the same whether its lines are noted or not', () async {
    final main = source(_merging);
    final (plain, noted) = await (
      build(main),
      build(main, linesRoot: '${work.uri}'),
    ).wait;
    expect(
      File(noted).readAsBytesSync(),
      orderedEquals(File(plain).readAsBytesSync()),
    );
  });

  test('a program that never fails has a file too', () async {
    final file = File('${work.path}/lines');
    await buildTo('${work.path}/program.exe', source('void main() {}'), [
      '--save-debugging-info=${file.path}',
    ]);
    expect(file.readAsBytesSync().take(4), [0x7f, ...'ELF'.codeUnits]);
  });

  test('the program and its lines do not go to one file', () async {
    final program = '${work.path}/app', main = source('void main() {}');
    final same = '${work.path}/./app';
    final (:code, :output, :errors) = await command([
      'build',
      main,
      '-o',
      program,
      '-S',
      same,
    ]);
    expect((code, output), (64, ''));
    expect(errors, 'The program and its lines need files of their own.\n');
    expect(File(program).existsSync(), isFalse);
  });

  test('a file that is cut short or another one is refused', () async {
    final file = File('${work.path}/lines'), path = file.path;
    await buildTo('${work.path}/program.exe', source('void main() {}'), [
      '-S',
      path,
    ]);
    final bytes = file.readAsBytesSync(), text = utf8.encode('#0 main\n' * 9);
    final headless = Uint8List.fromList(bytes)..fillRange(40, 64, 0);
    // The calls lie behind the end.
    final misplaced = Uint8List.fromList(bytes);
    misplaced[bytes.length - 128 + 24 + 6] = 1;
    for (final bad in [
      Uint8List(0),
      text,
      bytes.sublist(0, 80),
      misplaced,
      bytes.sublist(0, bytes.length - 1),
      headless,
    ]) {
      file.writeAsBytesSync(bad);
      final (:code, :output, :errors) = await command(['symbolize', path]);
      expect((code, output), (64, ''));
      expect(errors, startsWith('dartc build -S did not write $path.\n'));
    }
  });

  test('the file has the line of each call in a trace', () async {
    final file = File('${work.path}/lines'), program = '${work.path}/app.exe';
    await buildTo(program, source(_failing), ['-S', file.path]);
    final run = await runTestProgram(program);
    if (run == null) return;
    final trace = RegExp(
      r'^#\d+ (.*) \((0x[0-9a-f]+)\)$',
      multiLine: true,
    ).allMatches(run.stdout).toList();
    final lines = _linesOf(file.readAsBytesSync());
    expect(
      [for (final line in trace) (line[1], lines[int.parse(line[2]!)])],
      [
        ('fail', 'main.dart:3'),
        ('fail', 'main.dart:2'),
        ('check', 'main.dart:9'),
        ('main.<anonymous closure>', 'main.dart:23'),
        // This became part of the function that the trace names.
        ('main', 'main.dart:15'),
      ],
      reason: run.stdout,
    );
    expect(await _symbolized(file, '1: ${trace.first[0]}\n${run.stdout}'), (
      '''
1: #0 fail (main.dart:3)
#0 fail (main.dart:3)
#1 fail (main.dart:2)
#2 check (main.dart:9)
#3 main.<anonymous closure> (main.dart:23)
#4 show (main.dart:15)
#5 main (main.dart:23)

''',
      false,
    ));
    if (!Platform.isLinux) return;
    final read = await Process.run('addr2line', [
      '-ipfe',
      file.path,
      for (final line in trace) line[2]!,
    ]);
    expect((read.stdout as String).trim().split('\n'), [
      'fail at ./main.dart:3',
      'fail at ./main.dart:2',
      'check at ./main.dart:9',
      'main.<anonymous closure> at ./main.dart:23',
      'show at ./main.dart:15',
      ' (inlined by) main at ./main.dart:23',
    ], reason: '${run.stdout}${read.stderr}');
  }, tags: 'native');

  test('a failed check that nothing catches tells its line', () async {
    final file = File('${work.path}/lines'), program = '${work.path}/app.exe';
    await buildTo(
      program,
      source(r'''
int length(List<int>? list, int n) {
  if (n > 9) return length(list, n - 1) + 1;
  return list!.length + n;
}

void main(List<String> arguments) {
  final n = arguments.length;
  print(length(n > 9 ? [n] : null, n));
}
'''),
      ['-S', file.path],
    );
    final run = await runTestProgram(program);
    if (run == null) return;
    expect(run.exitCode, 1);
    expect(await _symbolized(file, run.stderr), (
      '''
Unhandled exception:
TypeError
#0 length (main.dart:3)
#1 main (main.dart:8)

''',
      false,
    ));
  }, tags: 'native');

  test('a trace has all places of code that became one', () async {
    final file = File('${work.path}/lines'), program = '${work.path}/app.exe';
    const places = '''
#1 one (main.dart:3)
   or two (main.dart:9)
   or three (main.dart:15)
''';
    var trace = '';
    for (final (names, told) in [
      (['one', 'two', 'three'], '$places#2 main'),
      (['one', 'two', 'three', 'four'], '$places   or elsewhere\n#2 main'),
    ]) {
      await buildTo(program, source(_equal(names)), ['-S', file.path]);
      final ran = await runTestProgram(program);
      if (ran == null) return;
      final (text, missed) = await _symbolized(file, ran.stdout);
      expect(text, contains(told), reason: ran.stdout);
      expect(missed, isFalse);
      trace = ran.stdout;
    }

    // The file of another program.
    await buildTo(program, source(_failing), ['-S', file.path]);
    expect(await _symbolized(file, trace), (trace, true));
  }, tags: 'native');
}

/// The [trace] with the lines in [file], and whether that lacks a call.
Future<(String, bool)> _symbolized(File file, String trace) async {
  final dartc = Platform.environment['DARTC'];
  if (dartc == null) {
    final symbolizer = Symbolizer(file.readAsBytesSync());
    final lines = const LineSplitter().convert(trace);
    final text = lines.map((line) => '${symbolizer.resolve(line)}\n').join();
    return (text, symbolizer.missed);
  }
  final process = await Process.start(dartc, ['symbolize', file.path]);
  process.stdin.write(trace);
  final (_, text, errors, code) = await (
    process.stdin.close(),
    utf8.decodeStream(process.stdout),
    utf8.decodeStream(process.stderr),
    process.exitCode,
  ).wait;
  expect(errors, code == 0 ? '' : contains('the same build'));
  return (text, code != 0);
}

/// The file and line that the line program of the ELF file [elf] gives to each
/// address where a row starts.
/// [DWARF 5](https://dwarfstd.org/dwarf5std.html), section 6.2.
Map<int, String> _linesOf(Uint8List elf) {
  final data = ByteData.sublistView(elf);
  int word(int at) => data.getUint64(at, .little);
  final sections = word(40), count = data.getUint16(60, .little);
  (int, int) section(int i) =>
      (word(sections + 64 * i + 24), word(sections + 64 * i + 32));
  final (names, _) = section(count - 1);
  var at = 0;
  String text() {
    final start = at;
    while (elf[at] != 0) {
      at++;
    }
    return utf8.decode(elf.sublist(start, at++));
  }

  int number() {
    var value = 0, shift = 0;
    do {
      value |= (elf[at] & 127) << shift;
      shift += 7;
    } while (elf[at++] > 127);
    return value;
  }

  var end = 0;
  for (var i = 1; i < count; i++) {
    at = names + data.getUint32(sections + 64 * i, .little);
    if (text() != '.debug_line') continue;
    final (start, bytes) = section(i);
    at = start;
    end = start + bytes;
    break;
  }
  expect(data.getUint32(at, .little), end - at - 4);
  expect(data.getUint16(at + 4, .little), 5);
  final program = at + 12 + data.getUint32(at + 8, .little);
  at += 17;
  at += elf[at];
  List<String> paths() {
    for (var formats = elf[at++]; formats > 0; formats--) {
      expect((number(), number()), (1, 8));
    }
    return [for (var left = number(); left > 0; left--) text()];
  }

  expect(paths(), ['.']);
  final files = paths(), rows = <int, String>{};
  expect(at, program);
  var address = 0, file = 1, line = 1;
  while (at < end) {
    switch (elf[at++]) {
      case 0:
        final length = number();
        if (elf[at] == 2) address = word(at + 1);
        at += length;
      case 1:
        rows[address] = '${files[file]}:$line';
      case 2:
        address += number();
      case 3:
        final start = at, value = number(), bits = 7 * (at - start);
        line += value.toSigned(bits);
      case 4:
        file = number();
      case final other:
        fail('No operation $other is expected.');
    }
  }
  return rows;
}
