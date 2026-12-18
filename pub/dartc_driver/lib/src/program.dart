part of '../dartc_driver.dart';

String _serviceSymbol(Declaration d) =>
    d.library == 'libc' ? d.name : '${d.library}.${d.name}';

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

(Fragment?, Set<String>) _commandServices(
  CompiledCode code,
  Map<int, HeapLayout>? layouts,
  Declaration main,
  Target target,
  _Arguments mode,
  int? lineBytes,
  ByteData? initial,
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
    initial: initial,
  );
  // The command is public and the first private body has no predecessor
  // with which it could share an address.
  final entry = command == null
      ? null
      : compile(command).before(code.fragments.first.symbol);
  if (entry != null) code.fragments.insert(0, entry);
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
    code.fragments.add(f);
  }
  return (entry, called);
}

Fragment _compileService(
  Target target,
  LirFunction fn,
  Set<String> imports,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
}) => _compileFunction(
  target,
  fn,
  _serviceSymbol(fn.declaration),
  (id) {
    if (id.library == 'libc') imports.add(id.name);
    return symbolOf(id);
  },
  isolated: isolated,
  hostLinked: hostLinked,
);

Uint8List _enumData(EnumLiteral value) {
  final data = ByteData(heapFormat.offsetOf(1))
    ..setUint32(0, value.classTag, .little)
    ..setUint64(heapFormat.offsetOf(0), value.index, .little);
  return data.buffer.asUint8List();
}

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
  required Map<String, EnumLiteral> enums,
  required _Bindings bindings,
  SsaCodeContract? contract,
  Map<int, HeapLayout>? layouts,
  bool collectsAlways = false,
}) {
  final (:fragments, :imports) = code;
  final first = fragments.first;
  final private = {for (final f in fragments) f.symbol};
  Fragment compile(LirFunction fn) =>
      _compileService(target, fn, imports, symbolOf);
  final (backed, initial) = bindings.commandData(target, mode);
  final (entry, called) = _commandServices(
    code,
    layouts,
    main,
    target,
    mode,
    lineBytes,
    initial,
    compile,
  );
  final mapsEntry = entry != null && entry.safepoints.isNotEmpty;
  final anchor = (mapsEntry ? entry : first).symbol;
  final start = entry?.symbol ?? symbolOf(main);
  final image = assembleProgram(
    target,
    code,
    anchor: anchor,
    entry: start,
    heap: layouts == null
        ? null
        : ManagedHeap(
            layouts,
            everyAllocation: collectsAlways,
            frames: _frameUses(fragments),
          ),
    grant: grant,
    contract: contract,
    privateFunctions: private..remove(start),
  );
  final text = image.text;
  final object = NativeObject(
    text,
    alignment: 8,
    externals: imports,
    constants: {
      for (final e in literals.entries)
        if (called.contains(e.value)) e.value: textConstant(e.key),
      for (final value in enums.values)
        if (called.contains(value.symbol)) value.symbol: _enumData(value),
      ...image.constants,
    },
    objects: {bindingData: ?backed},
    zeroFill: {
      if (backed == null && bindings.bytes.isNotEmpty)
        bindingData: bindings.bytes.length,
      ...image.zeroFill,
    },
  );
  return linkNativeExecutable(
    object,
    target,
    identifier: identifier,
    namesFunctions: namesFunctions,
    entry: image.entry!,
  );
}

/// The C entry receives int argc and char **argv. Exclude the executable
/// name when passing the count or the borrowed vector to the Dart entry.
LirFunction? _commandEntry(
  Declaration main,
  Target target,
  Set<String> called, {
  required _Arguments mode,
  required bool events,
  required ByteData? initial,
}) {
  if (mode == .direct) return null;
  final ignoreBrokenPipes =
      target.system == .linux &&
      (called.contains(_serviceSymbol(consoleLine)) ||
          called.contains(_serviceSymbol(decimalLine)));
  final resources = called.contains(_serviceSymbol(closeResourcesAtExit));
  if (mode == .unused &&
      !ignoreBrokenPipes &&
      !events &&
      !resources &&
      initial == null) {
    return null;
  }
  final builder = WordBuilder(_start);
  final block = builder.block(2);
  if (initial != null) {
    final data = block.add(DataAddress(bindingData));
    for (var at = 0; at < initial.lengthInBytes; at += 8) {
      final value = initial.getInt64(at, .little);
      if (value != 0) {
        block.add(StoreWord(data, block.number(value), .word, at));
      }
    }
  }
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

FrameUses _frameUses(Iterable<Fragment> functions) {
  final uses = FrameUses();
  for (final f in functions) {
    for (final p in f.safepoints) {
      uses.include(p.slots, p.registers, p.saved);
    }
  }
  return uses;
}
