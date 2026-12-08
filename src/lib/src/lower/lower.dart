import 'package:dartc_compiler/heap.dart' show CallBlock, outputBufferBytes;
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'package:dartc_driver/dartc_driver.dart' show MixedBindings, bindingData;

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

/// The symbol of each function of [module], including shared mixin bodies.
Map<HirFunction, String> functionSymbols(HirModule module) =>
    _symbols(module, sharedMixinBodies(module, ObjectLayout(module)));

Map<HirFunction, String> _symbols(
  HirModule module,
  Map<HirFunction, HirFunction> shared,
) {
  final names = {
    for (final (i, function) in module.functions.indexed)
      if (!shared.containsKey(function))
        function: function == module.allocate
            ? allocateSymbol
            : 'dart.$i.${function.name}',
  };
  for (final MapEntry(:key, :value) in shared.entries) {
    names[key] = names[value]!;
  }
  return names;
}

/// The exit code of a program that throws what nothing catches.
const _uncaughtCode = 255;

/// Lowers a program, or a library if it exports functions, to a closed
/// machine-level module for [system].
///
/// If [collectsAlways], its collector runs before every allocation.
/// [sharesDispatch] shares repeated virtual calls for native emission.
/// [onSymbols] receives the names used by calls and dispatch tables.
LirModule lowerProgram(
  HirModule module, {
  MixedBindings? bindings,
  bool collectsAlways = false,
  bool foldsLir = false,
  bool sharesDispatch = false,
  OperatingSystem system = .macos,
  void Function(Map<HirFunction, String>)? onSymbols,
}) {
  verifyHir(module);
  final layout = ObjectLayout(module);
  final shared = sharedMixinBodies(module, layout);
  final symbols = _symbols(module, shared);
  final statics = StaticData(module, layout);
  final calls = SystemCalls.of(system);
  final machine = MachineLowering(
    statics,
    calls,
    collectsAlways: collectsAlways,
    hasNativeMessageEntry: module.hasNativeMessageEntry,
    pollsImmediateKill: module.handleImmediateKill != null,
  );
  final physical = module.functions.where((f) => !shared.containsKey(f));
  final dispatch = sharesDispatch
      ? SharedDispatch(layout, physical, shared)
      : null;
  LirFunction lower(HirFunction f) =>
      FunctionLowering(f, symbols, layout, statics, machine, dispatch).lower();
  final bodies = physical.map(lower).toList();
  final usesThread = machine.usesApi || module.callback != null;
  final exports = module.exports.isEmpty
      ? null
      : _exports(module, symbols, calls, startsThread: usesThread);
  final functions = [
    ...bodies,
    ...layout.functions,
    ...?dispatch?.functions,
    ...runtimeFunctions(module, symbols),
    ..._machineFunctions(module, symbols, machine, calls, system, usesThread),
    if (exports == null)
      _startFunction(module, symbols, machine, calls)
    else
      ...exports.functions,
  ];
  final leaves = _leaves(module);
  final bytes = bindings?.reserve(leaves.map((f) => f.name)) ?? 0;
  final sharedDepth = bindings?.includesExports ?? false;
  final data = _data(module, statics, machine, calls, bytes, sharedDepth);
  final objects = [
    // Keep the stack limit within one load even when there are many globals.
    if (module.stackOverflow != null) stackLimit(),
    ...statics.objects,
  ];
  _finishIsolates(module, symbols, machine, calls, functions, data, objects);
  final stable = _stableSymbols(objects, data);
  final lowered = LirModule(
    functions: foldsLir
        ? functions.map(
            (f) => f.dispatchStub == null ? foldFunction(f, stable) : f,
          )
        : functions,
    externals: _externals(leaves, functions, machine),
    data: data,
    tables: [...layout.tables(symbols), if (machine.usesApi) apiTable()],
    statics: objects,
    exports: exports?.names ?? const {},
    entries: _entries(machine),
  );
  onSymbols?.call(symbols);
  return lowered;
}

/// Symbols with stable loads during one pass through a block.
Set<String> _stableSymbols(List<LirStatic> objects, List<LirData> data) => {
  for (final object in objects)
    if (!object.writable || object.isolated) object.name,
  for (final bytes in data)
    if ((!bytes.writable || bytes.isolated) &&
        bytes.name != immediateKillSymbol)
      bytes.name,
};

