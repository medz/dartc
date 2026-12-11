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

/// Bounds the frames an allocation or a remembered store adds: every heap
/// service at once. The system calls they make cannot reenter Dart.
int heapFrameBound() => heapServices(
  _pages,
  anchor: '',
  everyAllocation: false,
  remembers: true,
).map(integerFrameBound).fold(0, (a, b) => a + b);

String serviceSymbol(Declaration d) =>
    d.library == 'libSystem' ? d.name : '${d.library}.${d.name}';

/// An executable's bytes and how many functions it holds.
typedef CommandImage = ({Uint8List bytes, int functions});

/// A closed program whose only observable argument-list property is length.
/// LC_MAIN supplies a C int argc and char **argv. The executable name, when
/// present, is the first argument.
CommandImage linkCommand(
  List<Fragment> functions,
  Declaration main,
  String Function(Declaration) symbolOf, {
  required String identifier,
  required bool namesFunctions,
  required bool needsCount,
  required int? lineBytes,
  required Map<String, String> literals,
  int bindingBytes = 0,
  Map<int, HeapLayout>? layouts,
  bool collectsAlways = false,
}) {
  const start = (library: 'dartc:macos', name: 'start');
  const entry = 'dartc.start';
  final heap = layouts != null;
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
    if (heap) ..._heapServices(called, entry, collectsAlways: collectsAlways),
  ];
  final imports = <String>{};
  String nativeSymbol(Declaration target) {
    if (target.library == 'libSystem') imports.add(target.name);
    return serviceSymbol(target);
  }

  final wrapped = needsCount || heap;
  final text = linkArm64Text(TextSection(Uint8List(0), const {}, const []), [
    if (wrapped)
      compileFunction(
        _commandEntry(start, main, needsCount: needsCount, heap: heap),
        entry,
        symbolOf,
      ),
    ...functions,
    for (final helper in helpers)
      compileFunction(helper, serviceSymbol(helper.declaration), nativeSymbol),
  ]);
  final refs = text.addresses.map((a) => a.symbol).toSet();
  final bytes = writeCommandImage(
    text,
    imports: imports.toList(),
    identifier: identifier,
    namesFunctions: namesFunctions,
    entry: wrapped ? entry : symbolOf(main),
    constants: {
      for (final e in literals.entries)
        if (refs.contains(e.value)) e.value: textConstant(e.key),
      if (layouts != null) ...{
        heapLayouts: _layoutTable(layouts),
        heapSafepoints: _safepointTable(text, text.symbols[entry]!),
      },
    },
    zeroFill: {
      if (heap) heapState: heapStateBytes,
      if (hookWritable) consoleHookSlot: 8,
      if (bindingBytes != 0) bindingData: bindingBytes,
    },
  );
  return (bytes: bytes, functions: text.symbols.length);
}

/// Passes the argument count when main needs it. With a heap, the entry
/// records where stack walks stop, and does not tail call so that its frame
/// stays below main's.
LirFunction _commandEntry(
  Declaration start,
  Declaration main, {
  required bool needsCount,
  required bool heap,
}) {
  final builder = WordBuilder(start);
  final block = builder.block(2);
  if (heap) startHeap(block);
  final zero = block.number(0);
  final arguments = <ValueId>[];
  if (needsCount) {
    final argc = block.add(ZeroExtendI32(block.parameters.first));
    final count = block.add(AddI64(argc, block.number(-1)));
    final negative = block.add(SignedLessI64(count, zero));
    arguments.add(block.add(SelectI64(negative, zero, count)));
  }
  final result = block.add(CallDirect(main, arguments));
  block.end = Return(heap ? zero : result);
  return builder.finish();
}

/// The heap services, with the barrier only when a store calls it.
List<LirFunction> _heapServices(
  Set<String> called,
  String entry, {
  required bool collectsAlways,
}) => heapServices(
  _pages,
  anchor: entry,
  everyAllocation: collectsAlways,
  remembers: called.contains(serviceSymbol(rememberStore)),
);

const _pages = (
  map: (library: 'libSystem', name: 'mmap'),
  abort: (library: 'libSystem', name: 'abort'),
  anonymous: 0x1000, // MAP_ANON
);

/// A 32-bit offset per class tag to the object's words and its count of
/// reference fields, followed by their slots.
Uint8List _layoutTable(Map<int, HeapLayout> layouts) {
  final tags = layouts.keys.fold(0, (a, b) => a > b ? a : b) + 1;
  final words = <int>[for (var i = 0; i < tags; i++) 0];
  for (final MapEntry(key: tag, value: layout) in layouts.entries) {
    words[tag] = 4 * words.length;
    words.addAll([
      layout.words,
      layout.references.length,
      ...layout.references,
    ]);
  }
  return _words32(words);
}

/// A count, the sorted return addresses relative to [anchor], where each
/// address's slots start and end, then the slot distances.
Uint8List _safepointTable(TextSection text, int anchor) {
  final points = [...text.safepoints]
    ..sort((a, b) => a.offset.compareTo(b.offset));
  final starts = <int>[0];
  for (final point in points) {
    starts.add(starts.last + point.slots.length);
  }
  return _words32([
    points.length,
    for (final point in points) point.offset - anchor,
    ...starts,
    for (final point in points) ...point.slots,
  ]);
}

Uint8List _words32(List<int> words) {
  final data = ByteData(4 * words.length);
  for (final (i, word) in words.indexed) {
    data.setUint32(4 * i, word, .little);
  }
  return data.buffer.asUint8List();
}
