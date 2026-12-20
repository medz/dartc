import 'dart:io';

import 'package:crypto/crypto.dart';

import '../proof/bind.dart' show dump, section;
import 'common.dart';
import 'matrix.dart' show owners;

final bound = StringBuffer(File('$root/proof/Gate.lean').readAsStringSync());
final examples = <String, List<int>>{};

void fixups(String code, int start, bool mac, bool x64) {
  final entries = RegExp(
    r'^\s*([0-9a-f]+):\s+((?:R_|ARM64_RELOC_)\S+)\s+(\S+)\s*$',
    multiLine: true,
  );
  final found = [
    for (final m in entries.allMatches(code))
      (int.parse(m[1]!, radix: 16) - start, m[2]!, m[3]!),
  ];
  final page = mac ? 'ARM64_RELOC_PAGE21' : 'R_AARCH64_ADR_PREL_PG_HI21';
  final low = mac ? 'ARM64_RELOC_PAGEOFF12' : 'R_AARCH64_ADD_ABS_LO12_NC';
  final call = mac ? 'ARM64_RELOC_BRANCH26' : 'R_AARCH64_CALL26';
  final address = mac ? 'l.dartc.export.mutex' : '.data';
  final prefix = mac ? '_' : '';
  final expected = x64
      ? [
          (16, 'R_X86_64_PC32', '.data-0x4'),
          (21, 'R_X86_64_PLT32', 'pthread_mutex_lock-0x4'),
          (31, 'R_X86_64_PC32', '.data-0x4'),
          (36, 'R_X86_64_PLT32', 'pthread_mutex_unlock-0x4'),
        ]
      : [
          (20, page, address),
          (24, low, address),
          (28, call, '${prefix}pthread_mutex_lock'),
          (36, page, address),
          (40, low, address),
          (44, call, '${prefix}pthread_mutex_unlock'),
        ];
  require(
    found.length == expected.length &&
        found.indexed.every((e) => e.$2 == expected[e.$1]),
    [found, expected],
  );
}

void theorem(String path, bool x64, List<int> code) {
  final claim = x64 ? 'amd64' : 'aarch';
  final shape = examples.putIfAbsent(claim, () => code);
  require(code.join(',') == shape.join(','), path);
  bound.writeln('-- $path ${digest(path)}');
}

void prove() {
  for (final entry in examples.entries) {
    final name = entry.key;
    final x64 = name == 'amd64';
    bound.writeln('def ${name}Bytes : List Nat := ${entry.value}');
    bound.writeln('example (g : W) (f : Service) (s : Entry) :');
    bound.writeln(
      '    $name ${name}Bytes g f s = some (expected $x64 g f s) := by',
    );
    bound.writeln('  simp [${name}Bytes, $name, expected, invoke, wrapped]');
    bound.writeln('  bv_decide');
    final mutant = [...entry.value];
    if (x64) {
      mutant.replaceRange(25, 28, [0x48, 0x01, 0xf3]);
    } else {
      mutant[34] = 1;
    }
    bound.writeln('def ${name}Bad : List Nat := $mutant');
    bound.writeln(
      'example : ($name ${name}Bad 1024 clearVolatiles (exampleEntry $x64)).map Exit.result = some 3 := by decide',
    );
    bound.writeln(
      'example : (expected $x64 1024 clearVolatiles (exampleEntry $x64)).result = 7 := by decide',
    );
  }
  File('$root/proof/Calls.lean').writeAsStringSync(bound.toString());
}

const bodies =
    'step, callStep, directSum, recordSum, narrowStep, listSum, listSums';
final table = Csv('wrappers', [
  'host',
  'options',
  'object_sha256',
  'archive_sha256',
  'shared_sha256',
  'direct_offset',
  'record_offset',
  'each_B',
  'pair_body_sha256',
  'locks',
  'unlocks',
]);
final symbols = RegExp(
  r'^([0-9a-f]+) <_?(direct_sum|record_sum|narrow_step)>:',
  multiLine: true,
);

List<Object> pair(String tool, Sample host, String path) {
  final mac = host.host == 'macos-arm64';
  final x64 = host.host == 'linux-x64';
  final listing = dump(tool, '-dr', path, mac);
  final text = section(dump(tool, '-s', path, mac));
  final entries = symbols.allMatches(listing).toList();
  require(
    entries.map((m) => m[2]).join('/') == 'direct_sum/record_sum/narrow_step',
    path,
  );
  final [a, b, c] = entries.map((m) => int.parse(m[1]!, radix: 16)).toList();
  final direct = text.sublist(a, b), record = text.sublist(b, c);
  require(direct.isNotEmpty && direct.join('/') == record.join('/'), path);
  final arithmetic = x64
      ? RegExp(r'addq\s+%r12, %rbx')
      : RegExp(r'add\s+x19, x19, x20');
  final lock = RegExp('pthread_mutex_lock'),
      unlock = RegExp('pthread_mutex_unlock');
  for (final i in [0, 1]) {
    final code = listing.substring(entries[i].end, entries[i + 1].start);
    fixups(code, i == 0 ? a : b, mac, x64);
    final sum = arithmetic.allMatches(code).single;
    require(
      lock.allMatches(code).single.end < sum.start &&
          unlock.allMatches(code).single.start > sum.end,
      path,
    );
  }
  final before = lock.allMatches(listing).length,
      after = unlock.allMatches(listing).length;
  require(before == 7 && after == 7, path);
  theorem(path, x64, direct);
  return [a, b, b - a, sha256.convert(direct).toString(), before, after];
}

void check(String tool, Sample host, String options, List<Row> rows) {
  final digests = <String>[];
  final dir = '${host.path}/matrix/$options/steps';
  for (final kind in ['object', 'static', 'shared']) {
    final id = '$options/steps/$kind';
    final image = rows.singleWhere(
      (r) => r['case'] == id && r['stage'] == 'artifact',
    );
    final header = File('$dir/$kind/steps.h').readAsLinesSync();
    for (final name in ['direct_sum', 'record_sum']) {
      require(header.contains('int64_t $name(int64_t, int64_t);'), id);
    }
    final actual = digest(host.local(image['file']));
    require(image['sha256'] == actual && owners(host, id, image) == bodies, id);
    digests.add(actual);
  }
  final path = '$dir/object/steps.o';
  require(digest('$dir/static/member.o') == digests.first, path);
  table.add([host.host, options, ...digests, ...pair(tool, host, path)]);
}

void main(List<String> args) {
  for (final host in hosts('matrix', complete: true)) {
    final rows = host.rows('matrix');
    for (final mir in ['mir', 'plain']) {
      for (final mode in ['default', 'strict']) {
        check(args.single, host, '$mir-$mode', rows);
      }
    }
  }
  prove();
  table.save();
}