/// Native support requested while lowering the Dart bodies.
List<LirFunction> _machineFunctions(
  HirModule module,
  Map<HirFunction, String> symbols,
  MachineLowering machine,
  SystemCalls calls,
  OperatingSystem system,
  bool usesThread,
) => [
  if (machine.writesOutput) writeFunction(calls),
  if (machine.resolvesHosts) lookupEntry(system),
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
];

/// Installs isolate startup using the complete set of writable objects.
void _finishIsolates(
  HirModule module,
  Map<HirFunction, String> symbols,
  MachineLowering machine,
  SystemCalls calls,
  List<LirFunction> functions,
  List<LirData> data,
  List<LirStatic> objects,
) {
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
    data.addAll(isolateThreadData());
    functions.add(
      startIsolateThread(
        hasIsolated:
            data.any((data) => data.isolated) ||
            objects.any((object) => object.isolated),
        usesApi: machine.usesApi,
      ),
    );
  }
  if (module.spawned != null) {
    final (:template, :function) = isolateTemplate(data, objects);
    functions.add(function);
    objects.add(template);
  }
}

/// The functions that C is given, by what does their work.
Map<String, String> _entries(MachineLowering machine) => machine.usesApi
    ? apiEntries()
    : machine.usesNativePorts
    ? nativePortEntries
    : const {};

Set<HirLeafFunction> _leaves(HirModule module) => {
  for (final function in module.functions)
    for (final block in function.blocks) ...[
      for (final instruction in block.instructions)
        if (instruction case HirCall(:final HirLeafFunction target)) target,
      if (block.terminator case HirInvoke(
        call: HirCall(:final HirLeafFunction target),
      ))
        target,
    ],
};

/// The functions of the system and of C that [functions] call.
List<LirExternal> _externals(
  Set<HirLeafFunction> leaves,
  List<LirFunction> functions,
  MachineLowering machine,
) {
  final called = {
    for (final function in functions)
      for (final block in function.blocks)
        for (final call in block.instructions.whereType<Call>()) call.symbol,
  };
  return [
    for (final MapEntry(key: name, value: signature) in systemFunctions.entries)
      if (called.contains(name)) LirExternal(name, signature),
    for (final leaf in leaves) LirExternal(leaf.name, signatureOf(leaf)),
    for (final name in machine.nativeFunctions)
      if (!called.contains(name)) LirExternal(name, LirSignature([])),
    if (machine.callsNative) LirExternal(callNativeSymbol, callNativeSignature),
  ];
}

/// The data that the program needs, once its functions are lowered.
List<LirData> _data(
  HirModule module,
  StaticData statics,
  MachineLowering machine,
  SystemCalls calls,
  int bindingBytes,
  bool sharedDepth,
) => [
  if (bindingBytes > 0)
    LirData(bindingData, List.filled(bindingBytes, 0), isolated: true),
  ...statics.tables,
  if (machine.pollsImmediateKill)
    LirData(immediateKillSymbol, List.filled(8, 0), isolated: true),
  if (machine.usesBuffer)
    LirData(bufferSymbol, List.filled(outputBufferBytes, 0), isolated: true),
  if (module.exports.isNotEmpty) ...exportData(calls, sharedDepth: sharedDepth),
  ...calls.data,
  if (module.callback != null) ...[...callbackData(calls), callbackMessage],
  if (machine.usesPortRegistry || machine.usesNativePorts) portRegistry(calls),
  if (machine.usesNativePorts) ...nativePortData(),
  if (machine.usesApi) ...apiData(),
  if (machine.keepsNativeFrame)
    LirData(nativeFrameSymbol, List.filled(8, 0), isolated: true),
  if (machine.callsNative)
    LirData(callBlockSymbol, List.filled(CallBlock.size, 0), isolated: true),
  if (machine.usesProcess)
    LirData(processSymbol, List.filled(processBytes, 0), writable: true),
  if (module.allocate != null) statics.classTable(),
];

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
  if (module.stackOverflow != null) setStackLimit(start, system);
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
