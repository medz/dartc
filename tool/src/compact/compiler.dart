import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/src/translate/program.dart'
    show ProgramTranslator;
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/src/driver/tls_asset.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/translate.dart' show Reasons;

import 'identity.dart';
import 'abi.dart';
import 'archive.dart';

/// The private SDK already contains the compact engine and source-stack support.
Future<CompactCompiler> lowerCompiler(
  String entry,
  SdkSources privateSdk,
  CompileOptions options, {
  required bool standalone,
}) async {
  final reasons = Reasons();
  final tr = ProgramTranslator(
    await loadProgram(entry, sdk: privateSdk),
    options.target,
    checksAssertions: options.checksAssertions,
    reasons: reasons,
  );
  const names = [
    'coldExecuteEntry',
    'coldActiveFrame',
    'coldFramePlace',
    'coldImageAddress',
    'coldSymbol',
    'coldHost',
    'coldOrdinal',
    'coldBatch',
  ];
  final bindings = {for (final n in names) n: tr.runtime(n)};
  final hir = standalone ? tr.translate() : tr.translateLibrary().module;
  for (final name in [
    'coldImageAddress',
    'coldSymbol',
    'coldHost',
    'coldOrdinal',
    'coldBatch',
  ]) {
    final f = bindings[name]!;
    f.redefine([HirBlock(f.parameters)..end(HirUnreachable())]);
  }
  final optimized = optimizeProgram(
    hir,
    enabled: options.optimizations,
    additionalRoots: bindings.values,
  );
  late final Map<HirFunction, String> symbols;
  final module = lowerProgram(
    optimized,
    onSymbols: (found) => symbols = found,
    system: options.target.system,
    collectsAlways: options.collectsAlways,
    foldsLir: options.optimizations.contains(Optimization.foldLir),
  );
  final members = <String, String>{};
  for (final f in optimized.functions) {
    final uri = reasons.libraryOf(f),
        library = uri == null || uri.scheme == 'file' ? '' : uri.toString();
    members.putIfAbsent(symbols[f]!, () => '$library#${f.name}');
  }
  return CompactCompiler(module, members, {
    for (final e in bindings.entries) e.key: symbols[e.value]!,
  }, standalone);
}

final class CompactCompiler(
  final LirModule module,
  final Map<String, String> members,
  final Map<String, String> bindings,
  final bool standalone,
) {
  late final layout = ProfileLayout(module, members);

  /// Runtime services entered before an isolate is locked or a guest frame is
  /// installed, plus functions whose operations require a real FP or ABI.
  Set<String> requiredNative() {
    final calls = <String, List<String>>{};
    final required = {...module.exports.values, ...module.entries.values};
    final pending = [
      ...bindings.values,
      allocateSymbol,
      throwSymbol,
      stackOverflowSymbol,
    ];
    for (final f in module.functions) {
      final direct = <String>[];
      calls[f.name] = direct;
      if (f.isEntered || f.name.startsWith('.')) required.add(f.name);
      for (final b in f.blocks) {
        for (final i in [
          ...b.instructions,
          if (b.terminator case Invoke(:final call)) call,
        ]) {
          if (i is FrameAddress || i is Resume || i is Packed) {
            required.add(f.name);
          }
          if (i is Call) direct.add(i.symbol);
          if (i is LirCall) {
            var p = i.place;
            while (p?.outer != null) {
              p = p!.outer;
            }
            if (p?.uri.startsWith('dart:_heap/') ?? false) pending.add(f.name);
          }
        }
      }
    }
    final reached = <String>{};
    while (pending.isNotEmpty) {
      final n = pending.removeLast();
      if (!reached.add(n)) continue;
      if (calls[n] case final next?) {
        required.add(n);
        pending.addAll(next);
      }
    }
    return required;
  }

  /// Emits native code and compact entries using the shared body pool.
  EmittedCode emit(
    CompactArchive archive,
    HostCode host,
    ({Uint8List bytes, List<int> offsets}) pool,
    SdkSources sdk,
    Target target,
  ) {
    final entry = standalone ? entrySymbol : null;
    if (host.functions.isEmpty) {
      return withTlsAsset(
        emitCode(module, target: target, entry: entry),
        sdk,
        target,
      );
    }
    final header = archive.header(host, pool.offsets);
    final image = Uint8List(header.length + pool.bytes.length)
      ..setAll(0, header)
      ..setAll(header.length, pool.bytes);
    final abi = CompactBindings(
      module,
      bindings,
      host,
      image,
      archive.signatures.values.toList(),
      target,
    );
    final lir = abi.lower();
    final bare = emitCode(
      lir,
      compact: ColdEntries(
        lir,
        abi.ids,
        abi.run,
        image: (
          symbol: '.coldEngine',
          bytes: image,
          signatures: abi.signatures,
        ),
      ),
      target: target,
      sharedFrames: archive.frames(),
      entry: entry,
    );
    return withTlsAsset(abi.relocate(bare), sdk, target);
  }
}
