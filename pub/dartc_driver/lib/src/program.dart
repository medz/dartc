part of '../dartc_driver.dart';

String _serviceSymbol(Declaration d) =>
    d.library == 'libc' ? d.name : '${d.library}.${d.name}';

/// An executable's bytes and how many functions it holds.
typedef CommandImage = ({Uint8List bytes, int functions});

const _start = (library: 'dartc', name: 'start');

List<LirFunction> _helpers(
  Target target,
  Set<String> called,
  int? lineBytes, {
  required bool direct,
  required bool local,
}) => [
  if (called.contains(_serviceSymbol(decimalText))) formatDecimal(),
  if (called.contains(_serviceSymbol(decimalLine)))
    writeDecimalLine(linux: target.system == .linux),
  if (called.contains(_serviceSymbol(parseArgument))) parseCommandInteger(),
  if (called.contains(_serviceSymbol(commandError)))
    failCommand(
      returnToOwner: direct,
      resources: called.contains(_serviceSymbol(closeResourcesAtExit)),
    ),
  if (called.contains(_serviceSymbol(readProperty)))
    propertyAccess(write: false),
  if (called.contains(_serviceSymbol(updateProperty)))
    propertyAccess(write: true, local: local),
  if (called.contains(_serviceSymbol(detachEvents))) eventRemoval(local: local),
  if (called.contains(_serviceSymbol(consoleLine)))
    writeConsoleLine(lineBytes, linux: target.system == .linux),
  for (final accessor in [getConsoleHook, setConsoleHook])
    if (called.contains(_serviceSymbol(accessor)))
      consoleHook(
        accessor,
        writable: called.contains(_serviceSymbol(setConsoleHook)),
      ),
];

enum _Arguments() {
  direct,
  unused,
  count,
  vector,
}

_Arguments _argumentsOf(Iterable<MirFunction> bodies, bool needsCount) {
  if (!needsCount) return .unused;
  for (final f in bodies) {
    for (final b in f.blocks) {
      if (b.definitions.any((d) => d.$2 is ArgumentAt)) return .vector;
    }
  }
  return .count;
}

