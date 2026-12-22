part of '../dartc_driver.dart';

String _serviceSymbol(Declaration d) =>
    d.library == 'libc' ? d.name : '${d.library}.${d.name}';

const _start = (library: 'dartc', name: 'start');

const _hwcap = 'dartc.hwcap';

List<LirFunction> _helpers(
  Target target,
  Set<String> called,
  int? lineBytes, {
  required bool direct,
  required bool local,
  required int sites,
  GeneralTags? general,
}) => [
  if (called.contains(_serviceSymbol(watchStack)))
    ...stackServices(_signalHost(target), symbol: _serviceSymbol),
  if (called.contains(_serviceSymbol(openCallback)))
    ...callbackServices(
      sites,
      (id) => called.contains(_serviceSymbol(id)),
      linux: target.system == .linux,
    ),
  if (general != null) ..._stringServices(called, general),
  if (called.contains(_serviceSymbol(decimalText))) formatDecimal(),
  if (called.contains(_serviceSymbol(decimalLine)))
    writeDecimalLine(linux: target.system == .linux),
  if (called.contains(_serviceSymbol(errorNumber)))
    writeDecimalLine(linux: target.system == .linux, error: true),
  if (called.contains(_serviceSymbol(monotonicTime))) sampleClock(),
  if (called.contains(_serviceSymbol(parseArgument))) parseCommandInteger(),
  if (called.contains(_serviceSymbol(commandError)))
    failCommand(
      returnToOwner: direct,
      resources: called.contains(_serviceSymbol(closeResourcesAtExit)),
      linux: target.system == .linux,
    ),
  if (called.contains(_serviceSymbol(readProperty)))
    propertyAccess(write: false),
  if (called.contains(_serviceSymbol(updateProperty)))
    propertyAccess(write: true, local: local),
  if (called.contains(_serviceSymbol(detachEvents))) eventRemoval(local: local),
  if (called.contains(_serviceSymbol(consoleLine)))
    writeConsoleLine(lineBytes, linux: target.system == .linux),
  if (target.system == .linux &&
      [
        commandError,
        consoleLine,
        decimalLine,
        errorNumber,
        writeDiagnostic,
      ].any((id) => called.contains(_serviceSymbol(id))))
    diagnosticWriter(),
];

Iterable<LirFunction> _stringServices(
  Set<String> called,
  GeneralTags tags,
) sync* {
  bool uses(Declaration id) => called.contains(_serviceSymbol(id));
  final slices = uses(sliceString);
  if (uses(stringEquals)) {
    yield stringEqualsService(wideTag: slices ? tags.wide : null);
  }
  if (slices) yield sliceStringService(tags, parallel: uses(moveMemory));
  if (uses(integerString)) yield integerStringService(tags);
  if (uses(floatingString)) {
    yield floatingStringService(tags);
    yield floatingDigitsService();
  }
  if (uses(copyString)) yield copyStringService(tags);
  if (uses(stringUtf8)) yield stringUtf8Service(tags);
}

SignalHost _signalHost(Target target) => signalHost(
  linux: target.system == .linux,
  arm64: target.architecture == .arm64,
);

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
  _Bindings? initial,
  Fragment Function(LirFunction) compile,
  GeneralTags? general,
  _Callbacks callbacks, {
  required bool watches,
}) {
  final events = layouts?.values.any((c) => c.weak?.dartEvent == true) ?? false;
  final called = {
    if (events) _serviceSymbol(nextAttachment),
    // The slice helper below can call the selected transfer directly.
    for (final f in code.fragments)
      if (f.symbol == _serviceSymbol(moveMemory)) f.symbol,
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
    callbacks: callbacks,
    initial: initial,
    watches: watches,
  );
  // The command is public and the first private body has no predecessor
  // with which it could share an address.
  final entry = command == null
      ? null
      : compile(command).before(code.fragments.first.symbol);
  if (entry != null) {
    code.fragments.insert(0, entry);
    called.addAll(entry.relocations.map((r) => r.symbol));
  }
  // Runtime helpers can also allocate. Include their calls and maps
  // before selecting the collector and its frame reader.
  final helpers = _helpers(
    target,
    called,
    lineBytes,
    direct: mode == .direct,
    local: layouts == null,
    sites: callbacks.count,
    general: general,
  );
  void addService(Fragment f) {
    called.addAll(f.relocations.map((r) => r.symbol));
    code.fragments.add(f);
  }

  for (final helper in helpers) {
    addService(compile(helper));
  }
  if (target.system == .linux) {
    // The kernel's frame returns through an address, not through a call.
    if (called.contains(signalStack)) {
      code.imports.add(_serviceSymbol(signalReturn));
    }
    final ticket = _serviceSymbol(nextTicket);
    if (target.architecture == .arm64 && called.contains(ticket)) {
      addService(_ticket(ticket));
    }
  }
  return (entry, called);
}

