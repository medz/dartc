import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import '../compact/archive.dart';
import '../compact/compiler.dart';
import 'boot/kernel.dart';
import 'startup_runs.dart';

typedef StartupMethod = ({String member, String exact, int occurrence});

/// Cold methods in the order each training process entered them.
final class StartupMethods(
  final List<String> names,
  final List<List<int>> workloads,
  final List<List<StartupMethod>> identities,
);

List<StartupMethod> _identities(CompactCompiler compiler, HostCode methods) {
  final layout = compiler.layout.functions;
  final byName = <String, StartupMethod>{}, counts = <String, int>{};
  for (final (i, f) in compiler.module.functions.indexed) {
    final key = layout[i];
    // The graph hash already includes the member and signature. Count equal
    // bodies before filtering for the target's native and compact methods.
    final occurrence = counts[key.exact] ?? 0;
    counts[key.exact] = occurrence + 1;
    byName[f.name] = (
      member: key.member,
      exact: key.exact,
      occurrence: occurrence,
    );
  }
  return [for (final name in methods.functions.keys) byName[name]!];
}

/// Takes turns between workloads so a long compilation cannot displace the
/// first accesses of shorter requests in the file layout.
Future<StartupMethods> trainStartupMethods(
  EmittedCode native,
  CompactCompiler compiler,
  HostCode methods,
  Target target,
  Directory work,
) async {
  final names = methods.functions.keys.toList(),
      keys = _identities(compiler, methods);
  final entry = compiler.bindings['coldExecuteEntry']!;
  final sig = compiler.module.functions
      .singleWhere((f) => f.name == entry)
      .signature;
  final exe = File.fromUri(work.uri.resolve('startup-methods'));
  final trace = File.fromUri(work.uri.resolve('startup-methods.bin'));
  final counted = _instrument(native, target, entry, sig, names.length, trace);
  writeOutput(
    linkProgram(counted, exe.path, CompileOptions(target: target)),
    exe.path,
    isExecutable: true,
  );
  final workloads = await startupRuns(exe, trace, work);
  final order = <String>{};
  for (var i = 0; workloads.any((run) => i < run.length); i++) {
    for (final run in workloads) {
      if (i < run.length) order.add(names[run[i]]);
    }
  }
  return StartupMethods(order.toList(), workloads, [
    for (final run in workloads) [for (final id in run) keys[id]],
  ]);
}

/// A target can have different cold ordinals or a platform-specific body of
/// the same member. Ambiguous members retain the target's declaration order.
List<List<int>> startupMethodsFor(
  CompactCompiler compiler,
  HostCode methods,
  StartupMethods training,
) {
  final exact = <StartupMethod, int>{}, members = <String, List<int>>{};
  for (final (i, key) in _identities(compiler, methods).indexed) {
    exact[key] = i;
    (members[key.member] ??= []).add(i);
  }
  return [
    for (final run in training.identities)
      <int>{
        for (final key in run)
          if (exact[key] case final id?) id else ...?members[key.member],
      }.toList(),
  ];
}

const _seen = '.startup.seen',
    _path = '.startup.path',
    _original = '.startup.original';
final _open = LirSignature([ptr, word], word),
    _write = LirSignature([word, ptr, word], word),
    _close = LirSignature([word], word);

LirModule _methodTrace(
  String name,
  LirSignature sig,
  Target target,
  File trace,
  int count,
) {
  final entry = LirBlock(sig.parameters),
      record = LirBlock(),
      done = LirBlock(),
      error = LirBlock();
  final id = entry.parameters.first;
  final slot = entry.plus(
    entry.add(SymbolAddress(_seen)),
    entry.op(.shl, id, entry.c(3)),
  );
  entry.choose(entry.get(.i64, slot), done, record);
  // All supported targets are little-endian. The high word marks ordinal zero
  // as seen while the low word is the exact four-byte entry in the trace.
  record.put(.i64, slot, record.op(.or, id, record.c(1 << 32)));
  final append = target.system == OperatingSystem.macos ? 8 : 0x400;
  final fd = record.add(
    Call('open', _open, [
      record.add(SymbolAddress(_path)),
      record.c(1 | append),
    ]),
  );
  final n = record.add(Call('write', _write, [fd, slot, record.c(4)]));
  record.add(Call('close', _close, [fd]));
  record.choose(record.add(Compare(.eq, n, record.c(4))), done, error);
  error.add(Call('_exit', LirSignature([word]), [error.c(1)]));
  error.end(Unreachable());
  done.end(Return(done.add(Call(_original, sig, entry.parameters))));
  return LirModule(
    functions: [
      LirFunction(name, sig, [entry, record, done, error]),
    ],
    externals: [
      LirExternal(_original, sig),
      LirExternal('open', _open),
      LirExternal('write', _write),
      LirExternal('close', _close),
      LirExternal('_exit', LirSignature([word])),
    ],
    data: [
      LirData(_seen, Uint8List(count * 8), writable: true),
      LirData(_path, [...utf8.encode(trace.absolute.path), 0]),
    ],
  );
}

EmittedCode _instrument(
  EmittedCode native,
  Target target,
  String name,
  LirSignature sig,
  int count,
  File trace,
) {
  final probe = emitCode(
    _methodTrace(name, sig, target, trace, count),
    target: target,
  );
  final at = (native.text.length + 15) & -16;
  // The collector must visit the original managed caller past this new frame.
  final maps = [
    ...native.stackMaps,
    for (final s in probe.stackMaps) s.at(at + s.returnOffset),
  ];
  return EmittedCode(
    Uint8List(at + probe.text.length)
      ..setAll(0, native.text)
      ..setAll(at, probe.text),
    {
      ...native.functions,
      _original: native.functions[name]!,
      name: at + probe.functions[name]!,
    },
    [
      ...native.relocations,
      for (final r in probe.relocations)
        Relocation(at + r.offset, r.kind, r.symbol, r.addend),
    ],
    objects: {...native.objects, _seen: probe.objects[_seen]!},
    data: {
      ...native.constants,
      stackMapSymbol: encodeStackMaps(maps),
      _path: probe.constants[_path]!,
    },
    tables: native.tables,
    externals: {
      ...native.externals,
      ...probe.externals.where((s) => s != _original),
    },
    stackMaps: maps,
    throwTargets: native.throwTargets,
    exports: native.exports,
    libraries: native.libraries,
    weakExternals: native.weakExternals,
    alignment: native.alignment,
    architecture: native.architecture,
    includesBuildId: native.includesBuildId,
  );
}
