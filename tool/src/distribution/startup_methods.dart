import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import '../compact/archive.dart';
import '../compact/compiler.dart';
import 'boot/kernel.dart';
import 'startup_runs.dart';

typedef StartupMethod = ({String member, String exact, int occurrence});

/// Each training process supplies all entered methods and its cold ordinals.
final class StartupMethods(
  final List<String> names,
  final List<List<int>> workloads,
  final List<List<StartupMethod>> identities,
  final List<List<String>> enteredNames,
);

Map<String, StartupMethod> _identities(CompactCompiler compiler) {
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
  return byName;
}

/// Takes turns between workloads so a long compilation cannot displace the
/// first accesses of shorter requests in the file layout.
Future<StartupMethods> trainStartupMethods(
  CompactCompiler compiler,
  HostCode methods,
  CompactArchive archive,
  SdkSources sdk,
  Target target,
  Directory work,
) async {
  final names = methods.functions.keys.toList();
  final cold = {for (final (i, name) in names.indexed) name: i};
  final functions = compiler.module.functions;
  final keys = _identities(compiler);
  final exe = File.fromUri(work.uri.resolve('startup-methods'));
  final trace = File.fromUri(work.uri.resolve('startup-methods.bin'));
  final module = _instrument(compiler, methods, target, trace);
  final traced = CompactCompiler(
    module,
    compiler.members,
    compiler.bindings,
    compiler.standalone,
  );
  final counted = traced.emit(
    archive,
    methods,
    archive.bodyPool(),
    sdk,
    target,
  );
  writeOutput(
    linkProgram(counted, exe.path, CompileOptions(target: target)),
    exe.path,
    isExecutable: true,
  );
  final visits = await startupRuns(exe, trace, work);
  final entered = [
    for (final run in visits) [for (final id in run) functions[id].name],
  ];
  final workloads = [
    for (final run in entered) [for (final n in run) ?cold[n]],
  ];
  final order = <String>{};
  for (var i = 0; workloads.any((run) => i < run.length); i++) {
    for (final run in workloads) {
      if (i < run.length) order.add(names[run[i]]);
    }
  }
  return StartupMethods(order.toList(), workloads, [
    for (final run in entered) [for (final n in run) keys[n]!],
  ], entered);
}

/// A target can have different cold ordinals or a platform-specific body of
/// the same member. Ambiguous members retain the target's declaration order.
List<List<int>> startupMethodsFor(
  CompactCompiler compiler,
  HostCode methods,
  StartupMethods training,
) {
  final exact = <StartupMethod, int>{}, members = <String, List<int>>{};
  final keys = _identities(compiler), available = keys.values.toSet();
  for (final (i, name) in methods.functions.keys.indexed) {
    final key = keys[name]!;
    exact[key] = i;
    (members[key.member] ??= []).add(i);
  }
  return [
    for (final run in training.identities)
      <int>{
        for (final key in run)
          if (exact[key] case final id?)
            id
          else if (!available.contains(key))
            ...?members[key.member],
      }.toList(),
  ];
}

const _seen = '.startup.seen',
    _path = '.startup.path',
    _record = '.startup.record',
    _cold = '.startup.cold';
final _note = LirSignature([word]);
final _open = LirSignature([ptr, word], word),
    _write = LirSignature([word, ptr, word], word),
    _close = LirSignature([word], word);

LirFunction _methodTrace(Target target) {
  final entry = LirBlock(_note.parameters),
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
  LirValue call(
    LirBlock b,
    String name,
    LirSignature signature,
    List<LirValue> args,
  ) => b.add(CallIndirect(b.add(SymbolAddress(name)), signature, args));
  final fd = call(record, 'open', _open, [
    record.add(SymbolAddress(_path)),
    record.c(1 | append),
  ]);
  final n = call(record, 'write', _write, [fd, slot, record.c(4)]);
  call(record, 'close', _close, [fd]);
  record.choose(record.add(Compare(.eq, n, record.c(4))), done, error);
  call(error, '_exit', LirSignature([word]), [error.c(1)]);
  error.end(Unreachable());
  done.end(Return());
  return LirFunction(_record, _note, [entry, record, done, error]);
}

LirModule _instrument(
  CompactCompiler compiler,
  HostCode methods,
  Target target,
  File trace,
) {
  final original = compiler.module, cold = methods.functions;
  final index = {for (final (i, f) in original.functions.indexed) f.name: i};
  final gate = compiler.bindings['coldExecuteEntry'];
  LirFunction enter(LirFunction f) {
    if (cold.containsKey(f.name)) return f;
    final entry = LirBlock(f.signature.parameters);
    entry.add(Call(_record, _note, [entry.c(index[f.name]!)]));
    if (f.name == gate && cold.isNotEmpty) {
      final id = entry.add(
        Load(
          .u32,
          entry.add(SymbolAddress(_cold)),
          index: entry.op(.shl, entry.parameters.first, entry.c(2)),
        ),
      );
      entry.add(Call(_record, _note, [id]));
    }
    entry.go(f.entry, entry.parameters);
    return LirFunction(
      f.name,
      f.signature,
      [entry, ...f.blocks],
      checksStack: f.checksStack,
      isEntered: f.isEntered,
      takesIsolate: f.takesIsolate,
    );
  }

  final foreign = {for (final e in original.externals) e.name: e};
  for (final (name, sig) in [
    ('open', _open),
    ('write', _write),
    ('close', _close),
    ('_exit', LirSignature([word])),
  ]) {
    foreign.putIfAbsent(name, () => LirExternal(name, sig));
  }
  return LirModule(
    functions: [
      for (final f in original.functions) enter(f),
      _methodTrace(target),
    ],
    externals: foreign.values,
    data: [
      ...original.data,
      LirData(_seen, Uint8List(index.length * 8), writable: true),
      LirData(_path, [...utf8.encode(trace.absolute.path), 0]),
      LirData(
        _cold,
        Uint32List.fromList([for (final name in cold.keys) index[name]!]).buffer
            .asUint8List(),
      ),
    ],
    statics: original.statics,
    tables: original.tables,
    exports: original.exports,
    entries: original.entries,
  );
}