Fragment _ticket(String symbol) => arm64Ticket(
  symbol,
  capabilities: _hwcap,
  lseMask: 1 << 8, // HWCAP_ATOMICS
);

Fragment _compileService(
  Target target,
  LirFunction fn,
  Set<String> imports,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
  Set<String>? local,
}) => emitNativeFunction(
  target,
  fn,
  _serviceSymbol(fn.declaration),
  (id) {
    if (_isService(id)) {
      if (local != null) return _privateService(id, local);
      imports.add(_serviceSymbol(id));
    }
    return symbolOf(id);
  },
  isolated: isolated,
  hostLinked: hostLinked,
);

/// Follow references from the actual code, omitting constants removed
/// by optimization. Shared children have one read-only symbol. The asset
/// index, if any, already contains only reachable placements.
(Map<String, Uint8List>, Map<String, DataFragment>) _commandConstants(
  Set<String> called,
  Map<String, ConstantData> pool,
  Map<StringData, String> literals,
  Map<String, Uint8List> services,
  Uint8List? index,
) {
  final plain = <String, Uint8List>{};
  final data = <String, DataFragment>{};
  final pending = called.where(pool.containsKey).toList();
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (data.containsKey(name) || plain.containsKey(name)) continue;
    final (:tag, :fields, :text) = pool[name]!;
    final pointers = <int, String>{};
    final Uint8List bytes;
    if (text != null) {
      bytes = stringConstant(text, tag);
    } else {
      final object = ByteData(heapFormat.offsetOf(fields.length))
        ..setUint32(0, tag, .little);
      for (final (i, word) in fields.indexed) {
        final at = heapFormat.offsetOf(i);
        if (word.reference case final symbol?) {
          pointers[at] = symbol;
          pending.add(symbol);
        } else {
          object.setInt64(at, word.bits, .little);
        }
      }
      bytes = object.buffer.asUint8List();
    }
    if (pointers.isEmpty) {
      plain[name] = bytes;
    } else {
      data[name] = DataFragment(bytes, pointers, writable: false, alignment: 8);
    }
  }
  return (
    {
      for (final MapEntry(key: (:text, :cString), value: name)
          in literals.entries)
        if (called.contains(name))
          name: cString ? utf8.encode('$text\x00') : textConstant(text),
      ...services,
      if (called.contains(signalStack)) ...stackMessage,
      ...plain,
      _assetIndex: ?index,
    },
    data,
  );
}

/// The [entry] if a table describes it. The tables count from the first
/// function that they describe.
Fragment? _mapped(Fragment? entry, List<Fragment> fragments) =>
    entry != null && (entry.safepoints.isNotEmpty || _throws(fragments))
    ? entry
    : null;

