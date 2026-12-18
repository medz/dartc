part of '../dartc_driver.dart';

const _exportMutex = 'dartc.export.mutex';
const _lock = (library: 'libc', name: 'pthread_mutex_lock');
const _unlock = (library: 'libc', name: 'pthread_mutex_unlock');

/// C entries for scalar Dart functions. Internal calls name the unadapted body.
final class _ScalarEntries(
  final Target platform,
  final Map<Declaration, String> exports,
  final Map<Declaration, String> symbols,
  final Map<Declaration, NativeSignature> abis,
  final Set<Declaration> pure,
) {
  final names = <String, String>{};
  final wrappers = <Fragment>[];

  static bool supports(NativeSignature signature) {
    bool scalar(NativeType t) => switch (t) {
      NativeInteger(isSigned: true, size: 4 || 8) ||
      NativeFloating(size: 8) => true,
      _ => false,
    };
    return scalar(signature.result) && signature.parameters.every(scalar);
  }

  /// A closed scalar library has no host callbacks or event sources.
  /// A bounded, state-independent result can be ordered at
  /// entry when every host call is known to return.
  void standalone({required bool serialized, required bool allReturn}) {
    for (final MapEntry(key: target, value: name) in exports.entries) {
      final lock = serialized && !(allReturn && pure.contains(target));
      names[name] = _adapter(target, name, lock: lock);
    }
  }

  String _adapter(Declaration target, String name, {bool lock = false}) {
    final abi = abis[target]!;
    if (!lock &&
        abi.result.size == 8 &&
        abi.parameters.every((p) => p.size == 8)) {
      return symbols[target]!;
    }
    final symbol = 'dartc.export.$name';
    final signature = CallSignature(
      returnsDouble: abi.result is NativeFloating,
      doubles: {
        for (final (i, p) in abi.parameters.indexed)
          if (p is NativeFloating) i,
      },
    );
    final builder = WordBuilder(target),
        block = builder.block(abi.parameters.length);
    final mutex = lock ? block.add(DataAddress(_exportMutex)) : null;
    if (mutex != null) block.add(CallDirect(_lock, [mutex]));
    final args = [
      for (final (i, p) in abi.parameters.indexed)
        if (p.size == 4)
          block.add(SignExtendI32(block.parameters[i]))
        else
          block.parameters[i],
    ];
    final result = block.add(CallDirect(target, args, signature: signature));
    if (mutex != null) block.add(CallDirect(_unlock, [mutex]));
    // A C int32_t result consumes only the low word.
    block.end = Return(
      abi.result.size == 4 ? block.add(ZeroExtendI32(result)) : result,
    );
    wrappers.add(
      _compileFunction(
        platform,
        builder.finish(signature: signature),
        symbol,
        (d) => symbols[d] ?? d.name,
      ),
    );
    return symbol;
  }
}

NativeObject _libraryObject(
  CompiledCode code,
  _ScalarEntries entries, {
  required _Bindings bindings,
  required bool allReturn,
  ManagedHeap? heap,
  SsaObjectContract? contract,
}) {
  // A call that never returns can keep subsequent host calls from returning,
  // even in a library with no mutable bindings. Heap state is shared too.
  final serialized =
      entries.exports.isNotEmpty &&
      (bindings.bytes.isNotEmpty || !allReturn || heap != null);
  entries.standalone(serialized: serialized, allReturn: allReturn);
  final names = entries.names.keys.toList()..sort();
  final imports = code.imports;
  code.fragments.addAll(entries.wrappers);
  final image = assembleProgram(
    entries.platform,
    code,
    anchor: code.fragments.first.symbol,
    heap: heap,
    contract: contract,
    hostLinked: true,
  );
  return NativeObject(
    image.text,
    exports: {for (final name in names) name: entries.names[name]!},
    constants: image.constants,
    zeroFill: image.zeroFill,
    objects: {
      if (bindings.bytes.isNotEmpty) bindingData: bindings.storage(),
      if (serialized)
        _exportMutex: DataFragment(
          recursiveMutexFor(entries.platform),
          const {},
          alignment: 8,
          writable: true,
        ),
    },
    externals: [
      ...imports,
      if (serialized) ...[_lock.name, _unlock.name],
    ],
    alignment: heap == null ? 4 : 8,
  );
}
