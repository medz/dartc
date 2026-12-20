import 'dart:convert';
import 'dart:math' show max;

import 'package:crypto/crypto.dart';

import '../proof/bind_fold.dart' show readText;
import 'common.dart';

final table = Csv('mixed', [
  'host',
  'case',
  'owner',
  'removed_do_block',
  'file_sha256',
  'bodies',
  'imported',
  'text_sha256',
  'entry_file_sha256',
  'entry_text_sha256',
  'entry_API_sha256',
  'entry_same_file',
  'workspace_API_file_sha256',
  'workspace_API_text_sha256',
  'workspace_same_text',
  'exit',
  'stdout',
  'c_layout_matches',
  'asm_layout_matches',
  'worker_observation',
  'max_overlap_lower_bound_ns',
]);

typedef Owner = ({String image, String text});

Map<String, Owner> required(Sample sample, String tool) {
  final raw = sample.text('mixed-bodies.log');
  require(
    raw.contains('+5: All tests passed!') &&
        'strict=1 '.allMatches(raw).length == 5,
    sample.path,
  );
  final claims = RegExp(
    r'^(\w+) ([\w,]+) input=(\w+) CLI=(\w+) API=(\w+) (\w+) -> (\w+) exit=0$',
    multiLine: true,
  );
  final result = <String, Owner>{};
  for (final match in claims.allMatches(raw)) {
    final name = match[1]!, policy = match[2]!;
    final file = '${sample.path}/$name-$policy';
    final from = name == 'workers' ? 'together' : 'run';
    final to = {
      'state': 'step',
      'collect': 'push',
      'workers': 'observe',
    }[name]!;
    require(
      match[3] == digest('${sample.path}/$name.dart') &&
          match[4] == digest(file) &&
          match[4] == match[5] &&
          match[6] == from &&
          match[7] == to,
      file,
    );
    final id = name == 'workers' ? '$name-$policy' : name;
    final code = readText(tool, file, sample.host.startsWith('macos'));
    result[id] = (image: match[4]!, text: sha256.convert(code).toString());
  }
  require(result.length == 5, sample.path);
  return result;
}

typedef Rebuilt = ({Row app, bool? c, bool? asm});

void checkEntry(
  Sample other,
  List<Row> rows,
  Row app,
  String id,
  String key,
  String tool,
) {
  final file = other.local(app['file']);
  final text = sha256
      .convert(readText(tool, file, other.host.startsWith('macos')))
      .toString();
  require(
    text == app['text_sha256'] &&
        digest(file) == app['sha256'] &&
        digest('$file.dart') == app['source'] &&
        app['exit'] == 0,
    file,
  );
  if (app['owner'] == 'mixed') {
    final refusal = rows.singleWhere(
      (r) => r['id'] == id && r['originalStrict'] != null,
    );
    require(
      refusal['originalStrict'] == 1 &&
          refusal['stderr'].contains('Not supported yet:') &&
          refusal['requiredAPI'] == app['sha256'] &&
          app['api'] == app['sha256'],
      key,
    );
  }
}

(String?, int) observations(String body, String id) {
  final status = RegExp(
    r'^Thread observations [\w,-]+ [\w,]+ (\w+)$',
    multiLine: true,
  ).firstMatch(body)?[1];
  final probes = RegExp(
    r'^joined (\d+) (\d+) (\d+) overlap=(\w+)$',
    multiLine: true,
  ).allMatches(body);
  var lower = 0;
  for (final p in probes) {
    final diff = int.parse(p[1]!) + int.parse(p[2]!) - int.parse(p[3]!);
    require('${diff > 0}' == p[4], id);
    lower = max(lower, diff);
  }
  require((status == 'joined') == probes.isNotEmpty, id);
  return (status, lower);
}