/// Assemble a closed command with borrowed arguments and its entry symbol.
(NativeObject, String, String?) _commandObject(
  Target target,
  CompiledCode code,
  Declaration main,
  String Function(Declaration) symbolOf, {
  required _AssetImage assets,
  required _Arguments mode,
  required int? lineBytes,
  required InitialGrant? grant,
  required Map<StringData, String> literals,
  required Map<String, ConstantData> constants,
  required _Callbacks callbacks,
  required GeneralTags? general,
  required FunctionLabels? labels,
  required _Bindings bindings,
  required bool watches,
  SsaCodeContract? contract,
  Map<int, HeapLayout>? layouts,
  bool collectsAlways = false,
}) {
  final (:fragments, :imports) = code;
  final first = fragments.first;
  final private = {for (final f in fragments) f.symbol};
  final (backed, initial) = bindings.commandData(target, mode);
  final (entry, called) = _commandServices(
    code,
    layouts,
    main,
    target,
    mode,
    lineBytes,
    initial,
    (fn) => _compileService(target, fn, imports, symbolOf),
    general,
    callbacks,
    watches: watches,
  );
  called.addAll(backed?.references.values ?? const []);
  final start = entry?.symbol ?? symbolOf(main);
  final image = assembleProgram(
    target,
    code,
    anchor: (_mapped(entry, fragments) ?? first).symbol,
    entry: start,
    heap: layouts == null
        ? null
        : ManagedHeap(
            layouts,
            everyAllocation: collectsAlways,
            roots: callbacks.roots(called, bindings),
          ),
    grant: grant,
    contract: contract,
    privateFunctions: private..remove(start),
  );
  final (plain, pointers) = _commandConstants(called, constants, literals, {
    ...image.constants,
    ...?labels?.data(called, image.text),
  }, assets.index);
  final object = NativeObject(
    image.text,
    alignment: 8,
    externals: imports,
    constants: plain,
    objects: {bindingData: ?backed, ...pointers},
    // Keep the Mach-O heap first for the single ADRP in emitNativeFunction.
    zeroFill: {
      ...image.zeroFill,
      ...callbacks.storage(called),
      if (backed == null && bindings.length > 0) bindingData: bindings.length,
      ...assets.storage,
    },
  );
  return (object, image.entry!, called.contains(_hwcap) ? _hwcap : null);
}

/// The C entry receives int argc and char **argv. Exclude the executable
/// name when passing the count or the borrowed vector to the Dart entry.
LirFunction? _commandEntry(
  Declaration main,
  Target target,
  Set<String> called, {
  required _Arguments mode,
  required bool events,
  required _Callbacks callbacks,
  required _Bindings? initial,
  required bool watches,
}) {
  if (mode == .direct) return null;
  final ignoreBrokenPipes =
      target.system == .linux &&
      (called.contains(_serviceSymbol(consoleLine)) ||
          called.contains(_serviceSymbol(decimalLine)) ||
          called.contains(_serviceSymbol(errorNumber)) ||
          called.contains(_serviceSymbol(commandError)));
  final resources = called.contains(_serviceSymbol(closeResourcesAtExit));
  final registered = called.contains(_serviceSymbol(openCallback));
  final single = callbacks.single?.body;
  final local = called.contains(callbackState);
  final listeners =
      single != null || called.contains(_serviceSymbol(postCallback));
  if (mode == .unused &&
      !ignoreBrokenPipes &&
      !events &&
      !registered &&
      !local &&
      !resources &&
      !watches &&
      initial == null) {
    return null;
  }
  final builder = WordBuilder(_start);
  final block = builder.block(2);
  if (initial != null) {
    final data = block.add(DataAddress(bindingData));
    initial.forEachWord((at, word) {
      final value = switch (word.reference) {
        final symbol? => block.add(DataAddress(symbol)),
        null => block.number(word.bits),
      };
      block.add(StoreWord(data, value, .word, at));
    });
  }
  if (watches) block.add(CallDirect(watchStack, []));
  final arguments = _commandArguments(block, mode, ignoreBrokenPipes);
  final invoke = registered || local
      ? startCallbacks(
          builder,
          block,
          thread: callbacks.thread,
          local: local,
          listeners: listeners,
        )
      : block;
  final result = invoke.add(CallDirect(main, arguments));
  final owner = registered
      ? receiveCallbacks(
          builder,
          invoke,
          sites: callbacks.count,
          linux: callbacks.thread.linux,
          listeners: listeners,
          single: single,
        )
      : invoke;
  final end = events ? deliverEvents(builder, owner) : owner;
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
    ignorePipe(block);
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
/// Every line comes from the same call, so the stack can only be exhausted
/// before the first.
({
  LirFunction entry,
  Map<Declaration, MirFunction> producers,
  Map<Declaration, int> arities,
})?
lineCommand(
  CallInputs inputs, {
  required bool linux,
  required bool vector,
  required bool watches,
}) {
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
  if (watches) first.add(CallDirect(watchStack, []));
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
    arities: {root: 2, watchStack: 0, ...lineArities(linux)},
  );
}

PageServices _pages({required bool linux, String? release}) => (
  map: (library: 'libc', name: 'mmap'),
  abort: (library: 'libc', name: 'abort'),
  anonymous: linux ? 0x20 : 0x1000, // MAP_ANONYMOUS
  release: release,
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
