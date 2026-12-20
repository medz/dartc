import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

typedef Row = Map<String, dynamic>;
const base = '1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197';
const labels = {
  'macos-latest': 'macos-arm64',
  'ubuntu-24.04-arm': 'linux-arm64',
  'ubuntu-24.04': 'linux-x64',
};
const root = 'build/issue-246';
var out = Directory('$root/report')..createSync(recursive: true);
final manifest = (jsonDecode(
  File('$root/campaigns.json').readAsStringSync(),
) as List).cast<Row>();
String digest(String path) =>
    sha256.convert(File(path).readAsBytesSync()).toString();
void require(bool condition, Object detail) {
  if (!condition) throw StateError(detail.toString());
}

Set<String> verifyFiles(String list) {
  final files = <String>{};
  for (final row in File('$root/$list.sha256').readAsLinesSync()) {
    final [sha, name] = row.split('  ');
    final file = '$root/$name';
    require(files.add(file) && digest(file) == sha, file);
  }
  print('Verified ${files.length} saved inputs from $list.sha256');
  return files;
}

String quote(Object? value) {
  if (value == null) return '';
  final s = value.toString().replaceAll('\n', r'\n');
  return s.contains(RegExp('[",]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

class Csv(final String name, List<String> headers) {
  final output = StringBuffer();
  late final int columns;
  int count = 0;
  this {
    columns = headers.length;
    output.writeln(headers.map(quote).join(','));
  }
  void add(List<Object?> fields) {
    require(fields.length == columns, '$name $columns $fields');
    output.writeln(fields.map(quote).join(','));
    count++;
  }

  void save() {
    final path = '${out.path}/$name.csv';
    File(path).writeAsStringSync(output.toString());
    print('$count observations in $path');
  }
}

class Sample(
  final String host,
  final String path,
  final String suite,
  final int job,
) {
  List<Row> rows(String file) =>
      File('$path/$file.jsonl')
          .readAsLinesSync()
          .where((l) => l.isNotEmpty)
          .map((l) => jsonDecode(l) as Row)
          .toList();
  String text(String file) => File('$path/$file').readAsStringSync();
  String local(String absolute) =>
      '$path/${absolute.split("/build/results/").last}';
}

typedef Reader = Iterable<Sample> Function(String name, {bool complete});

// A rerun can retire an earlier Actions archive. The frozen file list was
// checked against a clean extraction of all 51 original, digest-verified ZIPs.
// Input hashes cover file contents, independent of compression and timestamps.
final _saved = _archiveIndex();
Map<String, (int, String)> _archiveIndex() {
  const list = '$root/archives.tsv';
  require(
    digest(list) ==
        'f73a65f608ce663f22c7d34fe565a7b8c3635740985d10e8c194c5fd73b6a99d',
    list,
  );
  require(
    digest('$root/members.sha256') ==
        '33dcffc3de3312246b31ebd183247b3fd241bc38490554e57a24e081f59054b3',
    'members.sha256',
  );
  final files = verifyFiles('members');
  final result = <String, (int, String)>{};
  for (final line in File(list).readAsLinesSync()) {
    final [id, sha, stem] = line.split('\t');
    result['$root/raw/$stem'] = (int.parse(id), 'sha256:$sha');
  }
  require(files.length == 6680 && result.length == 51, list);
  return result;
}

void verifyArchive(String path, Row artifact) {
  final zip = '$path.zip';
  final frozen = Platform.environment['DARTC_BASELINE_FILES'] == 'members'
      ? _saved[path]
      : null;
  if (frozen != null) {
    require(frozen == (artifact['id'], artifact['digest']), path);
  }
  // The frozen list never substitutes for a new upload. A supplied ZIP
  // must always match the Actions digest, including in member mode.
  if (frozen == null || File(zip).existsSync()) {
    require(artifact['digest'] == 'sha256:${digest(zip)}', artifact);
  }
}

Iterable<Sample> hosts(String name, {bool complete = false}) =>
    inputs(name, complete, verifyArchive);

Iterable<Sample> inputs(
  String name,
  bool complete,
  void Function(String, Row) validate,
) sync* {
  final record = manifest.singleWhere((e) => e['name'] == name);
  require(record['fixed'] == base, record);
  for (final entry in labels.entries) {
    if (name == 'budget' && entry.value != 'macos-arm64') continue;
    if (name == 'ordinary' && entry.value != 'linux-arm64') continue;
    final label = entry.key;
    final path = '$root/raw/$name/$name-$label';
    if (!complete && !Directory(path).existsSync()) continue;
    final job = (record['jobs'] as List).cast<Row>().singleWhere(
      (e) => e['label'] == '$name ($label)',
    );
    final artifact = (record['artifacts'] as List).cast<Row>().singleWhere(
      (e) => e['name'] == '$name-$label',
    );
    validate(path, artifact);
    final host = Sample(entry.value, path, name, job['job']);
    final prepared = host.text('prepare.log');
    require(
      prepared.contains(base) &&
          prepared.contains('3.14.0') &&
          prepared.contains(
            'ec97898b138a28d85a282379e31178b0731d6d3d20b3c3746aa30237e50248b7',
          ),
      path,
    );
    if (complete) require(job['completion'] == 'success', job);
    yield host;
  }
}
