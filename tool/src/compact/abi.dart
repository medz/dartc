import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'archive.dart';
import 'batch.dart';

/// Binds runtime intrinsics after the ordinary compiler has lowered the SDK.
/// Table entries remain standard native relocations when the release is linked.
final class CompactBindings(
  final LirModule module,
  final Map<String, String> runtime,
  final HostCode host,
  final Uint8List image,
  final List<LirSignature> signatures,
  final Target target,
) {
  final run = '.cold.resumeNative';
  final anchor = LirData('.coldIsolateAnchor', [0], isolated: true);
  late final ids = {for (final (i, n) in host.functions.keys.indexed) n: i};
  late final _names = host.symbols.values.toList();
  late final _kinds = Int32List(_names.length);
  late final _functions = {for (final f in module.functions) f.name: f};
  final _externals = <String>[], _wrappers = <LirFunction>[];
  static const _isolateBase = 0x40000000;

  LirFunction _entry(String name) => _functions[runtime[name]]!;

  void _classify() {
    final offsets = isolateData([
      ...module.data,
      anchor,
    ], module.statics).offsets;
    final local = offsets[anchor.name]!,
        externals = {for (final e in module.externals) e.name};
    for (final (i, n) in _names.indexed) {
      if (offsets[n] case final off?) {
        _kinds[i] = _isolateBase + off - local;
      } else if (externals.contains(n)) {
        _kinds[i] = -1 - _externals.length;
        _externals.add(n);
      }
    }
  }

  LirFunction _image() {
    final f = _entry('coldImageAddress'), b = LirBlock();
    b.end(
      Return(b.add(Convert(.ptrToInt, b.add(SymbolAddress('.coldEngine'))))),
    );
    return LirFunction(f.name, f.signature, [b]);
  }

  LirFunction _symbol() {
    final f = _entry('coldSymbol'), entry = LirBlock(f.signature.parameters);
    if (_names.isEmpty) {
      entry.end(Return(entry.add(ConstInt(0))));
      return LirFunction(f.name, f.signature, [entry]);
    }
    final local = LirBlock(),
        other = LirBlock(),
        iso = LirBlock(),
        outside = LirBlock();
    final pos = entry.add(
      IntBinary(.shl, entry.parameters[0], entry.add(ConstInt(2))),
    );
    final kind = entry.add(
      Load(.i32, entry.add(SymbolAddress('.coldKinds')), index: pos),
    );
    final zero = entry.add(ConstInt(0));
    entry.end(
      Branch(
        entry.add(Compare(.eq, kind, zero)),
        LirEdge(local),
        LirEdge(other),
      ),
    );
    final tab = local.add(SymbolAddress('.coldSymbols')),
        delta = local.add(Load(.i32, tab, index: pos));
    local.end(
      Return(local.add(Convert(.ptrToInt, local.add(PtrAdd(tab, delta))))),
    );
    other.end(
      Branch(
        other.add(Compare(.gt, kind, zero)),
        LirEdge(iso),
        LirEdge(outside),
      ),
    );
    final offset = iso.add(
      IntBinary(.sub, kind, iso.add(ConstInt(_isolateBase))),
    );
    iso.end(
      Return(
        iso.add(
          Convert(
            .ptrToInt,
            iso.add(PtrAdd(iso.add(SymbolAddress(anchor.name)), offset)),
          ),
        ),
      ),
    );
    final all = [entry, local, other, iso, outside];
    var block = outside;
    for (final (i, n) in _externals.indexed) {
      final yes = LirBlock(), next = LirBlock();
      all.addAll([yes, next]);
      block.end(
        Branch(
          block.add(Compare(.eq, kind, block.add(ConstInt(-1 - i)))),
          LirEdge(yes),
          LirEdge(next),
        ),
      );
      yes.end(Return(yes.add(Convert(.ptrToInt, yes.add(SymbolAddress(n))))));
      block = next;
    }
    block.end(Unreachable());
    return LirFunction(f.name, f.signature, all);
  }

  LirFunction _resume() {
    final common = _entry('coldExecuteEntry'),
        sig = LirSignature([.i64, .i64], .i64);
    final b = LirBlock(sig.parameters);
    final [id, words] = b.parameters;
    final ptr = b.add(Convert(.intToPtr, words));
    final gate = b.add(Load(.i64, ptr, offset: -8)),
        roots = b.add(Load(.i64, ptr, offset: -16));
    b.end(
      Return(
        b.add(Call(common.name, common.signature, [id, words, gate, roots])),
      ),
    );
    return LirFunction(run, sig, [b]);
  }

  LirFunction _dispatch() {
    final hostCall = _entry('coldHost');
    for (final (i, sig) in signatures.indexed) {
      final b = LirBlock(hostCall.signature.parameters);
      final [_, addr, words, head] = b.parameters;
      final ptr = b.add(Convert(.intToPtr, addr)),
          args = b.add(Convert(.intToPtr, words)),
          frame = b.add(Convert(.intToPtr, head));
      final callArgs = <LirValue>[];
      for (final (j, t) in sig.parameters.indexed) {
        final bits = b.add(Load(.i64, args, offset: j * 8));
        callArgs.add(switch (t) {
          .i64 => bits,
          .f64 => b.add(Convert(.intBitsToFloat, bits)),
          .ptr => b.add(Convert(.intToPtr, bits)),
          .ref => b.add(Convert(.intToRef, bits)),
        });
      }
      b.add(Store(.i64, frame, b.add(FrameAddress()), offset: 24));
      final c = b.add(CallIndirect(ptr, sig, callArgs));
      b.add(Store(.i64, frame, b.add(ConstInt(0)), offset: 24));
      final r = switch (sig.result) {
        null => b.add(ConstInt(0)),
        .i64 => c,
        .f64 => b.add(Convert(.floatBitsToInt, c)),
        .ptr => b.add(Convert(.ptrToInt, c)),
        .ref => b.add(Convert(.refToInt, c)),
      };
      b.end(Return(r));
      _wrappers.add(LirFunction('.cold.host.$i', hostCall.signature, [b]));
    }
    final b = LirBlock(hostCall.signature.parameters),
        tab = b.add(SymbolAddress('.coldHostAbi'));
    final at = b.add(IntBinary(.shl, b.parameters[0], b.add(ConstInt(2))));
    final delta = b.add(Load(.i32, tab, index: at)),
        ptr = b.add(PtrAdd(tab, delta));
    b.end(Return(b.add(CallIndirect(ptr, hostCall.signature, b.parameters))));
    return LirFunction(hostCall.name, hostCall.signature, [b]);
  }

  LirFunction _ordinal() {
    final f = _entry('coldOrdinal'),
        b = LirBlock(f.signature.parameters),
        yes = LirBlock(),
        no = LirBlock();
    final base = b.add(
      Convert(.ptrToInt, b.add(SymbolAddress(ids.keys.first))),
    );
    final delta = b.add(IntBinary(.sub, b.parameters[0], base));
    final stride = target.architecture == Architecture.arm64 ? 8 : 12;
    b.end(
      Branch(
        b.add(Compare(.ult, delta, b.add(ConstInt(stride * ids.length)))),
        LirEdge(yes),
        LirEdge(no),
      ),
    );
    final ordinal = yes.add(IntBinary(.div, delta, yes.add(ConstInt(stride))));
    yes.end(Return(yes.add(IntBinary(.add, ordinal, yes.add(ConstInt(1))))));
    no.end(Return(no.add(ConstInt(0))));
    return LirFunction(f.name, f.signature, [b, yes, no]);
  }

  LirModule lower() {
    _classify();
    final helper = _entry('coldBatch');
    final interpreter = _entry('coldExecuteEntry');
    final checksStack = module.functions.any((f) => f.checksStack && ids.containsKey(f.name));
    final fixed = {
      if (checksStack && !interpreter.checksStack)
        interpreter.name:LirFunction(interpreter.name, interpreter.signature,interpreter.blocks,
            checksStack:true, isEntered:interpreter.isEntered,takesIsolate:interpreter.takesIsolate),
      for (final f in [
        _image(),
        _symbol(),
        _dispatch(),
        _ordinal(),
        emitCompactBatch(helper, hasBindings: _names.isNotEmpty),
      ])
        f.name: f,
    };
    return LirModule(
      functions: [
        for (final f in module.functions) fixed[f.name] ?? f,
        _resume(),
        ..._wrappers,
      ],
      externals: module.externals,
      data: [
        ...module.data,
        anchor,
        LirData('.coldKinds', _kinds.buffer.asUint8List()),
        LirData('.coldEngine', image),
      ],
      statics: module.statics,
      tables: [
        ...module.tables,
        LirTable('.coldHostAbi', _wrappers.map((f) => f.name)),
        if (_names.isNotEmpty)
          LirTable('.coldSymbols', List.filled(_names.length, run)),
      ],
      exports: module.exports,
      entries: module.entries,
    );
  }

  EmittedCode relocate(EmittedCode code) => EmittedCode(
    code.text,
    code.functions,
    code.relocations,
    externals: code.externals,
    libraries: code.libraries,
    weakExternals: code.weakExternals,
    data: code.constants,
    tables: {
      ...code.tables,
      if (_names.isNotEmpty)
        '.coldSymbols': [
          for (final (i, n) in _names.indexed) _kinds[i] == 0 ? n : textSymbol,
        ],
    },
    objects: code.objects,
    stackMaps: code.stackMaps,
    throwTargets: code.throwTargets,
    exports: code.exports,
    architecture: code.architecture,
    alignment: code.alignment,
    includesBuildId: code.includesBuildId,
  );
}
