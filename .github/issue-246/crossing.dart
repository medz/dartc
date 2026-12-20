import 'dart:io';

import '../../bench/compare.dart' show referenceSources;
import 'native.dart' show arch, clang, command, note, optimization;
import 'observe.dart';
import 'mixed_test.dart' show cases;

// The arithmetic and shape oracles in bench/mixed_calls.dart. The small
// input has 11 trips. In collect, the two prefix sums add to (i+1)^2.
const answers = {
  'state': (8000000, '63542957\n12243956\n', '67107696363949\n6896884\n'),
  'collect': (2000000, '506\n', '127998941000506\n'),
  'many': (2000000, '1171\n', '5981868600296\n'),
  'local': (8000000, '75786913\n', '67107703260833\n'),
  'workers': (24000000, '307\n', '24000307\n'),
};

class Program(final String name, final String policy, final String mode) {
  bool get hot => mode == 'hot';
  bool get small => mode == 'small';
  bool get many => name == 'many';
  bool get workers => name == 'workers';
  bool get mixed => cases.containsKey(name);
  int get count => small ? (many ? 11 : 0) : answers[name]!.$1;
  String get key => workers ? '$name-$policy' : name;
  String get id => '$key-$mode';
  List<String> get args => many ? [] : List.filled(11, 'x');
  String get answer {
    final (_, low, normal) = answers[name]!;
    return '${hot ? "1\n" : ""}${small ? low : normal}';
  }

  List<String> options(bool strict) => [
    if (strict) '--only-ssa',
    '--report-backend',
    if (workers) '--parallel=$policy',
  ];

  String text(Directory dir) {
    final source = referenceSources('bench/native/mixed_calls.md', dir);
    String body;
    if (many) {
      body = File('test/crossing/objects.dart')
          .readAsStringSync()
          .replaceFirst('i < 20000;', 'i < $count;');
    } else {
      final normal = answers[name]!.$1;
      body = File(source('$name.dart'))
          .readAsStringSync()
          .replaceFirst('$normal + args.length', '$count + args.length');
    }
    if (!hot) return body;
    final start = RegExp(r'void main\(.*\) \{').allMatches(body).single.end;
    return body.replaceRange(start, start, '\n  print(1);');
  }

  void verify(String path, Map<String, Object> info) {
    final details = image(path);
    final r = observe([path, ...args]);
    check(r.code == 0 && r.out == answer && r.err.isEmpty, [path, r]);
    note({
      'id': id,
      ...info,
      ...details,
      'argv': args,
      'exit': r.code,
      'stdout': r.out,
    });
  }

  void controls(Directory output) {
    const heap = 'bench/native/heap_calls';
    final root = many ? heap : 'bench/native/mixed_calls';
    for (final (arm, kernel) in [('c', 'kernel.c'), ('asm', '$arch.S')]) {
      final path = '${output.path}/$arm';
      command([
        clang,
        ...optimization,
        '-pthread',
        if (hot) '-DHOT',
        '-DLENGTH=$count',
        if (!many) ...[
          '-I$heap',
          '-D${name.toUpperCase()}',
          if (workers) '-DHELPERS=${policy == "0" ? 0 : 1}',
        ],
        '$root/caller.c',
        '$root/$kernel',
        '-o',
        path,
      ]);
      verify(path, {
        'arm': arm,
        'listing': tool(
          mac ? ['otool', '-tvV', path] : ['objdump', '-d', path],
        ),
      });
    }
  }
}

Iterable<Program> programs(String mode) sync* {
  for (final name in answers.keys) {
    for (final policy in name == 'workers' ? ['0', 'auto', '1,none'] : ['0']) {
      yield Program(name, policy, mode);
    }
  }
}
