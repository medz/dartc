import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'callbacks.dart';
import 'dispatch.dart';
import 'exports.dart';
import 'function.dart';
import 'isolates.dart';
import 'lookup.dart';
import 'machine.dart';
import 'mixins.dart';
import 'native_api.dart';
import 'native_ports.dart';
import 'output.dart';
import 'runtime.dart';
import 'shared_dispatch.dart';
import 'statics.dart';
import 'system.dart';
import 'system_calls.dart';

/// The function that starts the program and returns its exit code.
///
/// It may take the number of arguments and their address.
const entrySymbol = '.start';

Map<HirFunction, String> _symbols(
  HirModule module,
  Map<HirFunction, HirFunction> shared,
) {
  final names = {
    for (final (i, function) in module.functions.indexed)
      if (!shared.containsKey(function))
        function: function.linkedAs ?? 'dart.$i.${function.name}',
  };
  for (final MapEntry(:key, :value) in shared.entries) {
    names[key] = names[value]!;
  }
  return names;
}

/// The exit code of a program that throws what nothing catches.
const _uncaughtCode = 255;

/// Lowers a program, or a library if it exports functions, to a closed
/// machine-level module for [target].
///
/// If [collectsAlways], its collector runs before every allocation.
/// [sharesDispatch] shares repeated virtual calls for native emission.
/// Each function gives up its body once its instructions have been lowered.
LirModule lowerProgram(
  HirModule module, {
  bool collectsAlways = false,
  bool foldsLir = false,
  bool sharesDispatch = false,
  required Target target,
}) {
  final output = LirModule();
  output.functions = _lower(
    module,
    output,
    target,
    collectsAlways,
    foldsLir,
    sharesDispatch,
  );
  return output;
}

Stream<LirFunction> _lower(
  HirModule module,
  LirModule output,
  Target target,
  bool collectsAlways,
  bool foldsLir,
  bool sharesDispatch,
) async* {
  assert(verifyHir(module));
  final layout = ObjectLayout(module);
  final shared = sharedMixinBodies(module, layout);
  final symbols = _symbols(module, shared);
  if (module.stackOverflow != null) output.addObject(stackLimit());
  final statics = StaticData(module, layout, output);
  final calls = SystemCalls.of(target, output);
  final machine = MachineLowering(
    calls,
    collectsAlways: collectsAlways,
    hasNativeMessageEntry: module.hasNativeMessageEntry,
    pollsImmediateKill: module.handleImmediateKill != null,
  );
  if (machine.pollsImmediateKill) {
    output.reserve(immediateKillSymbol, 8);
    output.stable.remove(immediateKillSymbol);
  }
  final physical = module.functions.where((f) => !shared.containsKey(f));
  final dispatch = sharesDispatch
      ? SharedDispatch(layout, physical, shared)
      : null;
  for (final alias in shared.keys) {
    alias.releaseBody();
  }
  final called = <String>{};
  LirFunction ready(LirFunction body) {
    _noteCalls(body, called);
    return foldsLir ? foldFunction(body, output.stable) : body;
  }

  for (final f in physical) {
    final body = FunctionLowering(
      f,
      symbols,
      layout,
      statics,
      machine,
      dispatch,
    ).lower();
    dispatch?.release(f);
    f.releaseBody();
    // A dispatch stub must precede its first call on ARM64.
    if (dispatch != null && dispatch.pending.isNotEmpty) {
      for (final stub in dispatch.pending) {
        yield stub;
      }
      dispatch.pending.clear();
    }
    yield ready(body);
  }
  final support = _support(module, symbols, layout, machine, calls);
  _data(statics, machine, calls, called);
  _finishIsolates(module, symbols, machine, calls, support);
  for (final f in support) {
    yield ready(f);
  }
  output.stable.clear();
  output.tables = [...layout.tables(symbols), if (machine.usesApi) apiTable()];
  output.entries = _entries(machine);
  output.externals = _externals(machine, called);
}

/// Native support requested while lowering the Dart bodies.
List<LirFunction> _support(
  HirModule module,
  Map<HirFunction, String> symbols,
  ObjectLayout layout,
  MachineLowering machine,
  SystemCalls calls,
) {
  final usesThread = machine.usesApi || module.callback != null;
  final exports = module.exports.isEmpty
      ? null
      : _exports(module, symbols, calls, startsThread: usesThread);
  calls.output.exports = exports?.names ?? const {};
  return [
    ...layout.functions,
    ...runtimeFunctions(module, symbols),
    if (machine.writesOutput) writeFunction(calls),
    if (machine.resolvesHosts) lookupEntry(calls.target.system),
    if (module.callback case final callback?)
      ...callbackFunctions(symbols[callback]!, signatureOf(callback), calls),
    if (machine.usesNativePorts) ...nativePortFunctions(calls),
    if (module.spawned case final spawned?)
      isolateEntry(
        symbols[spawned]!,
        signatureOf(spawned),
        checksStack: module.stackOverflow != null,
        system: calls,
        setsIsolate: usesThread,
        hasCallbacks: module.callback != null,
      ),
    if (exports == null)
      _startFunction(module, symbols, machine, calls)
    else
      ...exports.functions,
  ];
}

