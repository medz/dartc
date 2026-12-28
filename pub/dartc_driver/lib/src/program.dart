part of '../dartc_driver.dart';

String _serviceSymbol(Declaration d) =>
    d.library == 'libc' || d.library == windowsLibrary
    ? d.name
    : '${d.library}.${d.name}';

const _start = Declaration(library: 'dartc', name: 'start');

List<LirFunction> _helpers(
  Target target,
  Set<String> called,
  int? lineBytes, {
  required bool direct,
  GeneralTags? general,
  IsolateLayout? isolates,
}) => [
  if (called.contains(_serviceSymbol(watchStack)))
    ...target.kernel == .windows
        ? windowsStackServices(
            _serviceSymbol,
            isolates: isolates != null,
            heap: heapServices.keys.any(
              (id) => called.contains(_serviceSymbol(id)),
            ),
            arm64: target.architecture == .arm64,
          )
        : stackServices(
            _signalHost(target),
            symbol: _serviceSymbol,
            isolates: isolates,
          ),
  if (general != null) ..._stringServices(called, general),
  if (called.contains(_serviceSymbol(decimalText))) formatDecimal(),
  if (called.contains(_serviceSymbol(decimalLine)))
    writeDecimalLine(host: hostOf(target)),
  for (final (id, clock) in const [(monotonicTime, 4), (wallTime, 0)])
    if (called.contains(_serviceSymbol(id))) sampleClock(id, clock),
  if (called.contains(_serviceSymbol(commandError)))
    failCommand(
      returnToOwner: direct,
      resources: called.contains(_serviceSymbol(closeResourcesAtExit)),
      host: hostOf(target),
    ),
  if (called.contains(_serviceSymbol(consoleLine)))
    writeConsoleLine(lineBytes, host: hostOf(target)),
  if (hostOf(target).hasOwnServices &&
      [
        commandError,
        consoleLine,
        decimalLine,
        writeDiagnostic,
        // Its handler on Linux tells of the exhausted stack.
        if (target.kernel == .linux) watchStack,
      ].any((id) => called.contains(_serviceSymbol(id))))
    diagnosticWriter(hostOf(target)),
];

Iterable<LirFunction> _stringServices(
  Set<String> called,
  GeneralTags tags,
) sync* {
  bool uses(Declaration id) => called.contains(_serviceSymbol(id));
  final joins = uses(joinStrings);
  if (joins) yield joinStringsService(tags);
  if (joins || uses(copyString)) yield copyStringService(tags);
}

SignalHost _signalHost(Target target) => signalHost(
  linux: target.kernel == .linux,
  arm64: target.architecture == .arm64,
);

enum _Arguments() {
  direct,
  unused,
  vector,
}

/// Whether [main] reads, or a block of it is handed, what the process gives.
_Arguments _argumentsOf(MirFunction main) {
  final [...given] = main.parameters;
  final reads =
      _hasOp(main, (op) => op.inputs.any(given.contains)) ||
      main.blocks.any((block) => block.end.inputs.any(given.contains));
  return reads ? .vector : .unused;
}

