import 'dart:io';

import 'common.dart';

final table = Csv('matrix', [
  'host',
  'case',
  'generation_exit',
  'backend',
  'compile_ns',
  'compile_peak_B',
  'file_B',
  'text_B',
  'binary_sha256',
  'API_bodies',
  'caller_builds',
  'links',
  'host_B',
  'host_text_B',
  'loads',
  'runs',
  'run_exits',
  'stdout',
  'diagnostic',
]);

String owners(Sample sample, String id, Row r) {
  final line = sample
      .text('owners.log')
      .split('\n')
      .where((s) => s.startsWith('$id '))
      .singleOrNull;
  if (line == null) return '';
  require(line.endsWith('CLI=${r["sha256"]} API=${r["sha256"]}'), line);
  return line.split('[')[1].split(']')[0];
}

String message(String s) => s.split('/fixed/').last.split('\n').first;

void provenance(
  Sample sample,
  String id,
  Row gen,
  Row? path,
  List<Row> linked,
  bool strict,
) {
  final command = gen['command'] as List;
  require(
    command.contains('--only-ssa') == strict &&
        command.contains('--no-simplify-mir') == id.startsWith('plain-') &&
        command.contains('--report-backend'),
    id,
  );
  for (final img in [...linked, ?path]) {
    final file = sample.local(img['file']);
    require(
      digest(file) == img['sha256'] && File(file).lengthSync() == img['size'],
      file,
    );
  }
}

(int, bool, bool, List<Object?>) observation(
  Sample sample,
  List<Row> rows,
  String id,
) {
  List<Row> group(String key) =>
      rows.where((r) => r['case'] == id && r['stage'] == key).toList();
  final gen = group('generation').single;
  final path = group('artifact').singleOrNull;
  final exe = group('execute'), loads = group('load');
  final linked = group('linked'),
      links = group('link'),
      caller = group('caller');
  final strict = id.contains('-strict/');
  provenance(sample, id, gen, path, linked, strict);
  String body = '', owner = 'refused', reason = '';
  if (path == null) {
    reason = message(gen['stderr']);
    final later = [...caller, ...links, ...loads, ...exe];
    require(
      strict &&
          gen['code'] == 1 &&
          reason.contains('Not supported yet:') &&
          later.isEmpty,
      id,
    );
  } else {
    final lines = (gen['stdout'] as String).trim().split('\n');
    owner = lines.first.split(' ').first.substring('backend='.length);
    if (lines.length > 1) reason = message(lines[1]);
    body = owners(sample, id, path);
    require(
      gen['code'] == 0 &&
          lines.first.endsWith('target=${sample.host}') &&
          (!strict || owner == 'ssa') &&
          exe.isNotEmpty,
      id,
    );
    require(
      caller.length == links.length &&
          links.length == linked.length &&
          linked.isEmpty == id.endsWith('/exe'),
      id,
    );
    for (final r in [...caller, ...links, ...loads, ...exe]) {
      require(r['code'] == (id.contains('/uncaught/') ? 1 : 0), r);
    }
    if (!id.endsWith('/exe') && owner != 'legacy') {
      require(body.isNotEmpty, id);
    }
  }
  final (outputs, error) = result(exe);
  return (
    exe.length,
    body != '',
    path == null,
    [
      sample.host,
      id,
      gen['code'],
      owner,
      gen['ns'],
      gen['rss'],
      path?['size'],
      path?['text'],
      path?['sha256'],
      body,
      caller.length,
      links.length,
      linked.map((r) => r['size']).join('|'),
      linked.map((r) => r['text']).join('|'),
      loads.length,
      exe.length,
      exe.map((r) => r['code']).toSet().join('|'),
      outputs,
      error != '' ? 'marker(1)' : reason,
    ],
  );
}

(String, String) result(List<Row> exe) {
  final outputs = exe.map((e) => e['stdout']).toSet().join(' | ');
  final error = exe.where((r) => r['code'] != 0).map((r) => r['stderr']).join();
  if (error != '') require(error.contains('marker(1)'), error);
  return (outputs, error);
}

void matrix(Sample sample) {
  final rows = sample.rows('matrix');
  final ids = rows.map((r) => r['case'] as String).toSet();
  require(ids.length == 114 && rows.length == 695, sample.host);
  int calls = 0, named = 0, refused = 0;
  for (final id in ids) {
    final (executed, checked, declined, cells) = observation(sample, rows, id);
    if (checked) named++;
    if (declined) refused++;
    calls += executed;
    table.add(cells);
  }
  require(calls == 247 && named == 52 && refused == 27, sample.host);
  final n = sample.host == 'macos-arm64' ? 126 : 127;
  require(
    sample.text('native.log').contains('+$n: All tests passed!') &&
        sample.text('programs.log').contains('+6 ~9: All tests passed!'),
    sample.host,
  );
}

void main() {
  for (final host in hosts('matrix', complete: true)) {
    matrix(host);
  }
  table.save();
}
