import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'kernel.dart';
import 'page_format.dart';

const restorePageGroup = '.page.restore', protectPageGroups = '.page.gaps';
final pageGapSignature = LirSignature([ptr, ptr, word], word);
final pageRestoreSignature = LirSignature([
  word,
  ptr,
  ptr,
  ptr,
  ptr,
  ptr,
], word);
final pagePublishSignature = LirSignature([ptr, ptr, word], word);
final _decode = LirSignature(List.filled(5, word), word);
final _map = LirSignature([ptr, word, word, word, word, word], ptr);
final _unmap = LirSignature([ptr, word], word);
final _protect = LirSignature([ptr, word, word], word);
final _apple = LirSignature([ptr, word, ptr, word, ptr, word], word);

/// Resolves the memory before invoking publish on any page in the group.
///
/// The OS owns the destination, the wire, and 128 aligned scratch bytes. Each
/// successful callback returns one. It may move the source page into place.
LirModule pageRestoration(Target target, {bool nativeLzma = false}) =>
    LirModule(
      functions: [
        _restore(target, nativeLzma),
        _installPages(),
        _protectGaps(),
      ],
      externals: [
        LirExternal('mmap', _map),
        LirExternal('munmap', _unmap),
        LirExternal('mprotect', _protect),
        if (nativeLzma) LirExternal('compression_decode_buffer', _apple),
        for (final n in [
          if (!nativeLzma) '.page.lz4',
          if (!nativeLzma) '.page.lzma',
          '.page.expand',
        ])
          LirExternal(n, _decode),
      ],
    );

extension on LirBlock {
  LirValue value(IntOp op, LirValue v, int k) => this.op(op, v, c(k));
  LirValue memory(Target target, LirValue bytes) => add(
    Call('mmap', _map, [
      add(Convert(.intToPtr, c(0))),
      bytes,
      c(3),
      c(target.system == OperatingSystem.macos ? 0x1002 : 0x22),
      c(-1),
      c(0),
    ]),
  );
  LirValue mapFailed(LirValue p) => add(Compare(.eq, this.num(p), c(-1)));
  void release(LirValue p, LirValue bytes) =>
      add(Call('munmap', _unmap, [p, bytes]));
  LirValue expandPages(
    LirValue source,
    LirValue length,
    LirValue dest,
    LirValue capacity,
    LirValue scratch,
  ) => add(
    Call('.page.expand', _decode, [
      num(source),
      num(plus(source, length)),
      num(dest),
      num(plus(dest, capacity)),
      num(scratch),
    ]),
  );
}

final _install = LirSignature([ptr, ptr, ptr, ptr, word], word);
LirFunction _installPages() {
  final e = LirBlock(_install.parameters),
      loop = LirBlock([word]),
      page = LirBlock(),
      scan = LirBlock([word]),
      compare = LirBlock(),
      next = LirBlock(),
      run = LirBlock(),
      bad = LirBlock(),
      done = LirBlock();
  final [base, wire, raw, publish, count] = e.parameters;
  e.go(loop, [e.c(0)]);
  final i = loop.parameters.single;
  loop.choose(loop.add(Compare(.ult, i, count)), page, done);
  final id = page.add(
    Load(.u16, wire, offset: 4, index: page.value(.shl, i, 1)),
  );
  page.go(scan, [page.value(.add, i, 1)]);
  final end = scan.parameters.single;
  final pages = scan.op(.sub, end, i);
  scan.choose(scan.add(Compare(.ult, end, count)), compare, run);
  final following = compare.add(
    Load(.u16, wire, offset: 4, index: compare.value(.shl, end, 1)),
  );
  compare.choose(
    compare.add(Compare(.eq, following, compare.op(.add, id, pages))),
    next,
    run,
  );
  next.go(scan, [next.value(.add, end, 1)]);
  final dst = run.plus(base, run.value(.shl, id, 14));
  final src = run.plus(raw, run.value(.shl, i, 14));
  final size = run.value(.shl, pages, 14);
  final ok = run.add(
    CallIndirect(publish, pagePublishSignature, [dst, src, size]),
  );
  run.end(Branch(ok, LirEdge(loop, [end]), LirEdge(bad)));
  bad.end(Return(bad.c(0)));
  done.end(Return(done.c(1)));
  return LirFunction('.page.installPages', _install, [
    e,
    loop,
    page,
    scan,
    compare,
    next,
    run,
    bad,
    done,
  ]);
}

