import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart' show Architecture;

import 'kernel.dart';
import 'sha.dart';
import 'init.dart';
import 'raw_pool.dart';
import 'abi.dart';

const invoke = '.auto.invoke', initialize = '.auto.initialize';
final rawCall = LirSignature([ptr, word, ptr]);
const errors = {
  'missing': 'The dartc shared resource could not be loaded.',
  'version': 'The dartc shared resource does not match this compiler.',
  'protect': 'Cannot protect restored dartc constants.',
  'alloc': 'Cannot allocate memory to restore dartc constants.',
};
List<int> str(String s) => [...utf8.encode(s), 0];
LirFunction gateway(String original) {
  final start = LirBlock(rawCall.parameters),
      go = LirBlock(),
      fail = LirBlock();
  final [request, length, result] = start.parameters;
  start.call('pthread_once', [
    start.addressOf('.auto.once'),
    start.addressOf(initialize),
  ]);
  final error = start.get(.ptr, start.addressOf('.auto.error'));
  start.choose(start.isNull(error), go, fail);
  go.add(Call(original, rawCall, [request, length, result]));
  go.end(Return());
  final copy = fail.call('strdup', [error]);
  fail.put(.ptr, result, copy);
  fail.put(.i64, result, fail.call('strlen', [error]), 8);
  fail.put(.i64, result, fail.c(0), 16);
  fail.put(.i64, result, fail.c(0), 24);
  fail.end(Return());
  return LirFunction(invoke, rawCall, [start, go, fail]);
}

LirModule boot({
  required bool mac,
  required Architecture? shaCpu,
  required String original,
  required int payload,
  required int packed,
  required int refsOffset,
  required int rawWire,
  required LirModule decoder,
  required List<int> packedDigest,
  required int wire,
  required int refsLength,
  required int entries,
}) {
  final body = loaderModule();
  return LirModule(
    functions: [
      ...body.functions,
      sha(),
      if (shaCpu != null) selectDigest(shaCpu),
      ...decoder.functions,
      unpack(
        decoder.functions.singleWhere((f) => f.name.endsWith('.lzDecode')),
        rawWire,
        packed,
        wire,
        shaCpu != null ? selectedDigest : shaName,
      ),
      install(payload, refsLength, refsOffset),
      readPool(wire),
      start(initialize, rawWire, wire, workspaceBytes(entries)),
      gateway(original),
    ],
    externals: [
      ...body.externals,
      if (shaCpu != null) ...[
        if (shaCpu == Architecture.arm64)
          LirExternal(hwcap, hwcapSignature)
        else
          LirExternal(probeSha, probeSignature),
        LirExternal(sha2, shaSignature),
      ],
      for (final e in sigs.entries) LirExternal(e.key, e.value),
      LirExternal(original, rawCall),
    ],
    data: [
      ...body.data,
      LirData('.auto.dlInfo', List.filled(32, 0), writable: true),
      LirData('.auto.rawSuffix', str(suffix)),
      LirData('.auto.fileMode', str('rb')),
      LirData(
        '.auto.shaK',
        leWords([
          ...k,
          if (shaCpu != null) ...iv,
          if (shaCpu == Architecture.x64) ...[
            0x00010203,
            0x04050607,
            0x08090a0b,
            0x0c0d0e0f,
          ],
        ]),
      ),
      LirData('.auto.packedDigest', digestWords(packedDigest)),
      LirData(
        '.auto.once',
        (ByteData(16)..setUint32(0, mac ? 0x30b1bcba : 0, Endian.little)).buffer
            .asUint8List(),
        writable: true,
      ),
      LirData('.auto.error', List.filled(8, 0), writable: true),
      for (final e in errors.entries)
        LirData(
          '.auto.${e.key}',
          str(
            jsonEncode({'error': 'resource', 'message': e.value, 'stack': ''}),
          ),
        ),
    ],
  );
}