(Fragment?, Set<String>, List<Fragment>) _commandServices(
  CompiledCode code,
  Map<int, HeapLayout>? layouts,
  Declaration main,
  Target target,
  _Arguments mode,
  int? lineBytes,
  Fragment Function(LirFunction) compile,
) {
  final events = layouts?.values.any((c) => c.weak?.dartEvent == true) ?? false;
  final called = {
    if (events) _serviceSymbol(nextAttachment),
    for (final f in code.fragments)
      for (final r in f.relocations) r.symbol,
  };
  for (final symbol in [nativeAllocate.name, nativeFree.name]) {
    if (called.contains(symbol)) code.imports.add(symbol);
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
  final entry = command == null ? null : compile(command);
  final bodies = [?entry, ...code.fragments];
  // Runtime helpers can also allocate. Include their calls and maps
  // before selecting the collector and its frame reader.
  final helpers = _helpers(
    target,
    called,
    lineBytes,
    direct: mode == .direct,
    local: layouts == null,
  );
  for (final helper in helpers) {
    final f = compile(helper);
    called.addAll(f.relocations.map((r) => r.symbol));
    bodies.add(f);
  }
  return (entry, called, bodies);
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

/// Link a closed command with borrowed arguments.
CommandImage _linkCommand(
  Target target,
  CompiledCode code,
  Declaration main,
  String Function(Declaration) symbolOf, {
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
  final (fragments: functions, :imports) = code;
  Fragment compile(LirFunction fn) =>
      _compileService(target, fn, imports, symbolOf);
  final (entry, called, bodies) = _commandServices(
    code,
    layouts,
    main,
    target,
    mode,
    lineBytes,
    compile,
  );
  final mapsEntry = entry != null && entry.safepoints.isNotEmpty;
  final anchor = (mapsEntry ? entry : functions.first).symbol;
  final heap = layouts == null
      ? null
      : _commandHeap(bodies, layouts.values, collectsAlways);
  if (heap != null) {
    bodies.addAll(
      _managedServices(target, heap, called, anchor, grant: grant).map(compile),
    );
  }
  final start = entry?.symbol ?? symbolOf(main);
  final (:wrapper, :storage) = _startup(target, start, functions);
  late final frames = _frameTable(target, heap?.frames);
  if (wrapper != null) bodies.add(wrapper);
  final text = TextSection.assemble(
    bodies,
    frames: heap == null ? null : (anchor: anchor, add: frames.add),
    privateFunctions: {
      for (final f in functions)
        if (f.symbol != start) f.symbol,
    },
  );
  called.addAll(text.relocations.map((r) => r.symbol));
  final constants = {
    for (final e in literals.entries)
      if (called.contains(e.value)) e.value: textConstant(e.key),
    if (layouts != null) ..._heapConstants(text, layouts, frames),
  };
  final state = called.contains(heapState) ? heap!.bytes : 0;
  contract?._recordHeap(constants, state);
  final image = NativeObject(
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
  );
  final bytes = linkNativeExecutable(
    image,
    target,
    identifier: identifier,
    namesFunctions: namesFunctions,
    entry: wrapper?.symbol ?? start,
  );
  return (bytes: bytes, functions: text.symbols.length);
}

/// The C entry receives int argc and char **argv. Exclude the executable
/// name when passing the count or the borrowed vector to the Dart entry.
LirFunction? _commandEntry(
  Declaration main,
  Target target,
  Set<String> called, {
  required _Arguments mode,
  required bool events,
}) {
  if (mode == .direct) return null;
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
  final arguments = _commandArguments(block, mode, ignoreBrokenPipes);
  final result = block.add(CallDirect(main, arguments));
  final end = events ? deliverEvents(builder, block) : block;
  if (resources) end.add(CallDirect(closeResourcesAtExit, []));
  end.end = Return(result);
  return builder.finish();
}

List<ValueId> _commandArguments(
  WordBlock block,
  _Arguments mode,
  bool ignoreBrokenPipes,
) {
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
  return arguments;
}

/// Fuse the only command loop with its sink. The owner retains all calls
/// and argv checks. No other work or callbacks can observe pending bytes.
({
  LirFunction entry,
  Map<Declaration, MirFunction> producers,
  Map<Declaration, int> arities,
})?
lineCommand(CallInputs inputs, {required bool linux, required bool vector}) {
  final root = inputs.roots.singleOrNull;
  if (root == null) return null;
  final owner = inputs[root]!;
  final loop = repeatedCall(owner);
  if (loop == null) return null;
  final producers = decimalProducers(inputs, owner, loop.call.target);
  if (producers == null) return null;
  final mode = owner.parameters.isEmpty
      ? _Arguments.unused
      : vector
      ? _Arguments.vector
      : _Arguments.count;
  final f = WordBuilder(owner.declaration);
  final first = f.block(2);
  final args = _commandArguments(first, mode, linux);
  final actual = [
    for (final v in loop.call.arguments)
      if (loop.literals[v] case final value?)
        first.number(value)
      else
        args[owner.parameters.indexOf(v)],
  ];
  emitLineRun(f, first, loop.count, loop.call.target, actual, linux: linux);
  return (
    entry: f.finish(),
    producers: producers,
    arities: {root: 2, ...lineArities(linux)},
  );
}

PageServices _pages({required bool linux}) => (
  map: (library: 'libc', name: 'mmap'),
  abort: (library: 'libc', name: 'abort'),
  anonymous: linux ? 0x20 : 0x1000, // MAP_ANONYMOUS
);

FrameTable _frameTable(Target target, FrameUses? uses) =>
    FrameTable(target.architecture == .arm64 ? 4 : 1, uses: uses);

Map<String, Uint8List> _heapConstants(
  TextSection text,
  Map<int, HeapLayout> layouts,
  FrameTable frames,
) => {
  if (text.relocations.any((r) => r.symbol == heapLayouts))
    heapLayouts: HeapLayout.encode(layouts),
  if (text.relocations.any((r) => r.symbol == heapSafepoints))
    heapSafepoints: frames.finish(),
};

HeapPlan _commandHeap(
  Iterable<Fragment> functions,
  Iterable<HeapLayout> layouts,
  bool everyAllocation,
) {
  final uses = FrameUses();
  for (final f in functions) {
    for (final p in f.safepoints) {
      uses.include(p.slots, p.registers, p.saved);
    }
  }
  return HeapPlan(layouts, everyAllocation: everyAllocation, frames: uses);
}
