import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'kernel.dart';
import 'linux_lzma.dart';
import 'page_format.dart';
import 'page_restore.dart';

const _state = '.page.linux.state';
const _handler = '.page.linux.fault',
    _copy = '.page.copy',
    _move = '.page.move';
const _lockOffset = 32, _loadedOffset = 36;
const _action = 48, _previous = 200, _scratch = 352;
const linuxPageInstall = '.page.install';
final linuxPageInstallSignature = LirSignature([ptr, ptr, ptr, ptr], word);
final _handlerSig = LirSignature([word, ptr, ptr]);
final _calls = {
  'sigaction': LirSignature([word, ptr, ptr], word),
  'sigfillset': LirSignature([ptr], word),
  'getpagesize': LirSignature([], word),
  'mprotect': LirSignature([ptr, word, word], word),
  'mremap': LirSignature([ptr, word, word, word, ptr], ptr),
  'memcpy': copySignature,
  'syscall': LirSignature([word, ptr, word, word, ptr, ptr, word], word),
  'raise': LirSignature([word], word),
  '_exit': LirSignature([word]),
};

/// Linux restores the cold group on the first access to any of its pages.
/// An existing signal disposition or a larger system page uses eager restore.
LirModule linuxPageLoader(Target target) {
  final codec = linuxLzma();
  return LirModule(
    functions: [
      ...codec.functions,
      _Installation(target).build(),
      _seal(),
      _fault(target),
      _publish(_move),
      _publish(_copy),
    ],
    externals: [
      ...codec.externals,
      LirExternal(restorePageGroup, pageRestoreSignature),
      LirExternal(protectPageGroups, pageGapSignature),
      for (final e in _calls.entries) LirExternal(e.key, e.value),
    ],
    data: [
      ...codec.data,
      LirData(_state, List.filled(_scratch + 128, 0), writable: true),
    ],
  );
}

extension on LirBlock {
  LirValue symbol(String name) => add(SymbolAddress(name));
  LirValue get state => symbol(_state);
  LirValue at(LirValue p, int n) => plus(p, c(n));
  LirValue get nil => add(Convert(.intToPtr, c(0)));
  LirValue invoke(String name, List<LirValue> arguments) =>
      add(Call(name, _calls[name]!, arguments));
  LirValue restore(int group, String publish) {
    final s = state;
    return add(
      Call(restorePageGroup, pageRestoreSignature, [
        c(group),
        get(.ptr, s),
        get(.ptr, s, 16),
        get(.ptr, s, 24),
        symbol(publish),
        at(s, _scratch),
      ]),
    );
  }

  LirValue lock(Target target, {required bool unlock}) => invoke('syscall', [
    c(target.architecture == Architecture.x64 ? 202 : 98),
    at(state, _lockOffset),
    c(unlock ? 135 : 134),
    c(0),
    nil,
    nil,
    c(0),
  ]);

  void revertSignal() =>
      invoke('sigaction', [c(11), at(state, _previous), nil]);
}

LirFunction _publish(String name) {
  final b = LirBlock(pagePublishSignature.parameters);
  final [dst, src, size] = b.parameters;
  if (name == _copy) {
    b.invoke('memcpy', [dst, src, size]);
    b.end(Return(b.c(1)));
  } else {
    // A fixed mremap publishes a fully patched read-only anonymous page.
    final moved = b.invoke('mremap', [src, size, size, b.c(3), dst]);
    b.end(Return(b.add(Compare(.eq, b.num(moved), b.num(dst)))));
  }
  return LirFunction(name, pagePublishSignature, [b]);
}

final _sealSig = LirSignature([ptr, ptr, word], word);

/// The alignment gap after the last immutable byte belongs to the loader.
/// The first system page may also hold private loader state.
LirFunction _seal() {
  final b = LirBlock(_sealSig.parameters);
  final [base, end, page] = b.parameters;
  final offset = b.op(.sub, page, b.c(1)), mask = b.op(.sub, b.c(0), page);
  LirValue boundary(LirValue p) =>
      b.op(.and, b.op(.add, b.num(p), offset), mask);
  final first = boundary(base), last = boundary(end);
  final ok = b.invoke('mprotect', [
    b.add(Convert(.intToPtr, first)),
    b.op(.sub, last, first),
    b.c(1),
  ]);
  b.end(Return(b.add(Compare(.eq, ok, b.c(0)))));
  return LirFunction('.page.seal', _sealSig, [b]);
}

final class _Installation(final Target target) {
  final b = LirBlock(linuxPageInstallSignature.parameters);
  final hot = LirBlock(),
      probe = LirBlock(),
      check = LirBlock(),
      query = LirBlock();
  final old = LirBlock(), lock = LirBlock(), install = LirBlock();
  final protect = LirBlock(), publish = LirBlock(), unlock = LirBlock([word]);
  final eager = LirBlock(), seal = LirBlock();
  final eagerUnlock = LirBlock(), fail = LirBlock(), done = LirBlock();
  late final base = b.parameters[0], end = b.parameters[1];
  late final state = b.state;
  late final length = b.op(
    .and,
    b.op(.sub, b.num(end), b.num(base)),
    b.c(-packedPageBytes),
  );
  late final page = probe.invoke('getpagesize', []);