(Fragment?, Set<String>) _commandServices(
  _CompiledCode code,
  Declaration main,
  Target target,
  _Arguments mode,
  int? lineBytes,
  _Bindings? initial,
  Fragment Function(LirFunction) compile,
  GeneralTags? general, {
  required bool watches,
  required IsolateLayout? isolates,
}) {
  final called = _calledIn(code);
  if (called.contains(_serviceSymbol(registerResource))) {
    called.add(_serviceSymbol(closeResourcesAtExit));
  }
  final command = _commandEntry(
    main,
    target,
    called,
    mode: mode,
    initial: initial,
    watches: watches,
    hasIsolates: isolates != null,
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
  if (isolates != null) {
    final services = isolateServices(
      isolates,
      _pages(hostOf(target)),
      signals: _signalHost(target),
      watches: watches,
      resources: called.contains(_serviceSymbol(closeResourcesAtExit)),
      symbol: _serviceSymbol,
    ).map(compile).toList();
    for (final service in services) {
      called.addAll(service.relocations.map((r) => r.symbol));
    }
    code.fragments.addAll(services);
  }
  _addHelpers(
    code,
    called,
    target,
    compile,
    lineBytes: lineBytes,
    direct: mode == .direct,
    general: general,
    isolates: isolates,
  );
  return (entry, called);
}

/// The symbols that [code] refers to.
Set<String> _calledIn(_CompiledCode code) {
  final called = {
    for (final f in code.fragments)
      for (final r in f.relocations) r.symbol,
  };
  for (final symbol in [
    nativeAllocate.name,
    nativeFree.name,
    _serviceSymbol(enterKernel),
    _serviceSymbol(startSteps),
    _serviceSymbol(signalReturn),
  ]) {
    if (called.contains(symbol)) code.imports.add(symbol);
  }
  return called;
}

/// Adds to [code] the runtime functions among [called], and to that what they
/// call. They can also allocate. Include their calls and maps before selecting
/// the collector and its frame reader.
void _addHelpers(
  _CompiledCode code,
  Set<String> called,
  Target target,
  Fragment Function(LirFunction) compile, {
  required int? lineBytes,
  required bool direct,
  required GeneralTags? general,
  required IsolateLayout? isolates,
}) {
  void addService(Fragment f) {
    called.addAll(f.relocations.map((r) => r.symbol));
    code.fragments.add(f);
  }

  final helpers = _helpers(
    target,
    called,
    lineBytes,
    direct: direct,
    general: general,
    isolates: isolates,
  );
  for (final helper in helpers) {
    addService(compile(helper));
  }
  final isa = isaOf(target);
  final adapters = _serviceSymbol(trampolines);
  if (called.contains(adapters)) {
    addService(isa.trampolines(adapters));
  }
  final suspended = isolates?.offsets[suspendedFrames];
  final enter = _serviceSymbol(enterC), back = _serviceSymbol(returnFromC);
  final leaves = called.contains(back);
  if (called.contains(enter)) {
    addService(isa.enterC(enter, suspended: suspended, leaves: leaves));
  }
  if (leaves) {
    addService(isa.returnFromC(back, suspended: suspended));
  }
  if (target.kernel == .linux) {
    // The kernel's frame returns through an address, not through a call.
    if (called.contains(_serviceSymbol(watchStack))) {
      code.imports.add(_serviceSymbol(signalReturn));
    }
  }
  final exchange = _serviceSymbol(compareExchange);
  if (called.contains(exchange)) {
    if (isa.compareExchange(exchange) case final service?) addService(service);
  }
}

Fragment _compileService(
  Target target,
  LirFunction fn,
  Set<String> imports,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
}) => emitNativeFunction(
  target,
  fn,
  _serviceSymbol(fn.declaration),
  (id) {
    if (_isService(id)) imports.add(_serviceSymbol(id));
    return symbolOf(id);
  },
  isolated: isolated,
  hostLinked: hostLinked,
);

