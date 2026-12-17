import 'dart:typed_data';

import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'arm64/machine.dart';
import 'code.dart';
import 'function.dart';
import 'machine.dart';
import 'places.dart';
import 'roots.dart';
import 'stack_maps.dart';
import 'support.dart';
import 'x64/machine.dart';

typedef EmittedCode = ({NativeObject object, String? entry, int owned});

/// Emit the caller first so its relocations select the Dart functions.
EmittedCode emitCode(
  LirModule module, {
  Target target = .macosArm64,
  EmitDart? compiler,
  String? entry,
  SsaCodeContract? contract,
}) {
  assert(verifyModule(module));
  checkSupported(module);
  final externals = {for (final external in module.externals) external.name};
  final armStubs = <String, int>{};
  final machine = switch (target.architecture) {
    .arm64 => Arm64Machine(Arm64Assembler(), armStubs),
    .x64 => X64Machine(X64Assembler()),
  };
  final isolate = _isolateData(module);
  machine.isolated = isolate.offsets;
  final functions = <String, int>{textSymbol: 0};
  final targets = <ThrowTarget>[];
  final places = <(int, CallPlace)>[];
  final fixed = fixedRoots(module);

  if (machine is Arm64Machine) {
    _emitArm64DispatchStubs(module, machine, armStubs);
    functions.addAll(armStubs);
  }
  for (final function in module.functions) {
    if (armStubs.containsKey(function.name)) continue;
    functions[function.name] = machine.offset;
    if (function.dispatchStub case final dispatch?) {
      machine.emitDispatchStub(dispatch);
      continue;
    }
    final emitter = FunctionEmitter(function, machine, fixed)..emit();
    places.addAll(emitter.places);
    targets.addAll(emitter.throwTargets);
  }
  _nativeEntries(module, functions, machine, externals);
  final code = machine.assembler.finish(functions);
  if (code.finalOffset case final offset?) {
    _relocate(offset, targets, places);
  }
  final selected = compiler?.call(
    code.text,
    isolated: isolate.offsets,
    everyAllocation: module.heap?.everyAllocation ?? false,
    contract: contract,
  );
  final owned = selected?.fragments.length ?? 0;
  if (selected != null) externals.addAll(selected.imports);
  final image = assembleProgram(
    target,
    (fragments: selected?.fragments ?? [], imports: externals),
    entry: entry,
    prefix: code.text,
    heap: module.heap,
    contract: contract,
    isolated: isolate.offsets,
    anchor: textSymbol,
  );
  final object = NativeObject(
    image.text,
    externals: externals,
    constants: _constants(module, targets, places)..addAll(image.constants),
    zeroFill: image.zeroFill,
    tables: {for (final t in module.tables) t.name: t.functions},
    objects: _objects(module, isolate.object, target.system),
    buildIdSymbol: _uses(module, buildIdSymbol) ? buildIdSymbol : null,
    textSymbol: textSymbol,
    exports: {for (final name in module.exports.keys) name: _exported(name)},
  );
  return (object: object, entry: image.entry, owned: owned);
}

/// Gives ARM64 calls their dispatch targets before choosing a call form.
void _emitArm64DispatchStubs(
  LirModule module,
  Arm64Machine machine,
  Map<String, int> stubs,
) {
  for (final function in module.functions) {
    if (function.dispatchStub case final stub?) {
      stubs[function.name] = machine.offset;
      machine.emitDispatchStub(stub);
    }
  }
}

/// Updates code addresses after the assembler has chosen branch widths.
void _relocate(
  int Function(int) offset,
  List<ThrowTarget> targets,
  List<(int, CallPlace)> places,
) {
  for (var i = 0; i < targets.length; i++) {
    final handler = targets[i];
    targets[i] = ThrowTarget(
      offset(handler.returnOffset),
      offset(handler.target),
    );
  }
  for (var i = 0; i < places.length; i++) {
    final (pc, place) = places[i];
    places[i] = (offset(pc), place);
  }
}

/// The bytes of [module] that never change.
Map<String, Uint8List> _constants(
  LirModule module,
  List<ThrowTarget> targets,
  List<(int, CallPlace)> places,
) => {
  for (final data in module.data)
    if (!data.writable) data.name: data.bytes,
  if (_uses(module, handlerSymbol)) handlerSymbol: encodeThrowTargets(targets),
  if (_uses(module, placesSymbol)) placesSymbol: encodePlaces(places),
};

/// The objects of [module] that exist from the start, with [isolate], the data
/// of the first isolate, if there is any.
Map<String, DataFragment> _objects(
  LirModule module,
  DataFragment? isolate,
  OperatingSystem system,
) => {
  for (final data in module.data)
    if (data.writable && !data.isolated)
      data.name: DataFragment(data.bytes, const {}, writable: true),
  isolateSymbol: ?isolate,
  for (final object in module.statics)
    if (!object.isolated)
      object.name: DataFragment(
        object.bytes,
        object.references,
        writable: object.writable,
        alignment: system == .macos && object.isDartConstant ? 8 : 16,
        spacing: 16,
      ),
};

/// The function that C calls for what is called [name].
String _exported(String name) => '.exported.$name';

bool _uses(LirModule module, String symbol) => module.functions.any(
  (function) => function.blocks.any(
    (block) => block.instructions.any(
      (instruction) =>
          instruction is SymbolAddress && instruction.symbol == symbol,
    ),
  ),
);

/// The data that each isolate has a copy of, in one object, and where each
/// symbol of it is there.
({Map<String, int> offsets, DataFragment? object}) _isolateData(
  LirModule module,
) {
  final (:bytes, :references, :offsets) = isolateData(
    module.data,
    module.statics,
  );
  return (
    offsets: offsets,
    object: offsets.isEmpty
        ? null
        : DataFragment(bytes, references, writable: true),
  );
}

void _nativeEntries(
  LirModule module,
  Map<String, int> functions,
  Machine machine,
  Set<String> externals,
) {
  if (functions.containsKey(callbackEntrySymbol)) {
    functions[callbacksSymbol] = machine.offset;
    machine.emitCallbacks();
  }
  for (final MapEntry(key: symbol, value: target) in module.entries.entries) {
    functions[symbol] = machine.offset;
    machine.emitExport(target);
  }
  for (final MapEntry(key: name, value: target) in module.exports.entries) {
    functions[_exported(name)] = machine.offset;
    machine.emitExport(target);
  }
  if (externals.remove(callNativeSymbol)) {
    functions[callNativeSymbol] = machine.offset;
    machine.emitNativeCall();
  }
}
