import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

int hex(String value) => int.parse(value, radix: 16);
String addr(int value) => '0x${value.toRadixString(16)}';

// Match the slot addressed by each stub with its real ELF relocation.
// Resolve branches from disassembly instead of searching x64 byte strings
// for apparent call opcodes that could belong to immediate operands.
Map<int, String> stubs(
  int base,
  ByteData code,
  Map<int, String> slots,
  bool arm,
) {
  final targets = <int, String>{};
  int word(int i) => code.getUint32(i, Endian.little);
  for (var i = 0; i + (arm ? 12 : 8) <= code.lengthInBytes; i += arm ? 4 : 1) {
    int slot;
    if (arm) {
      final p = word(i);
      if (p & 0x9f00001f != 0x90000010) continue;
      final q = word(i + 4);
      if (q & 0xffc003ff != 0xf9400210 || word(i + 8) != 0xd61f0200) continue;
      final pages = (((p >> 5) & 0x7ffff) << 2 | ((p >> 29) & 3)).toSigned(21);
      slot = ((base + i) & ~4095) + pages * 4096 + ((q >> 10) & 4095) * 8;
    } else {
      if (code.getUint16(i, Endian.little) != 0x25ff ||
          code.getUint16(i + 6, Endian.little) != 0x9090) {
        continue;
      }
      slot = base + i + 6 + code.getInt32(i + 2, Endian.little);
    }
    if (slots[slot] case final name?) targets[base + i] = name;
  }
  if (targets.length != slots.length ||
      targets.values.toSet().length != slots.length) {
    throw StateError('Incomplete import table: $targets vs $slots');
  }
  return targets;
}

Future<void> main(List<String> args) async {
  final dir = args.single;
  final headers = File('$dir/headers').readAsStringSync();
  final arm = headers.contains('AArch64');
  if (!arm && !headers.contains('X86-64')) throw StateError('Wrong ISA');
  final text = RegExp(r'\.text\s+PROGBITS\s+(\w+) \w+ (\w+)')
      .firstMatch(headers)!;
  final code = File('$dir/debug.bin').readAsBytesSync();
  if (code.length != hex(text[2]!)) throw StateError('Wrong size');
  final slots = <int, String>{};
  for (final entry in File('$dir/imports').readAsLinesSync()) {
    final row = entry.split(RegExp(r'\s+'));
    slots[hex(row.first)] = row[4];
  }
  final targets = stubs(hex(text[1]!), ByteData.sublistView(code), slots, arm);
  await collect(dir, arm, slots, targets);
}

Future<void> collect(
  String dir,
  bool arm,
  Map<int, String> slots,
  Map<int, String> targets,
) async {
  final branch = RegExp(
    r'^\s*([0-9a-f]+):\s+(?:bl|b|callq?|jmpq?)\s+([0-9a-f]+)\b',
  );
  final page = RegExp(r'^\s*([0-9a-f]+):\s+adrp\s+(x\d+),\s+([0-9a-f]+)\b');
  final addition = RegExp(
    r'^\s*([0-9a-f]+):\s+add\s+x\d+,\s*(x\d+),\s*#0x([0-9a-f]+)\b',
  );
  final lea = RegExp(r'^\s*([0-9a-f]+):\s+lea\s+.*\(%rip\).*#\s+([0-9a-f]+)\b');
  final label = RegExp(r'^[0-9a-f]+ <(.+)>:$');
  final callers = {for (final name in slots.values) name: <String>{}};
  final rows = ['symbol\tvia\tat\tcaller\tuse'];
  final child = await Process.start('objdump', [
    '--no-show-raw-insn',
    '-d',
    '--section=.text',
    '$dir/dartc',
  ]);
  final errors = child.stderr.transform(utf8.decoder).join();
  var fn = '';
  RegExpMatch? previous;
  await for (final line
      in child.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.endsWith('>:')) {
      fn = label.firstMatch(line)![1]!;
      continue;
    }
    final prior = previous;
    previous = arm ? page.firstMatch(line) : null;
    final direct = branch.firstMatch(line);
    final m =
        direct ??
        (arm
            ? (prior == null ? null : addition.firstMatch(line))
            : lea.firstMatch(line));
    if (m == null) continue;
    final int to;
    if (arm && direct == null) {
      if (m[2] != prior![2] || hex(m[1]!) != hex(prior[1]!) + 4) continue;
      to = hex(prior[3]!) + hex(m[3]!);
    } else {
      to = hex(m[2]!);
    }
    if (targets[to] case final symbol?) {
      callers[symbol]!.add(fn);
      rows.add(
        '$symbol\t${addr(to)}\t0x${m[1]!}\t$fn\t${direct == null ? "address" : "branch"}',
      );
    }
  }
  final err = await errors;
  if (await child.exitCode != 0) throw StateError(err);
  File('$dir/calls.tsv').writeAsStringSync('${rows.join('\n')}\n');
  final summary = ['symbol\tslot\tcallers'];
  for (final e in slots.entries) {
    summary.add('${e.value}\t${addr(e.key)}\t${callers[e.value]!.join(', ')}');
  }
  File('$dir/owners.tsv').writeAsStringSync('${summary.join('\n')}\n');
  print([
    slots.length,
    rows.length - 1,
    callers.entries.where((e) => e.value.isEmpty).map((e) => e.key).toList(),
  ]);
}
