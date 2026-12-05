import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'allocate.dart' show RegisterBank;
import 'arm64/assembler.dart';
import 'arm64/machine.dart';
import 'code.dart';
import 'function.dart';
import 'machine.dart';
import 'places.dart';
import 'roots.dart';
import 'stack_maps.dart';
import 'support.dart';
import 'x64/assembler.dart';
import 'x64/machine.dart';

/// What Linux starts in programs.
const linuxEntrySymbol = '.linuxEntry';

/// Translates a module to machine code, throwing `EmitUnsupported` where it
/// cannot.
///
/// [entry] is the function that a program starts with.
///
/// External functions are C functions taking and returning 64-bit words; their
/// convention agrees with the one used between functions here.
EmittedCode emitCode(
  LirModule module, {
  Target target = .macosArm64,
  String? entry,
}) {
  verifyModule(module);
  checkSupported(module);
  final externals = {for (final external in module.externals) external.name};
  final armStubs = <String, int>{};
  final machine = switch (target.architecture) {
    .arm64 => Arm64Machine(Arm64Assembler(), armStubs),
    .x64 => X64Machine(X64Assembler(), Set.of(externals)),
  };
  final isolate = _isolateData(module);
  machine.assembler.isolated = isolate.offsets;
  final functions = <String, int>{textSymbol: 0};
  final maps = <StackMap>[], targets = <ThrowTarget>[];
  final places = <(int, LirPlace)>[];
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
    maps.addAll(emitter.stackMaps);
    places.addAll(emitter.places);
    targets.addAll(emitter.throwTargets);
  }
  _nativeEntries(module, target, entry, functions, machine, externals);
  final text = machine.assembler.finish();
  if (machine.assembler case X64Assembler assembler) {
    _relocate(assembler.finalOffset, functions, maps, targets, places);
  }
  final data = {
    ..._constants(module),
    if (_uses(module, stackMapSymbol))
      stackMapSymbol: encodeStackMaps(
        maps,
        arm: target.architecture == .arm64,
        preserved:
            machine.registers.values[RegisterBank.word]!.preserved.length,
      ),
    if (_uses(module, handlerSymbol))
      handlerSymbol: encodeThrowTargets(targets),
    if (_uses(module, placesSymbol)) placesSymbol: encodePlaces(places),
  };
  final tables = {
    for (final table in module.tables) table.name: table.functions,
  };
  final objects = _objects(module, isolate.object, target.system);
  return EmittedCode(
    text,
    functions,
    machine.assembler.relocations,
    externals: externals,
    data: data,
    tables: tables,
    objects: objects,
    includesBuildId: _uses(module, buildIdSymbol),
    stackMaps: maps,
    throwTargets: targets,
    exports: {for (final name in module.exports.keys) name: _exported(name)},
    architecture: target.architecture,
  );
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
  Map<String, int> functions,
  List<StackMap> maps,
  List<ThrowTarget> targets,
  List<(int, LirPlace)> places,
) {
  functions.updateAll((_, pc) => offset(pc));
  for (var i = 0; i < maps.length; i++) {
    maps[i] = maps[i].at(offset(maps[i].returnOffset));
  }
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
Map<String, Uint8List> _constants(LirModule module) => {
  for (final data in module.data)
    if (!data.writable) data.name: data.bytes,
};

/// The objects of [module] that exist from the start, with [isolate], the data
/// of the first isolate, if there is any.
Map<String, EmittedObject> _objects(
  LirModule module,
  EmittedObject? isolate,
  OperatingSystem system,
) => {
  for (final data in module.data)
    if (data.writable && !data.isolated)
      data.name: EmittedObject(data.bytes, const {}, writable: true),
  isolateSymbol: ?isolate,
  for (final object in module.statics)
    if (!object.isolated)
      object.name: EmittedObject(
        object.bytes,
        object.references,
        writable: object.writable,
        packDartConstant: system == .macos && object.isDartConstant,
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
({Map<String, int> offsets, EmittedObject? object}) _isolateData(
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
        : EmittedObject(bytes, references, writable: true),
  );
}

void _nativeEntries(
  LirModule module,
  Target target,
  String? entry,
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
  if (entry != null && target.system == .linux) {
    functions[linuxEntrySymbol] = machine.offset;
    machine.emitLinuxEntry(entry);
    externals.add(linuxMainSymbol);
  }
  if (externals.remove(callNativeSymbol)) {
    functions[callNativeSymbol] = machine.offset;
    machine.emitNativeCall();
  }
}
