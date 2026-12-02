import 'package:dartc_compiler/lir.dart';

import 'kernel.dart';
import 'abi.dart';

const rawName = '.auto.readRaw';
final rawSig = LirSignature([], ptr);
const suffix = '/../dartc.resource';

final class _FileReader(final int bytes) {
  final start = LirBlock(),
      path = LirBlock(),
      resolve = LirBlock(),
      slash = LirBlock(),
      allocate = LirBlock(),
      join = LirBlock(),
      read = LirBlock(),
      fill = LirBlock(),
      exact = LirBlock(),
      eof = LirBlock(),
      success = LirBlock();
  final noFile = LirBlock(),
      noMem = LirBlock(),
      badLength = LirBlock(),
      close = LirBlock([ptr]),
      done = LirBlock([ptr]),
      bad = LirBlock();
  late final LirValue zero;
  late final LirValue stream, canonical;

  LirFunction build() {
    openResource();
    readExactly();
    noMem.call('free', [canonical]);
    noMem.go(bad);
    bad.go(done, [zero]);
    done.end(Return(done.parameters.single));
    return LirFunction(rawName, rawSig, [
      start,
      path,
      resolve,
      slash,
      allocate,
      join,
      read,
      fill,
      exact,
      eof,
      success,
      noMem,
      badLength,
      noFile,
      close,
      bad,
      done,
    ]);
  }

  void openResource() {
    final info = start.addressOf('.auto.dlInfo');
    zero = start.add(Convert(.intToPtr, start.c(0)));
    final found = start.call('dladdr', [start.addressOf(rawName), info]);
    start.choose(found, path, bad);
    canonical = path.call('malloc', [path.c(4096)]);
    path.choose(path.isNull(canonical), bad, resolve);
    final resolved = resolve.call('realpath', [
      resolve.get(.ptr, info),
      canonical,
    ]);
    resolve.choose(resolve.isNull(resolved), noMem, slash);
    final last = slash.call('strrchr', [canonical, slash.c(47)]);
    slash.choose(slash.isNull(last), noMem, allocate);
    final prefix = allocate.op(
          .sub,
          allocate.num(last),
          allocate.num(canonical),
        ),
        full = allocate.call('malloc', [
          allocate.op(.add, prefix, allocate.c(suffix.length + 1)),
        ]);
    allocate.choose(allocate.isNull(full), noMem, join);
    join.add(Call('memcpy', copySignature, [full, canonical, prefix]));
    join.add(
      Call('memcpy', copySignature, [
        join.plus(full, prefix),
        join.addressOf('.auto.rawSuffix'),
        join.c(suffix.length + 1),
      ]),
    );
    stream = join.call('fopen', [full, join.addressOf('.auto.fileMode')]);
    join.call('free', [full]);
    join.call('free', [canonical]);
    join.choose(join.isNull(stream), bad, read);
  }

  void readExactly() {
    final data = read.call('malloc', [read.c(bytes)]);
    read.choose(read.isNull(data), noFile, fill);
    final got = fill.call('fread', [data, fill.c(1), fill.c(bytes), stream]);
    fill.choose(fill.add(Compare(.eq, got, fill.c(bytes))), exact, badLength);
    final extra = exact.call('fgetc', [stream]);
    exact.choose(
      exact.add(
        Compare(
          .eq,
          exact.op(.and, extra, exact.c(0xffffffff)),
          exact.c(0xffffffff),
        ),
      ),
      eof,
      badLength,
    );
    eof.choose(eof.call('ferror', [stream]), badLength, success);
    success.go(close, [data]);
    noFile.go(close, [zero]);
    badLength.call('free', [data]);
    badLength.go(close, [zero]);
    close.call('fclose', [stream]);
    close.go(done, close.parameters);
  }
}

LirFunction readPool(int bytes) => _FileReader(bytes).build();
