import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/emit.dart';

import 'compiler.dart';
import 'identity.dart';
import 'profile.dart';

/// Plans using the final target's native emitter and measured package overhead.
Set<String> nativeFor(
  CompactCompiler compiler,
  Target target,
  List<PortableProfile> measurements, {
  required int textBudget,
  required int packagingBytes,
  required int adapterBytes,
}) {
  final module = compiler.module;
  final code = emitCode(module, target: target);
  final ordered = code.functionNames.toList()
    ..sort((a, b) => code.functions[a]!.compareTo(code.functions[b]!));
  final sizes = {
    for (final (i, n) in ordered.indexed)
      n:
          (i + 1 == ordered.length
              ? code.text.length
              : code.functions[ordered[i + 1]]!) -
          code.functions[n]!,
  };
  final samples = [
    for (final m in measurements) m.project(compiler.layout).profile,
  ];
  return placeProgram(
    module,
    samples,
    sizes,
    compiler.requiredNative(),
    textBudget: textBudget,
    sharedRuntimeBytes: packagingBytes + adapterBytes,
    entryBytes: target.architecture == Architecture.arm64 ? 8 : 12,
    weights: ExecutionCosts(),
  );
}
