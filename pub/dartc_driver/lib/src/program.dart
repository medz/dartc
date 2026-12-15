part of '../dartc_driver.dart';

/// Include each optional root source, trace step and release on the
/// longest call path. Varying offsets and layout counts are data.
Map<Declaration, int> _heapFrameBounds({required bool mixed}) {
  final services = heapServices(
    _pages(linux: false),
    anchor: '',
    everyAllocation: false,
    remembers: true,
    roots: mixed
        ? const HeapRoots(globals: '', count: 1, suspended: '', untyped: true)
        : const HeapRoots(),
    entries: {nextAttachment, registerResource, allocateBytes},
    layouts: [
      // Include distinct widths and the multiword occupancy loop.
      HeapLayout(5, [0]),
      HeapLayout(3, [2], weak: WeakFields.property(0, 1)),
      if (!mixed) HeapLayout(5, [0, 1], weak: WeakFields.event(2, 3, 4)),
      if (mixed) HeapLayout(0, [], stride: 8),
      HeapLayout(0, [], stride: 1),
      HeapLayout(6, [], weak: resourceFields),
    ],
  );
  return callFrameBounds(
    services,
    indirectBytes: 0,
    frameBytes: wordServiceFrameBound,
  );
}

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
  InitialGrant? grant,
  FrameUses? frames,
  String anchor,
  Iterable<HeapLayout> layouts,
  bool collectsAlways,
) => [
  if (called.contains(_serviceSymbol(decimalText))) formatDecimal(),
  if (called.contains(_serviceSymbol(decimalLine)))
    writeDecimalLine(linux: target.system == .linux),
  if (called.contains(_serviceSymbol(argumentAt))) readArgument(),
  if (called.contains(_serviceSymbol(parseArgument))) parseCommandInteger(),
  if (called.contains(_serviceSymbol(commandError)))
    failCommand(
      resources: called.contains(_serviceSymbol(closeResourcesAtExit)),
    ),
  if (called.contains(_serviceSymbol(findProperty))) propertySearch(),
  if (called.contains(_serviceSymbol(detachEvents))) eventRemoval(),
  if (called.contains(_serviceSymbol(consoleLine)))
    writeConsoleLine(lineBytes, linux: target.system == .linux),
  for (final accessor in [getConsoleHook, setConsoleHook])
    if (called.contains(_serviceSymbol(accessor)))
      consoleHook(
        accessor,
        writable: called.contains(_serviceSymbol(setConsoleHook)),
      ),
  if (frames != null)
    ..._managedServices(
      target,
      null,
      called,
      anchor,
      frames: frames,
      layouts: layouts,
      collectsAlways: collectsAlways,
      grant: grant,
    ),
];

enum _Arguments() {
  unused,
  count,
  vector,
}

(LirFunction?, Set<String>) _commandServices(
  List<Fragment> functions,
  Map<int, HeapLayout>? layouts,
  Set<String> imports,
  Declaration main,
  Target target,
  _Arguments mode,
) {
  final events = layouts?.values.any((c) => c.weak?.dartEvent == true) ?? false;
  final called = {
    if (events) _serviceSymbol(nextAttachment),
    for (final f in functions)
      for (final r in f.relocations) r.symbol,
  };
  for (final symbol in [nativeAllocate.name, nativeFree.name]) {
    if (called.contains(symbol)) imports.add(symbol);
  }
  if (called.contains(_serviceSymbol(registerResource))) {
    called.add(_serviceSymbol(closeResourcesAtExit));
  }
  final command = _commandEntry(
    main,
    target,
    called,
    mode: mode,
    events: events,
  );
  return (command, called);
}

Fragment _compileService(
  Target target,
  LirFunction fn,
  Set<String> imports,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
}) => _compileFunction(target, fn, _serviceSymbol(fn.declaration), (id) {
  if (id.library == 'libc') imports.add(id.name);
  return symbolOf(id);
}, isolated: isolated);