LirFunction _restore(Target target, bool nativeLzma) {
  final e = LirBlock(pageRestoreSignature.parameters),
      allocated = LirBlock(),
      nonempty = LirBlock(),
      empty = LirBlock(),
      expand = LirBlock(),
      seal = LirBlock(),
      publish = LirBlock();
  final cleanFlat = LirBlock([word]),
      clean = LirBlock([word]),
      flatFailed = LirBlock(),
      failed = LirBlock(),
      mappingFailed = LirBlock();
  final [group, base, text, wire, callback, scratch] = e.parameters;
  final stream = _decodePayload(
    e,
    target,
    nativeLzma,
    group,
    wire,
    mapped: allocated,
    fail: failed,
    noMemory: mappingFailed,
  );
  final (:decoded, :bytes, :length, :blocks) = stream;
  final count = allocated.get(.u32, decoded);
  allocated.choose(count, nonempty, empty);
  empty.go(clean, [empty.c(1)]);
  final flatBytes = nonempty.value(.shl, count, packedPageShift),
      flat = nonempty.memory(target, flatBytes);
  nonempty.choose(nonempty.mapFailed(flat), failed, expand);
  expand.put(.ptr, scratch, text);
  expand.put(.ptr, scratch, base, 8);
  expand.choose(
    expand.expandPages(decoded, length, flat, flatBytes, scratch),
    seal,
    flatFailed,
  );
  seal.choose(
    seal.add(Call('mprotect', _protect, [flat, flatBytes, seal.c(1)])),
    flatFailed,
    publish,
  );
  publish.go(cleanFlat, [
    publish.add(
      Call('.page.installPages', _install, [
        base,
        decoded,
        flat,
        callback,
        count,
      ]),
    ),
  ]);
  flatFailed.go(cleanFlat, [flatFailed.c(0)]);
  cleanFlat.release(flat, flatBytes);
  cleanFlat.go(clean, cleanFlat.parameters);
  failed.go(clean, [failed.c(0)]);
  clean.release(decoded, bytes);
  clean.end(Return(clean.parameters.single));
  mappingFailed.end(Return(mappingFailed.c(0)));
  return LirFunction(restorePageGroup, pageRestoreSignature, [
    e,
    ...blocks,
    allocated,
    nonempty,
    empty,
    expand,
    seal,
    publish,
    cleanFlat,
    clean,
    flatFailed,
    failed,
    mappingFailed,
  ]);
}

({LirValue decoded, LirValue bytes, LirValue length, List<LirBlock> blocks})
_decodePayload(
  LirBlock e,
  Target target,
  bool nativeLzma,
  LirValue group,
  LirValue wire, {
  required LirBlock mapped,
  required LirBlock fail,
  required LirBlock noMemory,
}) {
  final choose = LirBlock(), fast = LirBlock(), slow = LirBlock();
  final record = e.plus(
    wire,
    e.value(
      .add,
      e.value(.mul, group, pageGroupRecordBytes),
      pageDirectoryOffset,
    ),
  );
  final n = e.get(.u32, record, 8), length = e.value(.and, n, 0x3fffffff);
  final sourceOffset = e.op(.add, e.c(pageMapOffset), e.get(.u32, wire, 16));
  final src = e.plus(wire, e.op(.add, sourceOffset, e.get(.u32, record)));
  final srcEnd = e.plus(src, e.get(.u32, record, 4));
  final relativeWork = e.value(.and, e.value(.add, length, 63), -64),
      bytes = e.value(.add, relativeWork, 14704);
  final decoded = e.memory(target, bytes);
  e.choose(e.mapFailed(decoded), noMemory, choose);
  final args = [
    choose.num(src),
    choose.num(srcEnd),
    choose.num(decoded),
    choose.num(choose.plus(decoded, length)),
    choose.num(choose.plus(decoded, relativeWork)),
  ];
  choose.choose(choose.value(.and, n, 1 << 30), fast, slow);
  LirValue decodedWith(LirBlock block, String decoder, int algorithm) {
    if (!nativeLzma) return block.add(Call(decoder, _decode, args));
    final count = block.add(
      Call('compression_decode_buffer', _apple, [
        decoded,
        length,
        src,
        block.op(.sub, block.num(srcEnd), block.num(src)),
        block.add(Convert(.intToPtr, block.c(0))),
        block.c(algorithm),
      ]),
    );
    return block.add(Compare(.eq, count, length));
  }

  fast.choose(decodedWith(fast, '.page.lz4', 0x101), mapped, fail);
  slow.choose(decodedWith(slow, '.page.lzma', 0x306), mapped, fail);
  return (
    decoded: decoded,
    bytes: bytes,
    length: length,
    blocks: [choose, fast, slow],
  );
}

LirFunction _protectGaps() {
  final e = LirBlock(pageGapSignature.parameters),
      outer = LirBlock([word]),
      entry = LirBlock(),
      inner = LirBlock([word]),
      kind = LirBlock(),
      grow = LirBlock(),
      protect = LirBlock(),
      bad = LirBlock(),
      done = LirBlock();
  final [base, groups, count] = e.parameters;
  e.go(outer, [e.c(0)]);
  final first = outer.parameters.single;
  outer.choose(outer.add(Compare(.ult, first, count)), entry, done);
  final type = entry.add(
    Load(.u16, groups, index: entry.value(.shl, first, 1)),
  );
  entry.go(inner, [entry.value(.add, first, 1)]);
  final i = inner.parameters.single;
  inner.choose(inner.add(Compare(.ult, i, count)), kind, protect);
  final next = kind.add(Load(.u16, groups, index: kind.value(.shl, i, 1)));
  kind.choose(kind.add(Compare(.eq, next, type)), grow, protect);
  grow.go(inner, [grow.value(.add, i, 1)]);
  final address = protect.plus(base, protect.value(.shl, first, 14)),
      n = protect.value(.shl, protect.op(.sub, i, first), 14);
  final result = protect.add(
    Call('mprotect', _protect, [
      address,
      n,
      protect.add(Compare(.eq, type, protect.c(0))),
    ]),
  );
  protect.end(Branch(result, LirEdge(bad), LirEdge(outer, [i])));
  bad.end(Return(bad.c(0)));
  done.end(Return(done.c(1)));
  return LirFunction(protectPageGroups, pageGapSignature, [
    e,
    outer,
    entry,
    inner,
    kind,
    grow,
    protect,
    done,
    bad,
  ]);
}
