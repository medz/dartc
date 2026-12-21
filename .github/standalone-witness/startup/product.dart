import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_aarch64/dartc_aarch64.dart' as arm;
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

LirFunction words(String name) {
  final f = WordBuilder((library: 'words', name: name));
  final b = f.block(3);
  final [x, y, z] = b.parameters;
  final p = b.add(MulI64(x, y));
  final total = b.add(switch (name) {
    'left' => AddI64(p, z),
    'alias' => AddI64(p, x),
    'sub' => SubI64(z, p),
    _ => AddI64(z, p),
  });
  final value = switch (name) {
    'low' => b.add(AndI64(total, b.number(0xffffffff))),
    'live' => b.add(AddI64(total, p)),
    _ => total,
  };
  b.end = Return(value);
  return f.finish();
}

void main(List<String> args) {
  final [name, root] = args;
  final cases = {
    'parse': parseCommandInteger(),
    for (final k in ['left', 'right', 'sub', 'low', 'alias', 'live'])
      k: words(k),
  };
  final fragments = <Fragment>[];
  for (final MapEntry(key: k, value: f) in cases.entries) {
    verifyLir(f, libraryServices);
    final symbol = '${name}_$k';
    final frag = arm.compileFunction(f, symbol, (d) => d.name);
    if (frag.relocations.isNotEmpty) throw StateError('unexpected relocation');
    print('$symbol ${frag.code.length}');
    if (k == 'parse') File('$root/$name.arm64.bin').writeAsBytesSync(frag.code);
    fragments.add(frag);
  }
  final obj = NativeObject(
    TextSection.assemble(fragments),
    exports: {for (final f in fragments) f.symbol: f.symbol},
  );
  File('$root/$name.o').writeAsBytesSync(switch (Abi.current()) {
    Abi.linuxArm64 => writeElfObject(obj, ElfMachine.arm64),
    Abi.macosArm64 => writeMachoObject(obj),
    _ => throw UnsupportedError('requires native ARM64'),
  });
}