/// Installs isolate startup using the complete set of writable objects.
void _finishIsolates(
  HirModule module,
  Map<HirFunction, String> symbols,
  MachineLowering machine,
  SystemCalls calls,
  List<LirFunction> functions,
) {
  final output = calls.output;
  if (machine.usesApi) {
    final api = module.api!;
    functions.addAll(
      apiFunctions(
        symbols[api]!,
        signatureOf(api),
        stackOf: module.stackOverflow == null ? null : calls,
      ),
    );
  }
  if (machine.usesApi || module.callback != null) {
    isolateThreadData().forEach(output.addData);
    functions.add(
      startIsolateThread(
        hasIsolated: output.isolate.offsets.isNotEmpty,
        usesApi: machine.usesApi,
      ),
    );
  }
  if (module.spawned != null) {
    final (:template, :function) = isolateTemplate(output.isolate);
    functions.add(function);
    output.addObject(template);
  }
}

/// The functions that C is given, by what does their work.
Map<String, String> _entries(MachineLowering machine) => machine.usesApi
    ? apiEntries()
    : machine.usesNativePorts
    ? nativePortEntries
    : const {};

void _noteCalls(LirFunction function, Set<String> called) {
  for (final block in function.blocks) {
    for (final instruction in block.instructions) {
      if (instruction is Call) called.add(instruction.symbol);
    }
    if (block.terminator case Invoke(call: Call(:final symbol))) {
      called.add(symbol);
    }
  }
}

/// The functions of the system and of C called from the program.
List<LirExternal> _externals(MachineLowering machine, Set<String> called) {
  return [
    for (final MapEntry(key: name, value: signature) in systemFunctions.entries)
      if (called.contains(name))
        LirExternal(name, signature, readsObjects: signature.result == .ref),
    for (final leaf in machine.dartFunctions.values)
      LirExternal(leaf.name, signatureOf(leaf), readsObjects: true),
    for (final name in machine.nativeFunctions)
      if (!called.contains(name)) LirExternal(name, LirSignature([])),
    if (machine.callsNative) LirExternal(callNativeSymbol, callNativeSignature),
  ];
}

/// The data that the program needs, once its functions are lowered.
void _data(
  StaticData statics,
  MachineLowering machine,
  SystemCalls calls,
  Set<String> called,
) {
  final module = statics.module;
  final needsHeap =
      HeapEntry.values.any((e) => called.contains(e.symbol)) ||
      machine.dartFunctions.values.any((f) => f.creates.isNotEmpty);
  final output = statics.output;
  if (needsHeap) {
    final heap = statics.heap(
      machine.collectsAlways,
      machine.keepsNativeFrame ? nativeFrameSymbol : null,
    );
    output.heap = heap;
    output.reserve(ManagedHeap.storage, heap.bytes);
  }
  <LirData>[
    ...statics.tables,
    if (module.exports.isNotEmpty) ...exportData(calls),
    if (module.callback != null) ...[...callbackData(calls), callbackMessage],
    if (machine.usesPortRegistry || machine.usesNativePorts)
      portRegistry(calls),
    if (machine.usesNativePorts) ...nativePortData(),
    if (machine.usesApi) ...apiData(),
    if (machine.usesProcess)
      LirData(processSymbol, List.filled(processBytes, 0), writable: true),
  ].forEach(output.addData);
}

({List<LirFunction> functions, Map<String, String> names}) _exports(
  HirModule module,
  Map<HirCallable, String> symbols,
  SystemCalls system, {
  required bool startsThread,
}) {
  ({String symbol, LirSignature signature})? find(HirFunction? function) =>
      function == null
      ? null
      : (symbol: symbols[function]!, signature: signatureOf(function));
  return exportFunctions(
    {
      for (final MapEntry(key: name, value: function) in module.exports.entries)
        name: find(function)!,
    },
    uncaught: find(module.uncaught),
    eventLoop: find(module.eventLoop),
    checksStack: module.stackOverflow != null,
    system: system,
    startsThread: startsThread,
  );
}

/// Starts the program and reports what nothing catches.
LirFunction _startFunction(
  HirModule module,
  Map<HirCallable, String> symbols,
  MachineLowering machine,
  SystemCalls system,
) {
  final start = LirBlock([
    if (machine.usesProcess) ...const [LirType.i64, LirType.ptr],
  ]);
  final done = LirBlock();
  final blocks = [start, done];
  if (machine.usesProcess) {
    final [count, address] = start.parameters;
    final place = start.add(SymbolAddress(processSymbol));
    start
      ..add(Store(.i64, place, count))
      ..add(Store(.ptr, place, address, offset: 8));
  }
  if (module.callback != null || machine.usesApi) {
    start.add(Call(startThreadSymbol, LirSignature([]), []));
  }
  if (machine.writesOutput) ignoreBrokenPipes(start);
  if (module.stackOverflow != null) {
    final base = system.target.system == .linux
        ? start.add(callSystem(linuxMainStack, const []))
        : system.stackStart(start);
    setStackLimit(start, base);
  }
  final main = Call(symbols[module.main]!, signatureOf(module.main), const []);
  if (module.uncaught case final uncaught?) {
    final failed = LirBlock([.ref, .ref]);
    start.end(Invoke(main, LirEdge(done), LirEdge(failed)));
    failed
      ..add(Call(symbols[uncaught]!, signatureOf(uncaught), failed.parameters))
      ..add(callSystem('exit', [failed.add(ConstInt(_uncaughtCode))]))
      ..end(Unreachable());
    blocks.add(failed);
  } else {
    start
      ..add(main)
      ..end(Jump(LirEdge(done)));
  }
  done.end(Return(done.add(ConstInt(0))));
  final signature = LirSignature(start.parameters.map((p) => p.type), .i64);
  return LirFunction(entrySymbol, signature, blocks, isEntered: true);
}