/// A closed command with borrowed arguments.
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
  required _Arguments mode,
  required int? lineBytes,
  required InitialGrant? grant,
  required Map<String, String> literals,
  int bindingBytes = 0,
  SsaCodeContract? contract,
  Map<int, HeapLayout>? layouts,
  bool collectsAlways = false,
}) {
  final (command, called) = _commandServices(
    functions,
    layouts,
    imports,
    main,
    target,
    mode,
  );
  Fragment compile(LirFunction fn) =>
      _compileService(target, fn, imports, symbolOf);
  final entry = command == null ? null : compile(command);
  final heap = _commandHeap(entry, functions, layouts?.values, collectsAlways);
  final helpers = _helpers(
    target,
    called,
    lineBytes,
    grant,
    heap.frames,
    heap.anchor,
    layouts?.values ?? const [],
    collectsAlways,
  );
  final start = entry == null ? symbolOf(main) : _entry;
  final (:wrapper, :storage) = _startup(target, start, functions);
  final text = TextSection.assemble(
    [?entry, ...functions, ...helpers.map(compile), ?wrapper],
    privateFunctions: {
      for (final f in functions)
        if (f.symbol != start) f.symbol,
    },
  );
  final refs = {for (final r in text.relocations) r.symbol};
  final constants = {
    for (final e in literals.entries)
      if (refs.contains(e.value)) e.value: textConstant(e.key),
    if (layouts != null)
      ..._heapConstants(text, target, layouts, heap.frames!, heap.anchor),
  };
  final state = refs.contains(heapState) ? heap.bytes : 0;
  contract?._recordHeap(constants, state);
  final bytes = linkNativeExecutable(
    NativeObject(
      text,
      alignment: 8,
      externals: imports,
      constants: constants,
      zeroFill: {
        if (state != 0) heapState: state,
        if (called.contains(_serviceSymbol(setConsoleHook))) consoleHookSlot: 8,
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

/// Pass the count or the borrowed vector as needed, and install SIGPIPE policy.
LirFunction? _commandEntry(
  Declaration main,
  Target target,
  Set<String> called, {
  required _Arguments mode,
  required bool events,
}) {
  final ignoreBrokenPipes =
      target.system == .linux &&
      (called.contains(_serviceSymbol(consoleLine)) ||
          called.contains(_serviceSymbol(decimalLine)));
  final resources = called.contains(_serviceSymbol(closeResourcesAtExit));
  if (mode == .unused && !ignoreBrokenPipes && !events && !resources) {
    return null;
  }
  final builder = WordBuilder(_start);
  final block = builder.block(2);
  if (ignoreBrokenPipes) {
    const signal = (library: 'libc', name: 'signal');
    const sigpipe = 13, ignore = 1;
    block.add(
      CallDirect(signal, [block.number(sigpipe), block.number(ignore)]),
    );
  }
  final zero = block.number(0);
  final arguments = <ValueId>[];
  if (mode != .unused) {
    final argc = block.add(ZeroExtendI32(block.parameters.first));
    final count = block.add(AddI64(argc, block.number(-1)));
    final negative = block.add(SignedLessI64(count, zero));
    final length = block.add(SelectI64(negative, zero, count));
    if (mode == .vector) {
      final list = block.add(StackSpace(16));
      block.add(StoreWord(list, length, .word));
      block.add(
        StoreWord(list, block.offset(block.parameters.last, 8), .word, 8),
      );
      arguments.add(list);
    } else {
      arguments.add(length);
    }
  }
  final result = block.add(CallDirect(main, arguments));
  final end = events ? deliverEvents(builder, block) : block;
  if (resources) end.add(CallDirect(closeResourcesAtExit, []));
  end.end = Return(result);
  return builder.finish();
}

PageServices _pages({required bool linux}) => (
  map: (library: 'libc', name: 'mmap'),
  abort: (library: 'libc', name: 'abort'),
  anonymous: linux ? 0x20 : 0x1000, // MAP_ANONYMOUS
);

Map<String, Uint8List> _heapConstants(
  TextSection text,
  Target target,
  Map<int, HeapLayout> layouts,
  FrameUses? frames,
  String anchor,
) => {
  if (text.relocations.any((r) => r.symbol == heapLayouts))
    heapLayouts: HeapLayout.encode(layouts),
  if (text.relocations.any((r) => r.symbol == heapSafepoints))
    heapSafepoints: _safepointTable(
      text,
      target,
      text.symbols[anchor]!,
      frames: frames,
    ),
};

({FrameUses? frames, String anchor, int bytes}) _commandHeap(
  Fragment? entry,
  List<Fragment> functions,
  Iterable<HeapLayout>? layouts,
  bool always,
) {
  // A dispatch from the command entry has its own return PC, before
  // the first Dart function. Include it when choosing the frame origin.
  final mapped = entry != null && entry.safepoints.isNotEmpty
      ? [entry, ...functions]
      : functions;
  final anchor = mapped.first.symbol;
  if (layouts == null) return (frames: null, anchor: anchor, bytes: 0);
  final frames = _frameUses(mapped);
  final storage = HeapStorage(layouts, everyAllocation: always, frames: frames);
  return (frames: frames, anchor: anchor, bytes: storage.bytes);
}

FrameUses _frameUses(List<Fragment> functions) {
  final uses = FrameUses();
  for (final f in functions) {
    for (final p in f.safepoints) {
      uses.include(p.slots, p.registers, p.saved);
    }
  }
  return uses;
}

Uint8List _safepointTable(
  TextSection text,
  Target target,
  int anchor, {
  FrameUses? frames,
}) {
  final table = FrameTable(target.architecture == .arm64 ? 4 : 1, uses: frames);
  for (final point in text.safepoints) {
    table.add(point.offset - anchor, point.slots, point.registers, point.saved);
  }
  return table.finish();
}
