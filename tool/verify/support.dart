/// What the verification drivers share: commands, pinned tools and the A64
/// code that LLVM reads from a Mach-O object.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Runs [command] in [directory] and gives its output, or fails with it.
String output(
  List<String> command, {
  String? directory,
  Map<String, String>? environment,
}) {
  final result = Process.runSync(
    command.first,
    command.sublist(1),
    workingDirectory: directory,
    environment: environment,
  );
  if (result.exitCode != 0) {
    fail('$command (${result.exitCode}):\n${result.stdout}${result.stderr}');
  }
  return '${result.stdout}';
}

/// Fails unless [file] has the SHA-256 [digest] of the pinned release.
void requireDigest(File file, String digest) {
  if ('${sha256.convert(file.readAsBytesSync())}' != digest) {
    fail('${file.path} is not the pinned release ($digest).');
  }
}

Never fail(String message) {
  stderr.writeln(message);
  exit(1);
}

/// One A64 instruction as LLVM prints it.
typedef Instruction = ({int word, String op, List<String> operands});

/// The instructions of [symbol] in [object] by address, as LLVM reads them.
Map<int, Instruction> disassemble(File object, String symbol) {
  final listing = output([
    'xcrun',
    'llvm-objdump',
    '-d',
    '--disassemble-symbols=_$symbol',
    object.path,
  ]);
  final code = {
    for (final line in RegExp(
      r'^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+(\S+)[ \t]*([^\n]*)$',
      multiLine: true,
    ).allMatches(listing))
      int.parse(line[1]!, radix: 16): (
        word: int.parse(line[2]!, radix: 16),
        op: line[3]!,
        operands: line[4]!
            .split(' <')
            .first
            .split(';')
            .first
            .trim()
            .split(', '),
      ),
  };
  if (code.isEmpty) fail('No A64 instructions for _$symbol in ${object.path}.');
  return code;
}

/// Where the text section of [object] starts in the file, for an address in
/// it, and how many bytes it has.
({int address, int offset, int size}) textSection(File object) {
  final section = RegExp(
    r'sectname __text\s+segname __TEXT\s+addr (\S+)\s+size (\S+)\s+offset (\d+)',
  ).firstMatch(output(['otool', '-l', object.path]))!;
  return (
    address: int.parse(section[1]!),
    offset: int.parse(section[3]!),
    size: int.parse(section[2]!),
  );
}

/// [object] with the instruction words starting at [pc] replaced by [words].
Uint8List patched(File object, int pc, List<int> words) {
  final text = textSection(object);
  final bytes = object.readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  for (final (i, word) in words.indexed) {
    data.setUint32(
      text.offset + pc - text.address + 4 * i,
      word,
      Endian.little,
    );
  }
  return bytes;
}