  LirFunction build() {
    b.add(Call(findLinuxLzma, findLinuxLzmaSignature, []));
    b.put(.ptr, state, base);
    b.put(.ptr, state, b.plus(base, length), 8);
    b.put(.ptr, state, b.parameters[2], 16);
    b.put(.ptr, state, b.parameters[3], 24);
    b.choose(b.restore(2, _copy), hot, fail);
    hot.choose(hot.restore(0, _copy), probe, fail);
    probe.choose(
      probe.add(Compare(.ule, page, probe.c(packedPageBytes))),
      check,
      eager,
    );
    final mask = check.op(.sub, page, check.c(1));
    check.choose(check.op(.and, check.num(base), mask), eager, query);
    query.choose(
      query.invoke('sigaction', [
        query.c(11),
        query.nil,
        query.at(state, _previous),
      ]),
      eager,
      old,
    );
    old.choose(old.get(.i64, state, _previous), eager, lock);
    installHandler();
    eager.choose(eager.restore(1, _copy), seal, fail);
    seal.end(Return(seal.add(Call('.page.seal', _sealSig, [base, end, page]))));
    fail.end(Return(fail.c(0)));
    return LirFunction(linuxPageInstall, linuxPageInstallSignature, [
      b,
      hot,
      probe,
      check,
      query,
      old,
      lock,
      install,
      protect,
      publish,
      unlock,
      eagerUnlock,
      eager,
      seal,
      done,
      fail,
    ]);
  }

  void installHandler() {
    // Until startup pages are in place, first readers wait on the same kernel
    // lock as readers of the cold group. No allocator or isolate is running.
    lock.choose(lock.lock(target, unlock: false), eager, install);
    final action = install.at(state, _action);
    install.put(.ptr, action, install.symbol(_handler));
    install.put(.i32, action, install.c(4), 136); // glibc SA_SIGINFO.
    install.invoke('sigfillset', [install.at(action, 8)]);
    install.choose(
      install.invoke('sigaction', [install.c(11), action, install.nil]),
      eagerUnlock,
      protect,
    );
    eagerUnlock.choose(eagerUnlock.lock(target, unlock: true), fail, eager);
    final tail = protect.add(
      Call('.page.seal', _sealSig, [protect.plus(base, length), end, page]),
    );
    protect.end(
      Branch(tail, LirEdge(publish), LirEdge(unlock, [protect.c(0)])),
    );
    final groups = publish.at(b.parameters[3], pageMapOffset);
    final count = publish.op(.shr, length, publish.c(packedPageShift));
    publish.go(unlock, [
      publish.add(
        Call(protectPageGroups, pageGapSignature, [base, groups, count]),
      ),
    ]);
    unlock.choose(unlock.lock(target, unlock: true), fail, done);
    done.end(Return(unlock.parameters.single));
  }
}

LirFunction _fault(Target target) {
  final b = LirBlock(_handlerSig.parameters),
      address = LirBlock(),
      region = LirBlock(),
      group = LirBlock(),
      lock = LirBlock(),
      acquired = LirBlock(),
      load = LirBlock(),
      finish = LirBlock(),
      release = LirBlock(),
      forward = LirBlock(),
      signal = LirBlock(),
      done = LirBlock(),
      fail = LirBlock();
  final [number, info, _] = b.parameters;
  final state = b.state;
  final code = b.get(.i32, info, 8);
  // Linux hosts report an inaccessible reserved page as MAPERR or ACCERR.
  // User-sent signals retain their original disposition and never unpack data.
  final memoryFault = b.add(Compare(.ule, b.op(.sub, code, b.c(1)), b.c(1)));
  b.choose(memoryFault, address, forward);
  final value = address.get(.i64, info, 16), base = address.get(.i64, state);
  address.choose(address.add(Compare(.uge, value, base)), region, forward);
  region.choose(
    region.add(Compare(.ult, value, region.get(.i64, state, 8))),
    group,
    forward,
  );
  final index = group.op(
    .shr,
    group.op(.sub, value, base),
    group.c(packedPageShift),
  );
  final table = group.get(.ptr, state, 24);
  final which = group.add(
    Load(
      .u16,
      table,
      offset: pageMapOffset,
      index: group.op(.shl, index, group.c(1)),
    ),
  );
  group.choose(group.add(Compare(.eq, which, group.c(1))), lock, forward);
  lock.choose(lock.lock(target, unlock: false), fail, acquired);
  acquired.choose(acquired.get(.i32, state, _loadedOffset), release, load);
  load.choose(load.restore(1, _move), finish, fail);
  finish.put(.i32, state, finish.c(1), _loadedOffset);
  finish.revertSignal();
  finish.go(release);
  release.choose(release.lock(target, unlock: true), fail, done);
  // Returning to the original fault preserves the kernel's address and code.
  // User-generated signals do not recur on return, so raise them once more.
  forward.revertSignal();
  forward.choose(forward.add(Compare(.le, code, forward.c(0))), signal, done);
  signal.invoke('raise', [number]);
  signal.go(done);
  done.end(Return());
  fail.invoke('_exit', [fail.c(70)]);
  fail.end(Unreachable());
  return LirFunction(_handler, _handlerSig, [
    b,
    address,
    region,
    group,
    lock,
    acquired,
    load,
    finish,
    release,
    forward,
    signal,
    done,
    fail,
  ]);
}
