import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'kernel.dart';
import 'page_format.dart';
import 'page_restore.dart';

const pageInstallName = '.page.install', _state = '.page.state';
final pageInstallSignature = LirSignature([ptr, ptr, ptr, ptr], word);
final _signal = LirSignature([word, ptr, ptr]);
final _calls = <String, LirSignature>{
  'memcpy': copySignature,
  'mprotect': LirSignature([ptr, word, word], word),
  'getpagesize': LirSignature([], word),
  'mach_task_self': LirSignature([], word),
  'mach_vm_remap': LirSignature([
    word,
    ptr,
    word,
    word,
    word,
    word,
    ptr,
    word,
    ptr,
    ptr,
    word,
  ], word),
  'sigaction': LirSignature([word, ptr, ptr], word),
  'raise': LirSignature([word], word),
  'os_unfair_lock_lock': LirSignature([ptr]),
  'os_unfair_lock_unlock': LirSignature([ptr]),
  '_exit': LirSignature([word]),
};

/// Pages zero and two in the wire are the startup and mutable groups. Any
/// reference into group one can activate it after program startup.
LirModule macosPageLoader(Target target) => LirModule(
  functions: [
    _start(),
    _prepare(),
    _disposition(),
    _fault(),
    _remap(),
    _copy(),
  ],
  externals: [
    for (final e in _calls.entries) LirExternal(e.key, e.value),
    LirExternal(restorePageGroup, pageRestoreSignature),
    LirExternal(protectPageGroups, pageGapSignature),
  ],
  data: [LirData(_state, List.filled(256, 0), writable: true)],
);

extension on LirBlock {
  LirValue abs(String s) => add(SymbolAddress(s));
  LirValue off(LirValue p, int n) => plus(p, c(n));
  LirValue math(IntOp t, LirValue a, int n) => op(t, a, c(n));
  LirValue callC(String name, List<LirValue> args) =>
      add(Call(name, _calls[name]!, args));
  LirValue equals(LirValue a, int n) => add(Compare(.eq, a, c(n)));
  LirValue zero() => add(Convert(.intToPtr, c(0)));
  LirValue restore(int group, String publish) {
    final state = abs(_state);
    return add(
      Call(restorePageGroup, pageRestoreSignature, [
        c(group),
        get(.ptr, state, 8),
        get(.ptr, state, 24),
        get(.ptr, state, 32),
        abs(publish),
        off(state, 128),
      ]),
    );
  }
}

final _plain = LirSignature([], word);
LirFunction _start() {
  final e = LirBlock(pageInstallSignature.parameters),
      warm = LirBlock(),
      write = LirBlock(),
      setup = LirBlock(),
      bad = LirBlock();
  final [base, end, text, wire] = e.parameters;
  final state = e.abs(_state);
  e.put(.ptr, state, base, 8);
  e.put(.ptr, state, end, 16);
  e.put(.ptr, state, text, 24);
  e.put(.ptr, state, wire, 32);
  e.choose(e.equals(e.get(.u32, wire), packedPageMagic), warm, bad);
  warm.choose(warm.restore(0, '.page.copy'), write, bad);
  write.choose(write.restore(2, '.page.copy'), setup, bad);
  setup.end(Return(setup.add(Call('.page.prepare', _plain, []))));
  bad.end(Return(bad.c(0)));
  return LirFunction(pageInstallName, pageInstallSignature, [
    e,
    warm,
    write,
    setup,
    bad,
  ]);
}

LirFunction _prepare() {
  final e = LirBlock(),
      previous = LirBlock(),
      check = LirBlock(),
      install = LirBlock(),
      install2 = LirBlock(),
      gaps = LirBlock(),
      eager = LirBlock(),
      protect = LirBlock(),
      bad = LirBlock();
  final state = e.abs(_state),
      base = e.get(.ptr, state, 8),
      end = e.get(.ptr, state, 16),
      wire = e.get(.ptr, state, 32);
  final pg = e.callC('getpagesize', []),
      span = e.op(.sub, e.num(end), e.num(base));
  final aligned = e.op(.and, e.num(base), e.math(.sub, pg, 1));
  final fits = e.op(.or, aligned, e.op(.and, e.c(16384), e.math(.sub, pg, 1)));
  e.choose(fits, eager, previous);
  _setDispositions(state, previous, check, install, install2, gaps, eager, bad);
  final ids = gaps.off(wire, pageMapOffset);
  gaps.end(
    Return(
      gaps.add(
        Call(protectPageGroups, pageGapSignature, [
          base,
          ids,
          gaps.math(.shr, span, 14),
        ]),
      ),
    ),
  );
  eager.choose(eager.restore(1, '.page.copy'), protect, bad);
  // A larger host page can contain bytes from several logical groups.
  final from = protect.op(
    .and,
    protect.op(.add, protect.num(base), protect.math(.sub, pg, 1)),
    protect.op(.sub, protect.c(0), pg),
  );
  final until = protect.op(
    .and,
    protect.num(end),
    protect.op(.sub, protect.c(0), pg),
  );
  protect.end(
    Return(
      protect.equals(
        protect.callC('mprotect', [
          protect.add(Convert(.intToPtr, from)),
          protect.op(.sub, until, from),
          protect.c(1),
        ]),
        0,
      ),
    ),
  );
  bad.end(Return(bad.c(0)));
  return LirFunction('.page.prepare', _plain, [
    e,
    previous,
    check,
    install,
    install2,
    gaps,
    eager,
    protect,
    bad,
  ]);
}

