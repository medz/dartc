part of '../dartc_driver.dart';

/// What dartc has itself for programs that need nothing else of a C library.
const _ownMemory = {'malloc', 'calloc', 'free'};

/// The function of an executable that [resolver] finds.
LirFunction _addressOf(Declaration resolver, String symbol) {
  final f = WordBuilder(resolver), start = f.block(1);
  start.end = Return(start.add(DataAddress(symbol)));
  return f.finish();
}

extension on _Codegen {
  /// Whether something among [called] needs the C library of Linux, which [demands]
  /// then tell. If that is only memory, a command gets it from dartc. In a
  /// library it can be for the host to free.
  ///
  /// Throws [CompileFailure] if the program may not use that library.
  bool _needsCLibrary(
    Set<Declaration> called,
    AssetDemands? demands, {
    required bool isCommand,
  }) {
    if (target.kernel != .linux) return false;
    final supplies = demands?.suppliesFor(target.label) ?? const {};
    final named = <SystemUse>[],
        unnamed = <SystemUse>[],
        memory = <SystemUse>[];
    var opens = called.contains(openLibrary);
    _assets._resolvers.forEach((request, resolver) {
      if (!called.contains(resolver)) return;
      final use = _assets.declared[resolver], supply = supplies[request.id];
      if (use == null) {
        opens = true;
      } else if (supply != null && supply is! InProcess) {
        named.add(use);
      } else if (_ownMemory.contains(use.name)) {
        memory.add(use);
      } else {
        (supply == null ? unnamed : named).add(use);
      }
    });
    if (opens) {
      final places = _assets.opened.values;
      named.addAll(
        places.isEmpty ? [SystemUse('DynamicLibrary', source)] : places,
      );
    }
    _foreignCode?.addSystemUses(unnamed);
    if (named.isEmpty && unnamed.isEmpty) {
      if (isCommand || memory.isEmpty) {
        _assets.ownsMemory = memory.isNotEmpty;
        return false;
      }
      unnamed.addAll(memory);
    }
    if (!usesCLibrary && target.system == .linux) {
      throw CompileFailure([
        for (final use in named.followedBy(unnamed))
          SourceProblem(
            use.path,
            use.line,
            use.column,
            '${use.name} needs the C library of the system, which --no-libc '
            'excludes; link a static library with --asset instead',
          ),
      ]);
    }
    demands?.systemUses.addAll(unnamed);
    return true;
  }
}

Set<Declaration> _calledBy(Iterable<MirFunction> bodies) => {
  for (final body in bodies) ...body.callees,
};
