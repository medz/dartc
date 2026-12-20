// Inspect final direct branch targets in the measured caller or shared image.
// The comparison only identifies the leaf. It does not prove the wrappers.
import '../proof/bind.dart' as leaf;
import 'common.dart';

final table = Csv('selection', [
  'host',
  'kind',
  'arm',
  'sha256',
  'entry',
  'start_hex',
  'call_targets_hex',
  'matching_select_object_sha256',
  'inner_leaf_bytes',
  'inline_selection',
]);

String address(int a) => '0x${a.toRadixString(16)}';

void image(
  String tool,
  Sample s,
  Row row,
  String kind,
  leaf.Verified reference,
) {
  final mac = s.host == 'macos-arm64';
  final path = s.local(row['file']);
  final dart = row['arm'] == 'dartc';
  require(digest(path) == row['sha256'], path);
  final listing = leaf.dump(tool, '-d', path, mac);
  final dump = leaf.dump(tool, '-s', path, mac);
  final origin = RegExp(
    r'^\s*([0-9a-f]+)\s+[0-9a-f]{2}',
    multiLine: true,
  ).firstMatch(dump)![1]!;
  final start = int.parse(origin, radix: 16);
  final text = leaf.section(dump);
  final selected = <int>{};
  final call = RegExp(r'\b(?:bl|callq)\s+0x([0-9a-f]+)');
  final conditional = RegExp(r'\b(?:cmov[a-z]+|csel)\b');
  for (final name in ['step', 'call_step', 'direct_sum']) {
    final header = RegExp(
      '^([0-9a-f]+) <_?$name>:',
      multiLine: true,
    ).allMatches(listing).single;
    final body = listing.substring(header.end);
    final end = RegExp(r'\bretq?\b').firstMatch(body)!.end;
    final code = body.substring(0, end);
    final calls = call
        .allMatches(code)
        .map((m) => int.parse(m[1]!, radix: 16))
        .toList();
    final inner = dart && name != 'direct_sum';
    require(calls.length == (inner ? 3 : 2), [path, name, calls]);
    final inline = conditional.hasMatch(code);
    require(inline == (!dart && name != 'direct_sum'), [path, name, code]);
    if (inner) {
      selected.add(calls[1]);
      final offset = calls[1] - start;
      final bytes = text.sublist(offset, offset + reference.code.length);
      require(bytes.join(',') == reference.code.join(','), [path, name, bytes]);
    }
    table.add([
      s.host,
      kind,
      row['arm'],
      row['sha256'],
      name,
      address(int.parse(header[1]!, radix: 16)),
      calls.map(address).join(' '),
      if (inner) reference.digest else null,
      if (inner) reference.code.length else null,
      inline,
    ]);
  }
  require(selected.length == (dart ? 1 : 0), path);
}

void inspect(String tool, Sample s, Sample baseline) {
  final reference = leaf.verify(
    tool,
    baseline.path,
    baseline.host,
    baseline.rows('matrix'),
    baseline.text('owners.log').split('\n'),
    'mir-strict/select/object',
  );
  final rows = s.rows('native');
  for (final kind in ['object', 'static', 'shared']) {
    for (final arm in ['dartc', 'c']) {
      final file = rows.singleWhere(
        (r) =>
            r['arm'] == arm &&
            (kind == 'shared'
                ? r['seven'] == kind
                : r['caller'] == 'repeat' && r['kind'] == kind),
      );
      image(tool, s, file, kind, reference);
    }
  }
}
