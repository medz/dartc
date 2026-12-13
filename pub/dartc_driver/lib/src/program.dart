part of '../dartc_driver.dart';

/// Bounds the frames an allocation or a remembered store adds: every heap
/// service at once. The system calls they make cannot reenter Dart.
int _heapFrameBound() => heapServices(
  _pages(linux: false),
  anchor: '',
  everyAllocation: false,
  remembers: true,
).map(integerFrameBound).fold(0, (a, b) => a + b);

String _serviceSymbol(Declaration d) =>
    d.library == 'libc' ? d.name : '${d.library}.${d.name}';

/// An executable's bytes and how many functions it holds.
typedef CommandImage = ({Uint8List bytes, int functions});

const _start = (library: 'dartc', name: 'start');
final _entry = _serviceSymbol(_start);

List<LirFunction> _helpers(
  Target target,
  Set<String> called,
  int? lineBytes,
  bool heap,
  bool collectsAlways,
) => [
  if (called.contains(_serviceSymbol(decimalText))) formatDecimal(),
  if (called.contains(_serviceSymbol(consoleLine)))
    writeConsoleLine(lineBytes, linux: target.system == .linux),
  for (final accessor in [getConsoleHook, setConsoleHook])
    if (called.contains(_serviceSymbol(accessor)))
      consoleHook(
        accessor,
        writable: called.contains(_serviceSymbol(setConsoleHook)),
      ),
  if (heap)
    ...heapServices(
      _pages(linux: target.system == .linux),
      anchor: _entry,
      everyAllocation: collectsAlways,
      remembers: called.contains(_serviceSymbol(rememberStore)),
    ),
];

/// A closed program whose only observable argument-list property is length.
/// The C entry receives a C int argc and char **argv. The executable name, when
/// present, is the first argument.
CommandImage _linkCommand(
  Target target,
  List<Fragment> functions,
  Declaration main,
  String Function(Declaration) symbolOf, {
  required Set<String> imports,
  required String identifier,
  required bool namesFunctions,
  required bool needsCount,
  required int? lineBytes,
  required Map<String, String> literals,
  int bindingBytes = 0,
  Map<int, HeapLayout>? layouts,
  bool collectsAlways = false,
}) {
  final heap = layouts != null;
  final called = {
    for (final f in functions)
      for (final r in f.relocations) r.symbol,
  };
  final hookWritable = called.contains(_serviceSymbol(setConsoleHook));
  final helpers = _helpers(target, called, lineBytes, heap, collectsAlways);
  Fragment compile(LirFunction fn) =>
      _compileFunction(target, fn, _serviceSymbol(fn.declaration), (id) {
        if (id.library == 'libc') imports.add(id.name);
        return symbolOf(id);
      });

  final ignoreBrokenPipes =
      target.system == .linux && called.contains(_serviceSymbol(consoleLine));
  final wrapped = needsCount || heap || ignoreBrokenPipes;
  final start = wrapped ? _entry : symbolOf(main);
  final textFragments = [
    if (wrapped)
      compile(
        _commandEntry(
          main,
          needsCount: needsCount,
          heap: heap,
          ignoreBrokenPipes: ignoreBrokenPipes,
        ),
      ),
    ...functions,
    ...helpers.map(compile),
  ];
  final (:wrapper, :storage) = _startup(target, start, functions);
  if (wrapper != null) textFragments.add(wrapper);
  final text = TextSection.assemble(textFragments);
  final refs = {for (final r in text.relocations) r.symbol};
  final bytes = linkNativeExecutable(
    NativeObject(
      text,
      alignment: 8,
      externals: imports,
      constants: {
        for (final e in literals.entries)
          if (refs.contains(e.value)) e.value: textConstant(e.key),
        if (layouts != null) ...{
          heapLayouts: _layoutTable(layouts),
          heapSafepoints: _safepointTable(text, text.symbols[_entry]!),
        },
      },
      zeroFill: {
        if (heap) heapState: heapStateBytes,
        if (hookWritable) consoleHookSlot: 8,
        if (bindingBytes != 0) bindingData: bindingBytes,
        ...storage,
      },
    ),
    target,
    identifier: identifier,
    namesFunctions: namesFunctions,
    entry: wrapper?.symbol ?? start,
  );
  return (bytes: bytes, functions: text.symbols.length);
}

/// Passes the argument count when main needs it. With a heap, the entry
/// records where stack walks stop, and does not tail call so that its frame
/// stays below main's.
LirFunction _commandEntry(
  Declaration main, {
  required bool needsCount,
  required bool heap,
  required bool ignoreBrokenPipes,
}) {
  final builder = WordBuilder(_start);
  final block = builder.block(2);
  if (ignoreBrokenPipes) {
    const signal = (library: 'libc', name: 'signal');
    const sigpipe = 13, ignore = 1;
    block.add(
      CallDirect(signal, [block.number(sigpipe), block.number(ignore)]),
    );
  }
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

PageServices _pages({required bool linux}) => (
  map: (library: 'libc', name: 'mmap'),
  abort: (library: 'libc', name: 'abort'),
  anonymous: linux ? 0x20 : 0x1000, // MAP_ANONYMOUS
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
