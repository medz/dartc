import 'dart:typed_data';

import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'arm64/machine.dart';
import 'code.dart';
import 'function.dart';
import 'machine.dart';
import 'places.dart';
import 'stack_maps.dart';
import 'support.dart';
import 'x64/machine.dart';

typedef EmittedCode = ({NativeObject object, String? entry, int owned});

/// Emit the caller first so its relocations select the Dart functions.
Future<EmittedCode> emitCode(
  LirModule module, {
  Target target = .macosArm64,
  EmitDart? compiler,
  String? entry,
  SsaCodeContract? contract,
}) async {
  late final verifier = LirVerifier();
  final support = Support();
  final armStubs = <String, int>{}, isolate = module.isolate;
  final calls = compiler?.sites(() => module.heap, isolate.offsets);
  final machine = switch (target.architecture) {
    .arm64 => Arm64Machine(Arm64Assembler(calls), armStubs),
    .x64 => X64Machine(X64Assembler(calls)),
  };
  machine.isolated = isolate.offsets;
  final functions = <String, int>{textSymbol: 0};
  final targets = <ThrowTarget>[];
  final places = <(int, CallPlace)>[];

  await for (final function in module.functions) {
    assert(verifier.check(function));
    support.check(function);
    functions[function.name] = machine.offset;
    if (function.dispatchStub case final dispatch?) {
      armStubs[function.name] = machine.offset;
      machine.emitDispatchStub(dispatch);
      continue;
    }
    final emitter = FunctionEmitter(function, machine)..emit();
    places.addAll(emitter.places);
    targets.addAll(emitter.throwTargets);
  }
  assert(verifier.finish(module));
  support.finish(module.externals);
  final externals = {for (final external in module.externals) external.name};
  _nativeEntries(module, functions, machine, externals);
  final code = machine.assembler.finish(functions);
  if (code.finalOffset case final offset?) {
    _relocate(offset, targets, places);
  }
  final selected = await compiler?.call(
    code.text,
    isolated: isolate.offsets,
    heap: module.heap,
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
  final referenced = code.text.relocations.map((r) => r.symbol);
  final object = NativeObject(
    image.text,
    externals: externals,
    constants: _constants(module, referenced, targets, places)
      ..addAll(image.constants),
    zeroFill: image.zeroFill,
    tables: {for (final t in module.tables) t.name: t.functions},
    objects: _objects(module, target.system),
    buildIdSymbol: referenced.contains(buildIdSymbol) ? buildIdSymbol : null,
    textSymbol: textSymbol,
    exports: {for (final name in module.exports.keys) name: _exported(name)},
  );
  return (object: object, entry: image.entry, owned: owned);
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
  Iterable<String> referenced,
  List<ThrowTarget> targets,
  List<(int, CallPlace)> places,
) => {
  for (final data in module.data)
    if (!data.writable) data.name: data.bytes,
  if (referenced.contains(handlerSymbol))
    handlerSymbol: encodeThrowTargets(targets),
  if (referenced.contains(placesSymbol)) placesSymbol: encodePlaces(places),
};

/// The objects of [module] that exist from the start, with the data
/// of the first isolate, if there is any.
Map<String, DataFragment> _objects(LirModule module, OperatingSystem system) =>
    {
      for (final data in module.data)
        if (data.writable && !data.isolated)
          data.name: DataFragment(data.bytes, const {}, writable: true),
      if (module.isolate.offsets.isNotEmpty)
        isolateSymbol: DataFragment(
          module.isolate.bytes,
          module.isolate.references,
          writable: true,
        ),
      for (final object in module.statics)
        if (!object.isolated)
          object.name: DataFragment(
            object.bytes,
            object.references,
            writable: false,
            alignment: system == .macos && object.isDartConstant ? 8 : 16,
            spacing: 16,
          ),
    };

/// The function that C calls for what is called [name].
String _exported(String name) => '.exported.$name';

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
