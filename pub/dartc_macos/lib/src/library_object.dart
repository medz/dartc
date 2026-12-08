part of '../dartc_macos.dart';

const _exportMutex = 'dartc.export.mutex';
const _lock = (library: 'libSystem', name: 'pthread_mutex_lock');
const _unlock = (library: 'libSystem', name: 'pthread_mutex_unlock');

/// Darwin arm64 PTHREAD_RECURSIVE_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosRecursiveMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba2, .little);

/// C entries for a fully owned object, or for integers emitted alongside the
/// full runtime. Internal Dart calls always name the unadapted function.
final class IntegerEntries(
  final Map<Declaration, String> exports,
  final Map<Declaration, String> symbols,
  final Map<Declaration, IntegerAbi> abis,
  final Set<Declaration> pure,
) {
  final names = <String, String>{};
  final wrappers = <Fragment>[];

  /// A closed integer library has no callbacks, event source or external
  /// side effects. A bounded, state-independent result can be ordered at
  /// entry when every host call is known to return.
  void standalone({required bool serialized, required bool allReturn}) {
    for (final MapEntry(key: target, value: name) in exports.entries) {
      final lock = serialized && !(allReturn && pure.contains(target));
      names[name] = _adapter(target, name, lock: lock);
    }
  }

  /// All effectful entries use the same root, recursion depth and event loop
  /// as a legacy export. A bounded pure call can complete at an idle depth
  /// only when the library has no outermost event work.
  void mixed({required bool runsEvents, required String? rootIsolate}) {
    for (final MapEntry(key: target, value: name) in exports.entries) {
      final slow = _adapter(
        target,
        name,
        runtime: true,
        rootIsolate: rootIsolate,
      );
      if (runsEvents || !pure.contains(target)) {
        names[name] = slow;
        continue;
      }
      final fast = _adapter(target, name);
      final b = WordBuilder(target),
          entry = b.block(abis[target]!.parameters.length);
      final busy = b.block(), idle = b.block();
      final depth = entry.add(
        LoadAcquireWord(entry.add(DataAddress(hostDepth))),
      );
      entry.end = Branch(depth, busy.edge(), idle.edge());
      const slowTarget = (library: 'dartc:entry', name: 'busy');
      const fastTarget = (library: 'dartc:entry', name: 'idle');
      busy.end = Return(busy.add(CallI64(slowTarget, entry.parameters)));
      idle.end = Return(idle.add(CallI64(fastTarget, entry.parameters)));
      final symbol = names[name] = 'dartc.admit.$name';
      wrappers.add(
        compileFunction(
          b.finish(),
          symbol,
          (d) => d == slowTarget ? slow : fast,
        ),
      );
    }
  }

  String _adapter(
    Declaration target,
    String name, {
    bool lock = false,
    bool runtime = false,
    String? rootIsolate,
  }) {
    final abi = abis[target]!;
    if (!lock &&
        !runtime &&
        abi.result == 64 &&
        abi.parameters.every((b) => b == 64)) {
      return symbols[target]!;
    }
    final symbol = runtime ? 'dartc.root.$name' : 'dartc.export.$name';
    final builder = WordBuilder(target),
        block = builder.block(abi.parameters.length);
    const enter = (library: 'dartc:host', name: hostEnter);
    const leave = (library: 'dartc:host', name: hostLeave);
    final mutex = lock ? block.add(DataAddress(_exportMutex)) : null;
    if (runtime) block.add(CallI64(enter, []));
    if (mutex != null) block.add(CallI64(_lock, [mutex]));
    final args = [
      for (final (i, bits) in abi.parameters.indexed)
        if (bits == 32)
          block.add(SignExtendI32(block.parameters[i]))
        else
          block.parameters[i],
    ];
    final result = block.add(CallI64(target, args));
    if (mutex != null) block.add(CallI64(_unlock, [mutex]));
    if (runtime) block.add(CallI64(leave, []));
    // A C int32_t result consumes w0. Return its low word explicitly.
    block.end = Return(
      abi.result == 32 ? block.add(ZeroExtendI32(result)) : result,
    );
    wrappers.add(
      compileFunction(
        builder.finish(),
        symbol,
        (d) =>
            d.library == 'dartc:host' ? d.name : symbols[d] ?? serviceSymbol(d),
        rootIsolate: rootIsolate,
      ),
    );
    return symbol;
  }
}

Uint8List writeLibraryObject(
  List<Fragment> bodies,
  IntegerEntries entries, {
  required int bindingBytes,
  required bool allReturn,
}) {
  // A call that never returns can keep subsequent host calls from returning,
  // even in a library with no mutable bindings.
  final serialized =
      entries.exports.isNotEmpty && (bindingBytes != 0 || !allReturn);
  entries.standalone(serialized: serialized, allReturn: allReturn);
  return writeMachoObject(
    [...bodies, ...entries.wrappers],
    entries.names,
    data: {
      if (bindingBytes != 0) bindingData: Uint8List(bindingBytes),
      if (serialized) _exportMutex: macosRecursiveMutex(),
    },
    imports: {
      if (serialized) ...[_lock.name, _unlock.name],
    },
  );
}
