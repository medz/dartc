import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart' show Architecture;

import 'kernel.dart';

const shaName = '.auto.digest', selectedDigest = '.auto.digest.selected';
const sha2 = '.auto.digest.sha2', probeSha = '.auto.digest.probe';
const hwcap = 'getauxval';
final hwcapSignature = LirSignature([word], word);
final probeSignature = LirSignature([], word);
final shaSignature = LirSignature([ptr, ptr, ptr, ptr], word);
const iv = [
  0x6a09e667,
  0xbb67ae85,
  0x3c6ef372,
  0xa54ff53a,
  0x510e527f,
  0x9b05688c,
  0x1f83d9ab,
  0x5be0cd19,
];
const k = [
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];
List<int> leWords(List<int> words) =>
    Uint32List.fromList(words).buffer.asUint8List();

List<int> digestWords(List<int> digest) => leWords([
  for (var i = 0; i < digest.length; i += 4)
    (digest[i] << 24) |
        (digest[i + 1] << 16) |
        (digest[i + 2] << 8) |
        digest[i + 3],
]);

extension ShaOps on LirBlock {
  LirValue sum(List<LirValue> terms) => terms.reduce((a, b) => op(.add, a, b));
  LirValue eor(List<LirValue> terms) => terms.reduce((a, b) => op(.xor, a, b));
  LirValue mask(LirValue x) => op(.and, x, c(0xffffffff));
  LirValue ror(LirValue x, int n) =>
      op(.or, op(.shr, x, c(n)), op(.shl, x, c(32 - n)));
  LirValue xorRotate(LirValue x, List<int> ns) =>
      eor([for (final n in ns) ror(x, n)]);
}

final class _Digest() {
  final entry = LirBlock(shaSignature.parameters),
      chunks = LirBlock([ptr, ...List.filled(8, word)]);
  final read = LirBlock([word]),
      extend = LirBlock([word]),
      load = LirBlock(),
      expand = LirBlock();
  final start = LirBlock(),
      pre = LirBlock(),
      round = LirBlock([word, ...List.filled(8, word)]),
      step = LirBlock(),
      finish = LirBlock(),
      done = LirBlock();

  late final begin = entry.parameters[0],
      end = entry.parameters[1],
      w = entry.parameters[2],
      expected = entry.parameters[3];
  late final LirValue keys;
  late final block = chunks.parameters.first,
      h = chunks.parameters.skip(1).toList();
  late final state = round.parameters.skip(1).toList();

  LirFunction build() {
    keys = entry.add(SymbolAddress('.auto.shaK'));
    entry.go(chunks, [begin, for (final v in iv) entry.c(v)]);
    chunks.choose(chunks.add(Compare(.eq, block, end)), done, start);
    schedule();
    rounds();
    finish.go(chunks, [
      finish.plus(block, finish.c(64)),
      for (var z = 0; z < 8; z++) finish.mask(finish.sum([h[z], state[z]])),
    ]);
    final diff = [
      for (var z = 0; z < 8; z++)
        done.op(.xor, h[z], done.get(.u32, expected, z * 4)),
    ].reduce((a, b) => done.op(.or, a, b));
    done.end(Return(done.add(Compare(.eq, diff, done.c(0)))));
    return LirFunction(shaName, shaSignature, [
      entry,
      chunks,
      start,
      read,
      load,
      pre,
      extend,
      expand,
      round,
      step,
      finish,
      done,
    ]);
  }

  void schedule() {
    start.go(read, [start.c(0)]);
    final n = read.parameters.single;
    read.choose(read.add(Compare(.eq, n, read.c(64))), pre, load);
    final src = load.plus(block, n), dst = load.plus(w, n);
    final v = load.sum([
      for (var j = 0; j < 4; j++)
        load.op(.shl, load.get(.u8, src, j), load.c((3 - j) * 8)),
    ]);
    load.put(.i32, dst, v);
    load.go(read, [load.op(.add, n, load.c(4))]);
    pre.go(extend, [pre.c(64)]);
    final i = extend.parameters.single;
    // The round loop starts with the block's previous hash.
    extend.end(
      Branch(
        extend.add(Compare(.eq, i, extend.c(256))),
        LirEdge(round, [extend.c(0), ...h]),
        LirEdge(expand),
      ),
    );
    final at = expand.plus(w, i),
        a = expand.get(.u32, at, -60),
        b = expand.get(.u32, at, -8);
    LirValue small(LirValue x, int m, int n, int s) => expand.eor([
      expand.ror(x, m),
      expand.ror(x, n),
      expand.op(.shr, x, expand.c(s)),
    ]);
    expand.put(
      .i32,
      at,
      expand.sum([
        small(b, 17, 19, 10),
        expand.get(.u32, at, -28),
        small(a, 7, 18, 3),
        expand.get(.u32, at, -64),
      ]),
    );
    expand.go(extend, [expand.op(.add, i, expand.c(4))]);
  }

  void rounds() {
    final j = round.parameters.first;
    round.choose(round.add(Compare(.eq, j, round.c(256))), finish, step);
    final [aa, bb, cc, dd, ee, ff, gg, hh] = state;
    final choose = step.eor([
      gg,
      step.op(.and, ee, step.eor([ff, gg])),
    ]);
    final maj = step.eor([
      step.op(.and, aa, bb),
      step.op(.and, cc, step.eor([aa, bb])),
    ]);
    final t = step.sum([
      hh,
      step.xorRotate(ee, [6, 11, 25]),
      choose,
      step.get(.u32, step.plus(keys, j)),
      step.get(.u32, step.plus(w, j)),
    ]);
    step.go(round, [
      step.op(.add, j, step.c(4)),
      step.mask(
        step.sum([
          t,
          step.xorRotate(aa, [2, 13, 22]),
          maj,
        ]),
      ),
      aa,
      bb,
      cc,
      step.mask(step.sum([dd, t])),
      ee,
      ff,
      gg,
    ]);
  }
}

LirFunction sha() => _Digest().build();

/// The loader uses AT_HWCAP on ARM64 and CPUID leaf 7 on x64.
LirFunction selectDigest(Architecture architecture) {
  final entry = LirBlock(shaSignature.parameters);
  final hardware = LirBlock(), software = LirBlock();
  final supported = architecture == Architecture.arm64
      ? entry.op(
          .and,
          entry.add(Call(hwcap, hwcapSignature, [entry.c(16)])),
          entry.c(1 << 6),
        )
      : entry.add(Call(probeSha, probeSignature, []));
  entry.choose(
    entry.add(Compare(.ne, supported, entry.c(0))),
    hardware,
    software,
  );
  final [begin, end, _, expected] = entry.parameters;
  hardware.end(
    Return(
      hardware.add(
        Call(sha2, shaSignature, [
          begin,
          end,
          hardware.add(SymbolAddress('.auto.shaK')),
          expected,
        ]),
      ),
    ),
  );
  software.end(
    Return(software.add(Call(shaName, shaSignature, entry.parameters))),
  );
  return LirFunction(selectedDigest, shaSignature, [entry, hardware, software]);
}