/// Follow references from the actual code, omitting constants removed
/// by optimization. Shared children have one read-only symbol. The asset
/// index, if any, already contains only reachable placements.
(Map<String, Uint8List>, Map<String, DataFragment>) _constantData(
  Target target,
  Set<String> called,
  _Pool pool,
  Map<String, Uint8List> services, {
  Uint8List? index,
  bool Function(String)? has,
}) {
  final isa = isaOf(target);
  final (:literals, :constants, :tables) = pool;
  final plain = <String, Uint8List>{};
  final data = <String, DataFragment>{};
  final all = {
    ...called,
    for (final table in tables.values)
      ...table.values.where(constants.containsKey),
  };
  final here = has == null ? all : all.where(has).toSet();
  final pending = here.where(constants.containsKey).toList();
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (data.containsKey(name) || plain.containsKey(name)) continue;
    final (:tag, :fields, :text) = constants[name]!;
    final pointers = <int, String>{};
    final Uint8List bytes;
    if (text != null) {
      bytes = stringConstant(text, tag);
    } else {
      final object = ByteData(heapFormat.offsetOf(fields.length))
        ..setUint32(0, tag, .little)
        ..setUint8(hashedPlace, 1);
      for (final (i, word) in fields.indexed) {
        final at = heapFormat.offsetOf(i);
        if (word.reference case final symbol?) {
          pointers[at] = symbol;
          if (constants.containsKey(symbol) && (has?.call(symbol) ?? true)) {
            pending.add(symbol);
          }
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
        if (here.contains(name))
          name: cString ? utf8.encode('$text\x00') : textConstant(text),
      for (final name in called) name: ?isa.constant(name),
      ...services,
      if (called.contains(_serviceSymbol(watchStack))) ...stackMessage,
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

/// What the code of a program names besides functions: its texts, its constant
/// objects, and what its tables have at their places.
typedef _Pool = ({
  Map<StringData, String> literals,
  Map<String, ConstantData> constants,
  Map<String, Map<int, String>> tables,
});

/// Assemble a closed command with borrowed arguments and its entry symbol.
(NativeObject, String) _commandObject(
  Target target,
  _CompiledCode code,
  Declaration main,
  String Function(Declaration) symbolOf, {
  required _AssetImage assets,
  required _Arguments mode,
  required int? lineBytes,
  required InitialGrant? grant,
  required _Pool pool,
  required GeneralTags? general,
  required _FunctionLabels? labels,
  required _Bindings bindings,
  required bool watches,
  required IsolateLayout? isolates,
  required _Split? split,
  Map<int, HeapLayout>? layouts,
  bool collectsAlways = false,
  MarkingThreads? tracers,
}) {
  final (:fragments, :imports) = code;
  final first = fragments.first;
  final private = {for (final f in fragments) f.symbol};
  final (backed, initial) = bindings.commandData(
    target,
    mode,
    isCopied: isolates != null,
  );
  final isolated = isolates?.offsets ?? const <String, int>{};
  final (entry, called) = _commandServices(
    code,
    main,
    target,
    mode,
    lineBytes,
    initial,
    (fn) => _compileService(target, fn, imports, symbolOf, isolated: isolated),
    general,
    watches: watches,
    isolates: isolates,
  );
  called.addAll(backed?.references.values ?? const []);
  final start = entry?.symbol ?? symbolOf(main);
  split?.divide(fragments, private, [
    start,
    symbolOf(main),
    first.symbol,
    symbolOf(uncaughtObject),
    ...?backed?.references.values,
  ]);
  final image = _assembleProgram(
    target,
    code,
    anchor: (_mapped(entry, fragments) ?? first).symbol,
    entry: start,
    heap: _managedHeap(layouts, called, bindings, always: collectsAlways),
    grant: grant,
    isolated: isolated,
    privateFunctions: private..remove(start),
    split: split,
    tracers: tracers,
  );
  final object = _linkable(
    target,
    image,
    called,
    imports,
    pool,
    labels: labels,
    assets: assets,
    bindings: bindings,
    backed: backed,
    isolates: isolates,
    split: split,
  );
  return (object, image.entry!);
}

/// The object of a command with the [image] of its code. [backed] is what its
/// variables start with, if they are in the file.
NativeObject _linkable(
  Target target,
  _ProgramImage image,
  Set<String> called,
  Set<String> imports,
  _Pool pool, {
  required _FunctionLabels? labels,
  required _AssetImage assets,
  required _Bindings bindings,
  required DataFragment? backed,
  required IsolateLayout? isolates,
  required _Split? split,
}) {
  final (plain, pointers) = _constantData(
    target,
    called,
    pool,
    {
      ...image.constants,
      ...?labels?.data(called, image.text),
      ...?split?.tables,
    },
    index: assets.index,
    has: split?.isThereFromTheStart,
  );
  return NativeObject(
    image.text,
    alignment: 8,
    externals: imports,
    constants: plain,
    tables: split?.tablesIn(null) ?? pool.tables,
    objects: {
      isolates == null ? bindingData : bindingTemplate: ?backed,
      ...pointers,
    },
    // Keep the Mach-O heap first for the single ADRP in emitNativeFunction.
    zeroFill: {
      ...image.zeroFill,
      ..._runtimeStorage(called),
      if (backed == null && isolates == null && bindings.length > 0)
        bindingData: bindings.length,
      ...assets.storage,
      ...?split?.storage,
    },
    buildIdSymbol: split == null ? null : _serviceSymbol(programId),
    overlays: split?.overlays ?? const [],
  );
}

/// The C entry receives int argc and char **argv. Exclude the executable
/// name when passing the count and the borrowed vector to the Dart entry.
LirFunction? _commandEntry(
  Declaration main,
  Target target,
  Set<String> called, {
  required _Arguments mode,
  required _Bindings? initial,
  required bool watches,
  required bool hasIsolates,
}) {
  if (mode == .direct) return null;
  final ignoreBrokenPipes =
      target.kernel == .linux &&
      (watches ||
          called.contains(_serviceSymbol(consoleLine)) ||
          called.contains(_serviceSymbol(decimalLine)) ||
          called.contains(_serviceSymbol(commandError)));
  final resources = called.contains(_serviceSymbol(closeResourcesAtExit));
  if (mode == .unused &&
      !ignoreBrokenPipes &&
      !resources &&
      !watches &&
      !hasIsolates &&
      initial == null) {
    return null;
  }
  final builder = WordBuilder(_start);
  final block = builder.block(2);
  final outer = hasIsolates
      ? block.add(
          SwapIsolate(block.add(CallDirect(openIsolate, [block.number(0)]))),
        )
      : null;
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
  final result = block.add(CallDirect(main, arguments));
  if (resources) block.add(CallDirect(closeResourcesAtExit, []));
  if (outer != null) block.add(SwapIsolate(outer));
  block.end = Return(result);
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
    final list = block.add(StackSpace(16));
    block.add(StoreWord(list, length, .word));
    block.add(
      StoreWord(list, block.offset(block.parameters.last, 8), .word, 8),
    );
    arguments.add(list);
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
_lineCommand(
  CallInputs inputs, {
  required Host host,
  required _Arguments mode,
  required bool watches,
}) {
  final root = inputs.roots.singleOrNull;
  if (root == null) return null;
  final owner = inputs[root]!;
  final loop = repeatedCall(owner);
  if (loop == null) return null;
  final producers = decimalProducers(inputs, owner, loop.call.target);
  if (producers == null) return null;
  final f = WordBuilder(owner.declaration);
  final first = f.block(2);
  if (watches) first.add(CallDirect(watchStack, []));
  final args = _commandArguments(first, mode, host == .linux);
  final actual = [
    for (final v in loop.call.arguments)
      if (loop.literals[v] case final value?)
        first.number(value)
      else
        args[owner.parameters.indexOf(v)],
  ];
  emitLineRun(f, first, loop.count, loop.call.target, actual, host: host);
  return (
    entry: f.finish(),
    producers: producers,
    arities: {root: 2, watchStack: 0, ...lineArities(host)},
  );
}

PageServices _pages(Host host, {bool isCommand = true, String? release}) => (
  map: Declaration(library: 'libc', name: 'mmap'),
  end: switch (host) {
    .linux when isCommand => exitGroup,
    .darwin when isCommand => Declaration(library: 'libc', name: '_exit'),
    _ => Declaration(library: 'libc', name: 'abort'),
  },
  status: isCommand && host != .windows ? 1 : null,
  // MAP_ANONYMOUS, and MAP_NORESERVE on Linux, which else refuses what is
  // larger than its memory. macOS never does, and Windows counts what is
  // committed.
  anonymous: host == .linux ? 0x4020 : 0x1000,
  commit: host == .windows ? protectPages : null,
  // What macOS takes with madvise counts as resident until others need it.
  discard: host == .darwin ? null : discardPages,
  large: host == .linux ? 14 : null, // MADV_HUGEPAGE, before MADV_NOHUGEPAGE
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
