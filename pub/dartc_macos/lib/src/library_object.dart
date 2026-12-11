part of '../dartc_macos.dart';

const _exportMutex = 'dartc.export.mutex';
const _lock = (library: 'libSystem', name: 'pthread_mutex_lock');
const _unlock = (library: 'libSystem', name: 'pthread_mutex_unlock');

/// Darwin arm64 PTHREAD_RECURSIVE_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosRecursiveMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba2, .little);

/// C entries for scalar Dart functions. Internal calls name the unadapted body.
final class ScalarEntries(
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
    // A C int32_t result consumes w0. Return its low word explicitly.
    block.end = Return(
      abi.result.size == 4 ? block.add(ZeroExtendI32(result)) : result,
    );
    wrappers.add(
      compileFunction(
        builder.finish(signature: signature),
        symbol,
        (d) => symbols[d] ?? d.name,
      ),
    );
    return symbol;
  }
}

Uint8List writeLibraryObject(
  List<Fragment> bodies,
  ScalarEntries entries, {
  required int bindingBytes,
  required bool allReturn,
}) {
  // A call that never returns can keep subsequent host calls from returning,
  // even in a library with no mutable bindings.
  final serialized =
      entries.exports.isNotEmpty && (bindingBytes != 0 || !allReturn);
  entries.standalone(serialized: serialized, allReturn: allReturn);
  final names = entries.names.keys.toList()..sort();
  return writeMachoObject(
    NativeObject(
      TextSection.assemble([...bodies, ...entries.wrappers]),
      exports: {for (final name in names) name: entries.names[name]!},
      objects: {
        if (bindingBytes != 0)
          bindingData: DataFragment(
            Uint8List(bindingBytes),
            const {},
            // Keep every access through one ADRP on its page.
            alignment: bindingBytes >= 4096
                ? 4096
                : 1 << (bindingBytes - 1).bitLength,
            writable: true,
          ),
        if (serialized)
          _exportMutex: DataFragment(
            macosRecursiveMutex(),
            const {},
            alignment: 8,
            writable: true,
          ),
      },
      externals: [
        if (serialized) ...[_lock.name, _unlock.name],
      ],
      alignment: 4,
    ),
  );
}
