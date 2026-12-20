import 'dart:io';

import 'matrix.dart' as matrix;
import 'native.dart';
import 'observe.dart';

final root = results.path;
final isArchive = tool(['which', 'ar']).trim();
final linker = tool(['which', 'ld']).trim();
const caller = '5 1 -2147483648 1333333000 10201\n';
const count = 4000003;

String extension(String kind) => matrix.kinds[kind]!;

String reference(String kind, String implementation, String header) {
  final dir = Directory('$root/$kind/$implementation')
    ..createSync(recursive: true);
  final obj = '${dir.path}/steps.o';
  final name = '${dir.path}/steps.${extension(kind)}';
  final source = implementation == 'c' ? 'seven.c' : 'seven.$arch.S';
  command([
    clang,
    ...optimization,
    '-iquote',
    header,
    '-fPIC',
    '-Wall',
    '-Werror',
    '-c',
    '$controls/$source',
    '-o',
    '${dir.path}/entry.o',
  ]);
  command([linker, '-r', '-o', obj, '${dir.path}/entry.o', '$root/gate.o']);
  switch (kind) {
    case 'static':
      command([isArchive, 'rcs', name, obj]);
    case 'shared':
      command([
        clang,
        ...optimization,
        '-pthread',
        if (mac) ...[
          '-dynamiclib',
          '-Wl,-install_name,@rpath/steps.dylib',
        ] else
          '-shared',
        obj,
        '-o',
        name,
      ]);
  }
  return name;
}

void describe(String kind, String arm, String library) {
  final data = image(library);
  final obj = kind == 'static'
      ? '${File(library).parent.path}/member.o'
      : library;
  final symbols = tool([
    'nm',
    '-g',
    if (!mac && kind == 'shared') ...['-D', '--defined-only'],
    obj,
  ]);
  for (final name in [
    'step',
    'direct_sum',
    'record_sum',
    'call_step',
    'list_sum',
    'list_sums',
    'narrow_step',
  ]) {
    check(symbols.contains(' T ${mac ? "_" : ""}$name\n'), [
      name,
      library,
      symbols,
    ]);
  }
  note({
    'seven': kind,
    'arm': arm,
    ...data,
    'symbols': symbols,
    'listing': tool(mac ? ['otool', '-tvV', obj] : ['objdump', '-dr', obj]),
  });
}

Arms link(String kind, Map<String, String> products, String header, bool full) {
  final name = full ? 'original' : 'repeat';
  final caller = '$root/$kind/$name.o';
  command([
    clang,
    ...optimization,
    '-Wall',
    '-Werror',
    '-iquote',
    header,
    '-Ibench/native/heap_calls',
    '-c',
    if (full) 'test/library/caller.c' else '$controls/seven_caller.c',
    '-o',
    caller,
  ]);
  String arm(String label) {
    final dir = Directory('$root/$kind/$label')..createSync(recursive: true);
    final file = '${dir.path}/$name';
    final library = products[label]!;
    command([
      clang,
      ...optimization,
      caller,
      library,
      if (kind == 'shared') '-Wl,-rpath,${File(library).parent.path}',
      '-lm',
      '-pthread',
      '-o',
      file,
    ]);
    note({
      'caller': name,
      'kind': kind,
      'arm': label,
      'objectDigest': hash(caller),
      ...image(file),
    });
    return file;
  }

  return (dartc: arm('dartc'), c: arm('c'), assembly: arm('assembly'));
}

void exercise(String kind, bool timed) {
  for (final strict in [false, true]) {
    matrix.id = 'mir-${strict ? "strict" : "default"}/steps/$kind';
    matrix.library('steps', kind, [if (strict) '--only-ssa']);
  }
  final header = matrix.work;
  final libraries = {
    'dartc': '$header/steps.${extension(kind)}',
    for (final label in ['c', 'assembly'])
      label: reference(kind, label, header),
  };
  for (final entry in libraries.entries) {
    describe(kind, entry.key, entry.value);
  }
  final flags = ['--only-ssa', '--report-backend', '--kind', kind];
  final original = link(kind, libraries, header, true);
  verify(original, [], caller);
  if (timed) {
    compare('seven-$kind-caller-whole', original, [], caller, flags, 1, false);
  }
  final repeated = link(kind, libraries, header, false);
  const expected = {
    'direct': -9223372036842775807,
    'record': -9223372036842775807,
    'step': 3 * (count - 2),
    'called': 3 * (count - 2),
    'narrow': -2147483648 + 3 * count - 8,
    'lists': 8 * (1333333000 + 10201),
  };
  for (final entry in expected.entries) {
    final name = entry.key, args = [entry.key];
    final output = '1\n${entry.value}\n';
    verify(repeated, args, output);
    if (!timed) continue;
    for (final hot in [false, true]) {
      final label = 'seven-$kind-$name-${hot ? "hot" : "whole"}';
      print(label);
      compare(
        label,
        repeated,
        args,
        output,
        flags,
        name == 'lists' ? 8 : count,
        hot,
      );
    }
  }
}

Future<void> main(List<String> arguments) async {
  try {
    prepare();
    command([
      clang,
      ...optimization,
      '-fPIC',
      '-c',
      '$controls/gate.c',
      '-o',
      '$root/gate.o',
    ]);
    for (final kind in matrix.kinds.keys) {
      exercise(kind, !arguments.contains('check'));
    }
  } finally {
    await matrix.raw.close();
  }
}
