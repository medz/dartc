import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'common.dart';

const text = {'__text', '.text'};
const extra = {
  '__stubs',
  '__stub_helper',
  '__auth_stubs',
  '.init',
  '.plt',
  '.fini',
  '.plt.got',
  '.plt.sec',
};
const retained = {
  '__const',
  '__data',
  '__cstring',
  '__literal4',
  '__literal8',
  '__literal16',
  '.rodata',
  '.data',
  '.data.rel.ro',
};
const zero = {'__bss', '__common', '.bss'};
final table = Csv('images', [
  'host',
  'suite',
  'image',
  'file_B',
  'text_B',
  'other_code_B',
  'const_data_B',
  'other_file_B',
  'zero_fill_B',
  'sha256',
]);
final leaves = Csv('libraries', [
  'host',
  'suite',
  'library',
  'file_B',
  'text_B',
  'instructions_B',
  'alignment_B',
  'retained_B',
  'other_file_B',
  'host_B',
  'host_text_B',
  'sha256',
  'text_sha256',
  'host_sha256',
]);
final apple = RegExp(
  r'^\s*Section (?:\(\S+, )?(__\w+)\)?: (\d+)',
  multiLine: true,
);
final elf = RegExp(r'^(\.[\w.]+)\s+(\d+)\s+\d+', multiLine: true);

Map<String, int> bytes(Sample host, Row image) {
  final result = <String, int>{};
  final sections = (host.host.startsWith('macos') ? apple : elf).allMatches(
    image['sections'] as String,
  );
  for (final section in sections) {
    final name = section[1]!;
    result[name] = (result[name] ?? 0) + int.parse(section[2]!);
  }
  return result;
}

int total(Map<String, int> d, Set<String> fields) =>
    fields.fold(0, (n, name) => n + (d[name] ?? 0));

void describe(Sample host, String label, Row image) {
  final sections = bytes(host, image);
  final code = total(sections, text);
  final stubs = total(sections, extra), data = total(sections, retained);
  final file = image['size'] as int;
  final rest = file - code - data - stubs;
  require(code == image['text'] && rest >= 0, [
    host.host,
    label,
    code,
    image['text'],
    rest,
  ]);
  table.add([
    host.host,
    host.suite,
    label,
    file,
    code,
    stubs,
    data,
    rest,
    total(sections, zero),
    image['sha256'],
  ]);
}

String relative(Row row) {
  final path = row['file'] as String;
  return path.split('/build/').last.replaceFirst('results/', '');
}

final proved = File('$root/proof/code.jsonl')
    .readAsLinesSync()
    .map((line) => jsonDecode(line) as Row)
    .toList();

void bindLibrary(Sample sample, Row image, List<int> code) {
  final id = (image['library'] as String).replaceFirst('/dartc', '');
  final proof = proved.singleWhere(
    (r) => r['host'] == sample.host && r['id'] == 'mir-strict/$id',
  );
  require((proof['bytes'] as List).join(',') == code.join(','), id);
  // The macOS ABI measurement fixes the shared install name. The matrix
  // addresses the library by its own path, which also affects the signature.
  if (sample.host != 'macos-arm64' || !id.endsWith('/shared')) {
    require(proof['image'] == image['sha256'], id);
  }
}

void library(Sample sample, Row lib, Row linked) {
  final sections = bytes(sample, lib);
  final otherCode = total(sections, extra), data = total(sections, retained);
  final code = (lib['code'] as List).cast<int>();
  final name = lib['library'] as String;
  int? body;
  if (name.endsWith('/dartc')) {
    bindLibrary(sample, lib, code);
    int end = code.length;
    while (end > 0 && code[end - 1] == 0) {
      end--;
    }
    final ret = sample.host == 'linux-x64' ? [0xc3] : [0xc0, 3, 0x5f, 0xd6];
    require(
      end >= ret.length &&
          code.sublist(end - ret.length, end).join(',') == ret.join(','),
      code,
    );
    require(otherCode == 0 && data == 0, name);
    body = end;
  }
  require(code.length == lib['text'] && linked['linked'] == name, name);
  for (final img in [lib, linked]) {
    final path = sample.local(img['file'] as String);
    require(digest(path) == img['sha256'], path);
  }
  leaves.add([
    sample.host,
    sample.suite,
    name,
    lib['size'],
    lib['text'],
    body,
    if (body == null) null else code.length - body,
    data,
    lib['size'] - code.length - data - otherCode,
    linked['size'],
    linked['text'],
    lib['sha256'],
    sha256.convert(code),
    linked['sha256'],
  ]);
}

void libraries(Sample sample, List<Row> rows) {
  final products = rows.where((e) => e['library'] != null).toList();
  require(products.length == (sample.suite == 'abi' ? 27 : 9), sample.path);
  for (final r in products) {
    final name = r['library'];
    final linked = rows.singleWhere((e) => e['linked'] == name);
    library(sample, r, linked);
    if ((name as String).startsWith('record/') && name.endsWith('/dartc')) {
      final scalar = name.replaceFirst('record/', 'direct/');
      final match = products.singleWhere((e) => e['library'] == scalar);
      require(match['sha256'] == r['sha256'], [scalar, name]);
    }
  }
}

void parallel(Sample sample, List<Row> rows) {
  for (final image in rows.where(
    (r) => r['program'] != null && r['policy'] == '0',
  )) {
    final ordinary = rows.singleWhere(
      (r) =>
          r['command'] is List && r['command'].last == '${image["file"]}-unset',
    );
    require(
      ordinary['exit'] == 0 && image['default'] == image['sha256'],
      image['file'],
    );
  }
}

void process(Sample sample, List<Row> rows) {
  final known = <String>{};
  for (final row in rows.where((r) => r['sections'] != null)) {
    final path = relative(row);
    final name = sample.suite == 'applications'
        ? '${row["warm"]}/${row["arm"]}'
        : path;
    require(known.add(name), [sample.path, name]);
    describe(sample, name, row);
  }
  if (sample.suite == 'abi' || sample.suite == 'latency') {
    libraries(sample, rows);
  }
  if (sample.suite == 'parallel' || sample.suite == 'crossover') {
    parallel(sample, rows);
  }
}

void inspect({bool complete = false}) {
  for (final name in [
    'abi',
    'seven',
    'sums',
    'range',
    'latency',
    'crossing',
    'budget',
    'applications',
    'programs',
    'parallel',
    'crossover',
    'mixed',
  ]) {
    for (final host in hosts(name, complete: complete)) {
      final file = name == 'applications' ? 'inputs' : 'native';
      process(host, host.rows(file));
    }
  }
  leaves.save();
  table.save();
}

void main() {
  inspect();
}
