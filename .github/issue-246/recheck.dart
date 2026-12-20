import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../bench/compare.dart' hide main;
import 'native.dart';
import 'observe.dart';
import 'programs.dart' as programs;
import 'sections.dart';

void inspect(String source, String app) {
  final path = '$app-symbols';
  command([
    'build/dartc',
    source,
    '--symbols',
    ...programs.flags,
    '-o',
    path,
  ], backend: 'ssa');
  final code = sha256.convert(codeSection(path));
  check(sha256.convert(codeSection(app)) == code, source);
  note({
    'file': app,
    'named': path,
    'textDigest': code.toString(),
    'symbols': tool(['nm', '-n', path]),
    'listing': tool(mac ? ['otool', '-tvV', path] : ['objdump', '-d', path]),
  });
}

void repeat(String name, bool timed) {
  final dir = Directory('${results.path}/$name-long')..createSync();
  final program = programs.dartHot(name, '');
  final source = File('${dir.path}/program.dart')..writeAsStringSync(program);
  final arms = programs.build(name, source.path, dir, true);
  inspect(source.path, arms.dartc);
  const count = 64000007;
  const seed = 2147483651;
  final args = ['$seed', '$count'];
  final answer = '1\n${programs.composed(seed, count)}\n';
  verify(arms, args, answer);
  for (final hot in [false, true]) {
    if (timed) {
      compare(
        '$name-long-${hot ? "hot" : "whole"}',
        arms,
        args,
        answer,
        programs.flags,
        count,
        hot,
      );
    }
  }
}

void lists(bool hot, bool timed) {
  final label = 'lists-long-${hot ? "hot" : "whole"}';
  final dir = Directory('${results.path}/$label')..createSync();
  final extract = referenceSources('bench/lists.md', dir);
  final source = File(extract('program.dart'));
  final cpp = File(extract('caller.c'));
  if (hot) {
    source.writeAsStringSync(
      programs.dartHot('lists', source.readAsStringSync()),
    );
    final body = cpp
        .readAsStringSync()
        .replaceFirst(
          'int main(void) {',
          'int main(void) {\n  write_integer(1);',
        )
        .replaceFirst(
          r'printf("%lld\n", (long long)sum_lists(storage, 1000, 40000));',
          'write_integer(sum_lists(storage,1000,40000));',
        );
    check(body.contains('write_integer(sum_lists(storage,1000,40000))'), body);
    cpp.writeAsStringSync('#include "hot.h"\n$body');
  }
  final app = '${dir.path}/strict';
  command([
    'build/dartc',
    source.path,
    '--report-backend',
    '-o',
    '$app-default',
  ], backend: 'ssa');
  command([
    'build/dartc',
    source.path,
    ...programs.flags,
    '-o',
    app,
  ], backend: 'ssa');
  check(hash(app) == hash('$app-default'), app);
  inspect(source.path, app);
  String native(String label, String name) {
    final file = '${dir.path}/$label';
    command([
      clang,
      ...optimization,
      '-Ibench/native/heap_calls',
      cpp.path,
      extract(name),
      '-o',
      file,
    ]);
    note({
      'control': label,
      ...image(file),
      'listing': tool(mac ? ['otool', '-tvV', file] : ['objdump', '-d', file]),
    });
    return file;
  }

  final arms = (
    dartc: app,
    c: native('c', 'kernel.c'),
    assembly: native('assembly', '$arch.S'),
  );
  final expected =
      '${hot ? "1\n" : ""}${File(extract("stdout")).readAsStringSync()}';
  check(expected.endsWith('${40000 * 1000 * 1001 ~/ 2}\n'), expected);
  verify(arms, [], expected);
  if (timed) {
    compare(label, arms, [], expected, programs.flags, 40000, hot);
  }
}

void main(List<String> args) {
  prepare();
  final timed = !args.contains('check');
  for (final name in ['sum', 'record_sum']) {
    repeat(name, timed);
  }
  for (final hot in [false, true]) {
    lists(hot, timed);
  }
}
