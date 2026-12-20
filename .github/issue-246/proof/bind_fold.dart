import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'bind.dart' show Row, dump, section, targets;

List<int> readText(String tool, String path, bool mac) =>
    section(dump(tool, '-s', path, mac));

List<int> decode(String tool, String path, bool mac, bool x64, bool ssa) {
  final output = dump(tool, '-dr', path, mac);
  final label = ssa ? r'ssa\.\d+\.fold<fn0>' : r'_?runSum';
  final symbol = RegExp(
    '^([0-9a-f]+) <$label>:',
    multiLine: true,
  ).allMatches(output).single;
  final start = int.parse(symbol[1]!, radix: 16);
  final stop = RegExp(
    r'^\s*([0-9a-f]+):.*\bretq?\s*$',
    multiLine: true,
  ).firstMatch(output.substring(symbol.end))!;
  final end = int.parse(stop[1]!, radix: 16) + (x64 ? 1 : 4);
  final contents = dump(tool, '-s', path, mac);
  final base = RegExp(
    r'^\s*([0-9a-f]+)\s+[0-9a-f]{2}',
    multiLine: true,
  ).firstMatch(contents)![1]!;
  final offset = int.parse(base, radix: 16);
  final code = section(contents).sublist(start - offset, end - offset);
  if (code.isEmpty) throw StateError(path);
  if (x64) return code;
  final data = ByteData.sublistView(Uint8List.fromList(code));
  return [
    for (int i = 0; i < code.length; i += 4) data.getUint32(i, Endian.little),
  ];
}

void bind(
  String tool,
  String dir,
  String host,
  StringBuffer proof,
  StringBuffer log,
) {
  final mac = host == 'macos-arm64', x64 = host == 'linux-x64';
  final rows = File('$dir/native.jsonl')
      .readAsLinesSync()
      .map((s) => jsonDecode(s) as Row)
      .toList();
  final targetName = dir.split('/').last;
  final evaluator = x64 ? 'sysVFold' : 'armFold';
  for (final name in ['sum', 'record_sum']) {
    final prefix = '$name-long';
    final named = '$dir/$prefix/strict-symbols';
    final text = sha256.convert(readText(tool, named, mac)).toString();
    final record = rows.singleWhere(
      (r) => r['named']?.endsWith('/$prefix/strict-symbols') == true,
    );
    if (record['textDigest'] != text) throw StateError(named);
    for (final arm in ['strict', 'c', 'assembly']) {
      final path = '$dir/$prefix/$arm';
      final sha = sha256.convert(File(path).readAsBytesSync()).toString();
      final image = rows.singleWhere(
        (e) =>
            e['sha256'] != null && e['file'].endsWith('/$prefix/$arm') == true,
      );
      if (sha != image['sha256']) throw StateError(path);
      final strict = arm == 'strict';
      if (strict &&
          sha256.convert(readText(tool, path, mac)).toString() != text) {
        throw StateError(path);
      }
      final body = decode(tool, strict ? named : path, mac, x64, strict);
      final proposition = strict ? 'source' : 'independent';
      proof.writeln('-- $targetName $prefix $arm $sha');
      proof.writeln(
        'example (v : V) : $evaluator v $body = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by',
      );
      proof.writeln('  exact congrArg some ($proposition v)');
      log.writeln(
        jsonEncode({
          'sample': targetName,
          'program': prefix,
          'host': host,
          'image': sha,
          'arm': arm,
          'input': body,
        }),
      );
    }
  }
}

void main(List<String> args) {
  final [root, tool, ...flags] = args;
  final folder = '$root/proof';
  final proof = StringBuffer(File('$folder/Fold.lean').readAsStringSync());
  final log = StringBuffer();
  for (final target in targets.entries) {
    final dir = '$root/raw/mixed/mixed-${target.key}';
    if (!Directory(dir).existsSync() && flags.contains('partial')) continue;
    bind(tool, dir, target.value, proof, log);
  }
  bind(tool, '$root/metal/recheck', 'macos-arm64', proof, log);
  File('$folder/Actual.lean').writeAsStringSync(proof.toString());
  File('$folder/fold.jsonl').writeAsStringSync(log.toString());
}