Map<String, Rebuilt> rebuild(Sample sample, String tool) {
  final other = hosts(
    'crossing',
    complete: true,
  ).singleWhere((r) => r.host == sample.host);
  final rows = other.rows('native');
  final apps = rows.where((r) => r['arm'] == 'default' || r['arm'] == 'strict');
  require(apps.length == 42, other.path);
  final timed = <String, Row>{
    for (final m in ['whole', 'hot'])
      for (final r in sample.rows(m))
        if (r['kind'] == 'native') r['program']: r,
  };
  final result = <String, Rebuilt>{};
  for (final app in apps) {
    final id = app['id'] as String;
    final mode = id.split('-').last;
    final key = '${id.substring(0, id.lastIndexOf("-"))}-${app["arm"]}-$mode';
    checkEntry(other, rows, app, id, key, tool);
    final alias =
        key.startsWith('many-strict-') || key.startsWith('local-strict-');
    if (alias) {
      final ordinary = apps.singleWhere(
        (r) => r['id'] == id && r['arm'] == 'default',
      );
      require(
        ordinary['sha256'] == app['sha256'] &&
            ordinary['source'] == app['source'],
        key,
      );
    }
    final measures =
        timed[alias ? key.replaceFirst('-strict-', '-default-') : key];
    require((measures == null) == (mode == 'small'), key);
    final output = sha256.convert(utf8.encode(app['stdout'])).toString();
    if (measures != null) {
      require(output == measures['stdoutSha256'], key);
      final dartc = measures['arms'][1];
      require(
        dartc['textBytes'] == app['text'] && dartc['fileBytes'] == app['size'],
        key,
      );
    }
    final match = <String, bool?>{};
    for (final (arm, index) in [('c', 0), ('asm', 2)]) {
      final ctrl = rows.singleWhere((r) => r['id'] == id && r['arm'] == arm);
      require(
        ctrl['exit'] == 0 &&
            ctrl['stdout'] == app['stdout'] &&
            digest(other.local(ctrl['file'])) == ctrl['sha256'],
        [key, arm],
      );
      final ref = measures?['arms'][index];
      match[arm] = ref == null
          ? null
          : ref['textBytes'] == ctrl['text'] &&
                ref['fileBytes'] == ctrl['size'];
    }
    result[key] = (app: app, c: match['c'], asm: match['asm']);
  }
  return result;
}

void parse(
  Sample sample,
  String mode,
  Map<String, Owner> owners,
  Map<String, Rebuilt> rebuilt,
) {
  final raw = sample.text('$mode.log');
  final heading = RegExp(
    r'^([\w,-]+) backend=(\w+) target=([\w-]+)$',
    multiLine: true,
  );
  final list = heading.allMatches(raw).toList();
  require(list.length == 14, [sample.host, mode, list.length]);
  for (final (i, m) in list.indexed) {
    final id = m[1]!, backend = m[2]!;
    final source = id.split('-').first;
    final mixedSource = ['state', 'collect', 'workers'].contains(source);
    final altered = id.contains('-strict-') && mixedSource;
    final pure = !mixedSource || altered;
    require(
      id.endsWith('-$mode') &&
          m[3] == sample.host &&
          backend == (pure ? 'ssa' : 'mixed'),
      id,
    );
    final body = raw.substring(
      m.end,
      i + 1 == list.length ? raw.length : list[i + 1].start,
    );
    final file = RegExp(
      r'^.*?, sha256=([0-9a-f]{64})$',
      multiLine: true,
    ).allMatches(body).single[1];
    final verified = RegExp(
      r'^Verified ([\w,-]+) SSA \[([^\]]+)\], imported (\w+), text sha256=(\w+)$',
      multiLine: true,
    ).firstMatch(body);
    require(pure ? verified == null : verified?[1] == id, id);
    final key = id.replaceFirst('-default-$mode', '');
    final api = mode == 'check' || mode == 'whole' ? owners[key] : null;
    if (!pure && ['check', 'whole'].contains(mode)) require(api != null, key);
    final (status, lower) = observations(body, id);
    require((source == 'workers' && mode != 'small') == (status != null), id);
    final image = rebuilt[id.replaceFirst('-check', '-whole')]!;
    final entry = image.app;
    require(
      backend == entry['owner'] &&
          (pure
              ? entry['sha256'] == file
              : entry['text_sha256'] == verified?[4]),
      [sample.host, id],
    );
    table.add([
      sample.host,
      id,
      backend,
      altered,
      file,
      verified?[2],
      verified?[3],
      verified?[4],
      entry['sha256'],
      entry['text_sha256'],
      entry['api'],
      entry['sha256'] == file,
      api?.image,
      api?.text,
      api == null ? null : api.text == verified?[4],
      entry['exit'],
      entry['stdout'],
      mode == 'check' ? null : image.c,
      mode == 'check' ? null : image.asm,
      status,
      if (status == null) null else lower,
    ]);
  }
}

void main(List<String> args) {
  final tool = args.single;
  for (final sample in hosts('mixed', complete: true)) {
    final owners = required(sample, tool);
    final entries = rebuild(sample, tool);
    for (final mode in ['check', 'small', 'whole', 'hot']) {
      parse(sample, mode, owners, entries);
    }
  }
  table.save();
}
