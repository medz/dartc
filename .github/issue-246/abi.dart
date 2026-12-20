import 'dart:io';

import '../../bench/answers.dart';
import 'native.dart';
import 'observe.dart';
import 'sections.dart';

final extension = {
  'object': 'o',
  'static': 'a',
  'shared': mac ? 'dylib' : 'so',
};
List<String> options(String kind) => [
  '--kind',
  kind,
  if (mac && kind == 'shared') '--install-name=@rpath/leaf.dylib',
  '--only-ssa',
  '--report-backend',
];

void nativeLibrary(
  String name,
  String kind,
  String folder,
  String output,
  String header,
  bool c,
) {
  final obj = '$folder/combine.o';
  command([
    clang,
    ...optimization,
    '-fPIC',
    '-D${name.toUpperCase()}',
    '-iquote',
    header,
    '-c',
    c ? '$controls/combine.c' : '$controls/combine.$arch.S',
    '-o',
    obj,
  ]);
  switch (kind) {
    case 'object':
      File(obj).copySync(output);
    case 'static':
      command([
        tool(['which', 'ar']).trim(),
        'rcs',
        output,
        obj,
      ]);
    case 'shared':
      command([
        clang,
        ...optimization,
        if (mac) ...[
          '-dynamiclib',
          '-Wl,-install_name,@rpath/leaf.dylib',
        ] else
          '-shared',
        obj,
        '-o',
        output,
      ]);
  }
}

void describe(String id, String path, String kind) {
  final details = image(path);
  final body = kind == 'static' ? '${File(path).parent.path}/member.o' : path;
  final bytes = codeSection(body);
  note({
    'library': id,
    ...details,
    'code': bytes,
    'symbols': tool(['nm', '-g', body]),
    'listing': tool(mac ? ['otool', '-tvV', body] : ['objdump', '-d', body]),
  });
}

Arms build(String name, String kind) {
  final root = '${results.path}/$name/$kind';
  final paths = <String, String>{};
  final header = '$root/dartc';
  final caller = '$root/host.o';
  for (final arm in ['default', 'dartc', 'c', 'assembly']) {
    final folder = Directory('$root/$arm')..createSync(recursive: true);
    final path = '${folder.path}/leaf.${extension[kind]}';
    if (arm == 'default' || arm == 'dartc') {
      command([
        'build/dartc',
        '$controls/$name.dart',
        for (final f in options(kind))
          if (arm == 'dartc' || f != '--only-ssa') f,
        '--header',
        '${folder.path}/leaf.h',
        '-o',
        path,
      ], backend: 'ssa');
      if (arm == 'default') {
        paths[arm] = path;
        continue;
      }
      check(hash(path) == hash(paths['default']!), [name, kind]);
      command([
        clang,
        ...optimization,
        '-iquote',
        header,
        '-Ibench/native/heap_calls',
        '-c',
        '$controls/leaf.c',
        '-o',
        caller,
      ]);
    } else {
      nativeLibrary(name, kind, folder.path, path, header, arm == 'c');
    }
    describe('$name/$kind/$arm', path, kind);
    final binary = '${folder.path}/host';
    command([
      clang,
      ...optimization,
      caller,
      path,
      if (kind == 'shared') '-Wl,-rpath,${folder.path}',
      '-o',
      binary,
    ]);
    paths[arm] = binary;
    note({'linked': '$name/$kind/$arm', ...image(binary)});
  }
  return (dartc: paths['dartc']!, c: paths['c']!, assembly: paths['assembly']!);
}

void exercise(String name, String kind, Arms arms, bool timed) {
  const max = 9223372036854775807;
  const min = -9223372036854775808;
  final select = name == 'select';
  for (final (x, y, z, chosen) in [
    (3, 4, 7, 7),
    (-6, 2, -4, 2),
    (-2, 2, 0, 0),
    (max, 1, min, 1),
    (min, -1, max, max),
  ]) {
    verify(arms, ['$x', '$y', '1', '0'], '1\n${select ? chosen : z}\n');
  }
  const n = 32000003;
  const pivot = n ~/ 2 - 6;
  // With y=3, the third addition overflows and selects 3. In the batch
  // exactly pivot results are negative, hence pivot copies of 17.
  final cases = [
    ('single', max, 1, 1, 0, select ? 1 : min),
    ('short', max, 1, 16384, 0, select ? 16384 : min + 16383),
    ('chain', max - 7, 3, n, 0, select ? 3 * (n - 2) : max - 7 + 3 * n),
    (
      'batch',
      -pivot - 17,
      17,
      n,
      1,
      select
          ? pivot * 17 + triangular(n - 1 - pivot)
          : triangular(n - 1) - n * pivot,
    ),
  ];
  for (final (input, x, y, count, mode, want) in cases) {
    final args = ['$x', '$y', '$count', '$mode'];
    final expected = '1\n$want\n';
    verify(arms, args, expected);
    if (!timed) continue;
    for (final hot in [false, if (input != 'single') true]) {
      final id = '$name-$kind-$input-${hot ? "hot" : "whole"}';
      print(id);
      if (input == 'single' || input == 'short') {
        shortRun(id, arms, args, expected, hot, work: count);
      } else {
        compare(id, arms, args, expected, options(kind), count, hot);
      }
    }
  }
}

void main(List<String> arguments) {
  prepare();
  for (final name in ['direct', 'record', 'select']) {
    for (final kind in extension.keys) {
      final arms = build(name, kind);
      exercise(name, kind, arms, !arguments.contains('check'));
    }
  }
}
