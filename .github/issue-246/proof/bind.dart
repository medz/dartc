import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const targets = {
  'macos-latest': 'macos-arm64',
  'ubuntu-24.04-arm': 'linux-arm64',
  'ubuntu-24.04': 'linux-x64',
};

String dump(String tool, String flag, String file, bool mac) {
  final r = Process.runSync(tool, [flag, '-j', mac ? '__text' : '.text', file]);
  if (r.exitCode != 0) throw StateError('$file ${r.stderr}');
  return r.stdout as String;
}

List<int> section(String output) {
  final result = <int>[];
  for (final line in output.split('\n')) {
    final row = line.trim().split(RegExp(r' {2,}')).first.split(' ');
    if (row.length < 2 || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(row.first)) {
      continue;
    }
    final hex = row.skip(1).join();
    for (var i = 0; i < hex.length; i += 2) {
      result.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
  }
  return result;
}

typedef Row = Map<String, dynamic>;

typedef Verified = ({List<int> code, String digest, String disassembly});

Verified verify(
  String tool,
  String dir,
  String host,
  List<Row> rows,
  List<String> owners,
  String id,
) {
  final [flags, source, kind] = id.split('/');
  final [mir, mode] = flags.split('-');
  final mac = host == 'macos-arm64';
  Row one(String stage) =>
      rows.singleWhere((r) => r['stage'] == stage && r['case'] == id);
  final built = one('generation'), artifact = one('artifact');
  final path =
      '$dir/matrix/$id/${(artifact['file'] as String).split('/').last}';
  final digest = sha256.convert(File(path).readAsBytesSync()).toString();
  final command = built['command'] as List;
  final header = File('$dir/matrix/$id/leaf.h').readAsLinesSync();
  if (header.where((v) => v.contains('combine')).single !=
      'int64_t combine(int64_t, int64_t);') {
    throw StateError('Wrong public ABI $path');
  }
  if (built['stdout'] != 'backend=ssa target=$host\n' ||
      built['code'] != 0 ||
      command[1] != 'build/control/$source.dart' ||
      !command.contains('--report-backend') ||
      command[command.indexOf('--kind') + 1] != kind ||
      command.contains('--only-ssa') != (mode == 'strict') ||
      command.contains('--no-simplify-mir') != (mir == 'plain') ||
      artifact['sha256'] != digest ||
      !owners.any(
        (s) =>
            s.startsWith('$id ') &&
            s.endsWith('Backend.ssa [combine] CLI=$digest API=$digest'),
      )) {
    throw StateError('Wrong producer $path');
  }
  final disassembly = dump(tool, '-dr', path, mac);
  final contents = dump(tool, '-s', path, mac);
  final code = section(contents);
  final address = RegExp(
    r'^([0-9a-f]+) <_?combine>:',
    multiLine: true,
  ).allMatches(disassembly).single[1]!;
  final start = RegExp(
    r'^\s*([0-9a-f]+)\s+[0-9a-f]{2}',
    multiLine: true,
  ).firstMatch(contents)![1]!;
  if (code.isEmpty ||
      code.length != artifact['text'] ||
      int.parse(address, radix: 16) != int.parse(start, radix: 16) ||
      RegExp(r'(R_X86_64_|R_AARCH64_|ARM64_RELOC_)').hasMatch(disassembly)) {
    throw StateError('$path $code $disassembly');
  }

  return (code: code, digest: digest, disassembly: disassembly);
}

void mutate(
  StringBuffer bad,
  StringBuffer witnesses,
  String host,
  String id,
  String claim,
  List<int> code,
) {
  final [flags, name, _] = id.split('/');
  final mir = flags.split('-').first;
  final x64 = host == 'linux-x64';
  final changed = [...code];
  if (name == 'record') {
    changed.removeRange(0, 4);
  } else if (mir == 'plain') {
    if (x64) {
      changed[11] = 0xc0;
    } else {
      changed.replaceRange(8, 12, [1, 0, 0, 0x14]);
    }
  } else if (x64) {
    changed.removeRange(4, 7);
  } else {
    changed[3] = 0x8b;
  }
  bad.writeln('-- $host $id mutation');
  bad.writeln('example : $claim $changed := by checkedLeaf');
  final evaluator = x64 ? 'amd' : 'arm';
  final state = x64 ? 'badAmd' : 'badArm';
  final output = '($evaluator $changed $state).map Exit.result';
  final expected = 'answer ${name == "select"} 0x7fffffffffffffff 1';
  witnesses.writeln('-- $host $id mutation');
  witnesses.writeln('#guard ($output).isSome');
  witnesses.writeln('example : $output ≠ some ($expected) := by decide');
  witnesses.writeln('example : ¬ $claim $changed := by');
  witnesses.writeln('  intro h');
  witnesses.writeln(
    '  have e := congrArg (fun r => r.map Exit.result) (h $state)',
  );
  witnesses.writeln('  exact (show $output ≠ some ($expected) by decide) e');
}

void main(List<String> args) {
  final [matrix, tool, folder] = args;
  final source = File('$folder/Leaf.lean').readAsStringSync();
  final proof = StringBuffer(source), bad = StringBuffer(source);
  final witnesses = StringBuffer(source);
  final records = StringBuffer();
  for (final target in targets.entries) {
    final x64 = target.value == 'linux-x64';
    final dir = '$matrix/matrix-${target.key}';
    final rows = File('$dir/matrix.jsonl')
        .readAsLinesSync()
        .map((l) => jsonDecode(l) as Row)
        .toList();
    final owners = File('$dir/owners.log').readAsLinesSync();
    var count = 0;
    for (final mir in ['mir', 'plain']) {
      for (final mode in ['default', 'strict']) {
        for (final name in ['direct', 'record', 'select']) {
          for (final kind in ['object', 'static', 'shared']) {
            final id = '$mir-$mode/$name/$kind';

            final (:code, :digest, :disassembly) = verify(
              tool,
              dir,
              target.value,
              rows,
              owners,
              id,
            );
            final claim = '${x64 ? "SysVOK" : "ArmOK"} ${name == "select"}';
            proof.writeln('-- ${target.value} $id $digest');
            proof.writeln('example : $claim $code := by checkedLeaf');
            if (mode == 'strict' &&
                kind == 'object' &&
                (name == 'select' || name == 'record' && mir == 'mir')) {
              mutate(bad, witnesses, target.value, id, claim, code);
            }
            records.writeln(
              jsonEncode({
                'host': target.value,
                'id': id,
                'image': digest,
                'bytes': code,
                'listing': disassembly,
              }),
            );
            count++;
          }
        }
      }
    }
    if (count != 36) throw StateError('Wrong count $count');
    print('${target.value} $count checked source/CLI/API/image bindings');
  }
  File('$folder/Bound.lean').writeAsStringSync(proof.toString());
  File('$folder/Negative.lean').writeAsStringSync(bad.toString());
  File('$folder/Witnesses.lean').writeAsStringSync(witnesses.toString());
  File('$folder/code.jsonl').writeAsStringSync(records.toString());
}