void _setDispositions(
  LirValue state,
  LirBlock previous,
  LirBlock check,
  LirBlock install,
  LirBlock install2,
  LirBlock gaps,
  LirBlock eager,
  LirBlock bad,
) {
  final a = previous.callC('sigaction', [
    previous.c(10),
    previous.zero(),
    previous.off(state, 80),
  ]);
  final b = previous.callC('sigaction', [
    previous.c(11),
    previous.zero(),
    previous.off(state, 96),
  ]);
  previous.choose(previous.op(.or, a, b), eager, check);
  check.choose(
    check.op(.or, check.get(.i64, state, 80), check.get(.i64, state, 96)),
    eager,
    install,
  );
  install.put(.ptr, state, install.abs('.page.fault'), 64);
  install.put(.i32, state, install.c(64), 76);
  install.choose(
    install.callC('sigaction', [
      install.c(10),
      install.off(state, 64),
      install.zero(),
    ]),
    bad,
    install2,
  );
  install2.choose(
    install2.callC('sigaction', [
      install2.c(11),
      install2.off(state, 64),
      install2.zero(),
    ]),
    bad,
    gaps,
  );
}

LirFunction _fault() {
  final e = LirBlock(_signal.parameters),
      inside = LirBlock(),
      read = LirBlock(),
      acquire = LirBlock(),
      decode = LirBlock(),
      retire = LirBlock(),
      unlock = LirBlock(),
      fatal = LirBlock(),
      signal = LirBlock();
  final [number, why, context] = e.parameters;
  final state = e.abs(_state),
      base = e.get(.ptr, state, 8),
      address = e.get(.ptr, why, 24);
  final offset = e.op(.sub, e.num(address), e.num(base)),
      span = e.op(.sub, e.num(e.get(.ptr, state, 16)), e.num(base));
  e.choose(
    e.add(Compare(.ult, offset, e.math(.and, span, -16384))),
    inside,
    signal,
  );
  final esr = inside.get(.u32, inside.get(.ptr, context, 48), 8);
  // Only an instruction's read of a packed page belongs to this handler.
  inside.choose(
    inside.op(
      .or,
      inside.math(.and, esr, 64),
      inside.op(.xor, inside.math(.shr, esr, 26), inside.c(0x24)),
    ),
    signal,
    read,
  );
  final wire = read.get(.ptr, state, 32), map = read.off(wire, pageMapOffset);
  final group = read.add(
    Load(.u16, map, index: read.math(.shl, read.math(.shr, offset, 14), 1)),
  );
  read.choose(read.equals(group, 1), acquire, signal);
  acquire.callC('os_unfair_lock_lock', [state]);
  acquire.choose(acquire.get(.u32, state, 4), unlock, decode);
  final restored = decode.restore(1, '.page.remap');
  decode.put(.i32, state, restored, 4);
  decode.choose(restored, retire, fatal);
  retire.add(Call('.page.reset', _plain, []));
  retire.go(unlock);
  unlock.callC('os_unfair_lock_unlock', [state]);
  unlock.end(Return());
  fatal.callC('_exit', [fatal.c(125)]);
  fatal.end(Return());
  // Both prior handlers were SIG_DFL. Requeue a user-raised signal as well.
  signal.callC('sigaction', [
    number,
    signal.plus(
      state,
      signal.op(
        .add,
        signal.c(80),
        signal.math(.shl, signal.math(.sub, number, 10), 4),
      ),
    ),
    signal.zero(),
  ]);
  signal.callC('raise', [number]);
  signal.end(Return());
  return LirFunction('.page.fault', _signal, [
    e,
    inside,
    read,
    acquire,
    decode,
    retire,
    unlock,
    fatal,
    signal,
  ]);
}

LirFunction _disposition() {
  final b = LirBlock();
  final state = b.abs(_state);
  final bus = b.callC('sigaction', [b.c(10), b.off(state, 80), b.zero()]);
  final segv = b.callC('sigaction', [b.c(11), b.off(state, 96), b.zero()]);
  b.end(Return(b.equals(b.op(.or, bus, segv), 0)));
  return LirFunction('.page.reset', _plain, [b]);
}

LirFunction _remap() {
  final b = LirBlock(pagePublishSignature.parameters);
  final [dst, src, n] = b.parameters;
  final state = b.abs(_state);
  b.put(.ptr, state, dst, 40);
  final task = b.callC('mach_task_self', []);
  final published = b.callC('mach_vm_remap', [
    task,
    b.off(state, 40),
    n,
    b.c(0),
    b.c(0x4000),
    task,
    src,
    b.c(0),
    b.off(state, 48),
    b.off(state, 52),
    b.c(1),
  ]);
  b.end(Return(b.equals(published, 0)));
  return LirFunction('.page.remap', pagePublishSignature, [b]);
}

LirFunction _copy() {
  final b = LirBlock(pagePublishSignature.parameters);
  b.callC('memcpy', b.parameters);
  b.end(Return(b.c(1)));
  return LirFunction('.page.copy', pagePublishSignature, [b]);
}
