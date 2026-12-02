import 'dart:math';

import 'package:dartc_compiler/lir.dart';

import 'kernel.dart';
import 'abi.dart';
import 'raw_pool.dart';
import 'sha.dart';

/// LZMA2 probability tables or one (pointer, size) entry per resource record.
int workspaceBytes(int records) => max(14704, 8 + 16 * records);

const unpackName = '.auto.unpack', installName = '.auto.install';
final unpackSig = LirSignature([ptr, word, ptr, word, ptr], word),
    installSig = LirSignature([ptr, ptr], ptr);
LirFunction unpack(
  LirFunction decoder,
  int rawWire,
  int packed,
  int packedWire,
  String digest,
) {
  final a = LirBlock(unpackSig.parameters),
      query = LirBlock(),
      sizeCheck = LirBlock(),
      request = LirBlock(),
      hash = LirBlock(),
      dec = LirBlock(),
      fail = LirBlock();
  final [input, n, output, size, scratch] = a.parameters;
  a.choose(a.add(Compare(.eq, n, a.c(packedWire))), request, fail);
  request.choose(request.isNull(output), query, sizeCheck);
  query.end(Return(query.c(rawWire)));
  sizeCheck.choose(
    sizeCheck.add(Compare(.eq, size, sizeCheck.c(rawWire))),
    hash,
    fail,
  );
  final sum = hash.add(
    Call(digest, shaSignature, [
      input,
      hash.plus(input, n),
      scratch,
      hash.addressOf('.auto.packedDigest'),
    ]),
  );
  hash.choose(sum, dec, fail);
  final begin = dec.plus(input, dec.c(16));
  final result = dec.add(
    Call(decoder.name, decoder.signature, [
      for (final address in [
        begin,
        dec.plus(begin, dec.c(packed)),
        output,
        dec.plus(output, size),
        scratch,
      ])
        dec.num(address),
    ]),
  );
  dec.end(Return(result));
  fail.end(Return(fail.c(0)));
  return LirFunction(unpackName, unpackSig, [
    a,
    request,
    query,
    sizeCheck,
    hash,
    dec,
    fail,
  ]);
}

LirFunction install(int poolBytes, int refBytes, int refsOffset) {
  final a = LirBlock(installSig.parameters), ok = LirBlock(), bad = LirBlock();
  final [wire, scratch] = a.parameters;
  final pool = a.plus(wire, a.c(16)), refs = a.plus(pool, a.c(refsOffset));
  a.add(
    Call(hydrator, hydrateSignature, [
      pool,
      a.plus(pool, a.c(poolBytes)),
      refs,
      a.plus(refs, a.c(refBytes)),
      a.addressOf(addresses),
      scratch,
    ]),
  );
  final page = a.call('getpagesize', []), mask = a.op(.sub, a.c(0), page);
  final first = a.op(.and, a.num(a.addressOf(roStart)), mask),
      last = a.op(
        .and,
        a.op(.add, a.num(a.addressOf(roEnd)), a.op(.sub, page, a.c(1))),
        mask,
      );
  final failure = a.call('mprotect', [
    a.add(Convert(.intToPtr, first)),
    a.op(.sub, last, first),
    a.c(1),
  ]);
  a.choose(failure, bad, ok);
  bad.end(Return(bad.addressOf('.auto.protect')));
  ok.end(Return(ok.add(Convert(.intToPtr, ok.c(0)))));
  return LirFunction(installName, installSig, [a, ok, bad]);
}

/// Initializes a raw distribution library on the first call of its exported ABI.
LirFunction start(String name, int rawWire, int packedWire, int workSize) {
  final file = LirBlock(),
      buffers = LirBlock(),
      decode = LirBlock(),
      decoded = LirBlock(),
      badData = LirBlock();
  final releaseBuffer = LirBlock([ptr]),
      releaseFile = LirBlock([ptr]),
      done = LirBlock([ptr]);
  final compressed = file.add(Call(rawName, rawSig, []));
  file.end(
    Branch(
      file.isNull(compressed),
      LirEdge(done, [file.addressOf('.auto.missing')]),
      LirEdge(buffers),
    ),
  );
  final both = buffers.call('malloc', [buffers.c(workSize + rawWire)]);
  buffers.end(
    Branch(
      buffers.isNull(both),
      LirEdge(releaseFile, [buffers.addressOf('.auto.alloc')]),
      LirEdge(decode),
    ),
  );
  final dest = decode.plus(both, decode.c(workSize));
  final ok = decode.add(
    Call(unpackName, unpackSig, [
      compressed,
      decode.c(packedWire),
      dest,
      decode.c(rawWire),
      both,
    ]),
  );
  decode.choose(ok, decoded, badData);
  decoded.go(releaseBuffer, [
    decoded.add(Call(installName, installSig, [dest, both])),
  ]);
  badData.go(releaseBuffer, [badData.addressOf('.auto.version')]);
  releaseBuffer.call('free', [both]);
  releaseBuffer.go(releaseFile, releaseBuffer.parameters);
  releaseFile.call('free', [compressed]);
  releaseFile.go(done, releaseFile.parameters);
  done.put(.ptr, done.addressOf('.auto.error'), done.parameters.single);
  done.end(Return());
  return LirFunction(name, LirSignature([]), [
    file,
    buffers,
    decode,
    decoded,
    badData,
    releaseBuffer,
    releaseFile,
    done,
  ]);
}
