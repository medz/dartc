import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_ffi/dartc_ffi.dart'
    show NativeFloating, NativeInteger, NativeSignature, NativeType;
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

import 'src/console.dart';
import 'src/executable.dart';

export 'src/console.dart' show consoleFrameBound;

part 'src/library_object.dart';

String serviceSymbol(Declaration d) =>
    d.library == 'libSystem' ? d.name : '${d.library}.${d.name}';

/// A closed program whose only observable argument-list property is length.
/// LC_MAIN supplies a C int argc and char **argv. The executable name, when
/// present, is the first argument.
Uint8List linkCommand(
  List<Fragment> functions,
  Declaration main,
  String Function(Declaration) symbolOf, {
  required String identifier,
  required bool namesFunctions,
  required bool needsCount,
  required int? lineBytes,
  required Map<String, String> literals,
  int bindingBytes = 0,
}) {
  const start = (library: 'dartc:macos', name: 'start');
  const entry = 'dartc.start';
  final called = {
    for (final f in functions) ...[
      for (final call in f.calls) call.symbol,
      for (final address in f.addresses) address.symbol,
    ],
  };
  final hookWritable = called.contains(serviceSymbol(setConsoleHook));
  final helpers = [
    if (called.contains(serviceSymbol(decimalText))) formatDecimal(),
    if (called.contains(serviceSymbol(consoleLine)))
      writeConsoleLine(lineBytes),
    for (final accessor in [getConsoleHook, setConsoleHook])
      if (called.contains(serviceSymbol(accessor)))
        consoleHook(accessor, writable: hookWritable),
  ];
  final imports = <String>{};
  String nativeSymbol(Declaration target) {
    if (target.library == 'libSystem') imports.add(target.name);
    return serviceSymbol(target);
  }

  LirFunction commandEntry() {
    final builder = WordBuilder(start);
    final block = builder.block(2);
    final argc = block.add(ZeroExtendI32(block.parameters.first));
    final count = block.add(AddI64(argc, block.number(-1)));
    final zero = block.number(0);
    final negative = block.add(SignedLessI64(count, zero));
    final arguments = block.add(SelectI64(negative, zero, count));
    block.end = Return(block.add(CallDirect(main, [arguments])));
    return builder.finish();
  }

  final text = linkArm64Text(TextSection(Uint8List(0), const {}, const []), [
    if (needsCount) compileFunction(commandEntry(), entry, symbolOf),
    ...functions,
    for (final helper in helpers)
      compileFunction(helper, serviceSymbol(helper.declaration), nativeSymbol),
  ]);
  final refs = text.addresses.map((a) => a.symbol).toSet();
  return writeCommandImage(
    text,
    imports: imports.toList(),
    identifier: identifier,
    namesFunctions: namesFunctions,
    entry: needsCount ? entry : symbolOf(main),
    constants: {
      for (final e in literals.entries)
        if (refs.contains(e.value)) e.value: textConstant(e.key),
    },
    zeroFill: {
      if (hookWritable) consoleHookSlot: 8,
      if (bindingBytes != 0) bindingData: bindingBytes,
    },
  );
}
