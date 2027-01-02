part of '../dartc_driver.dart';

/// The functions of the runtime that are written in Dart, each before those of
/// them that it calls. The private ones there become parts of these.
final _writtenFunctions = [
  rememberElement,
  rememberStore,
  ...nurseryFunctions.keys,
  ...tracingFunctions.keys,
  ...poolFunctions,
  ...hostFunctions,
  ...overflowFunctions,
  ...exhaustedIsolateFunctions,
  ...isolateFunctions,
  ...workerFunctions,
  ...threadFunctions.keys,
  isUnloaded,
  isEnding,
  lookupFrame,
  searchHandler,
  searchLarge,
  growStorage,
  releaseStorage,
  joinStrings,
  copyString,
  // Any name can stand for it in a program that lacks what others have.
  doNothing,
];

/// What they may call besides each other and what moves and fills bytes. A call
/// that gets to one of these is a point at which a reference can change.
final _allocating = {allocateUnset, allocateReferences};

/// What Dart code of the runtime names by a function which gives its address.
final _writtenAddresses = {
  'heapState': heapState,
  'heapLayouts': heapLayouts,
  'threadPool': threadPool,
  'onlineFile': linuxOnlineFile,
  'workerCode': _serviceSymbol(poolWorker),
  'isolateState': isolateState,
  'isolateTemplate': isolateTemplate,
  'isolateCode': _serviceSymbol(isolateMain),
  'processEnding': processEnds,
  'libraryLock': _exportMutex,
  'libraryEnd': _serviceSymbol(closeHosts),
  'hostEnd': _serviceSymbol(leaveHost),
  'imageEnd': _serviceSymbol(closeLibrary),
  'caughtObject': caughtObject,
  'traceCode': _serviceSymbol(traceShare),
  'traceOwner': traceOwner,
  'signalStack': signalStack,
  'exhaustedText': stackExhaustedText,
  'exhaustedCode': _serviceSymbol(stackExhausted),
  'isolateExhaustedCode': _serviceSymbol(isolateExhausted),
};

/// What the runtime calls by the names there, with how many arguments, and which
/// primitives of the libraries it does.
final _namedCalls = {
  ...poolCalls,
  ...isolateSystem,
  ...threadSystem,
  ...nurseryCalls,
  ...tracingCalls,
  ...overflowCalls,
  'strayThrow': (strayThrow, 3),
};

/// What one instruction does, by the name there.
const _prefetch = 'prefetch';

const _primitives = [compareExchange, setThreadValue, closeLibrary];

/// What of that a system or the library of C has.
final _systemCalls = {
  for (final id in [
    ..._primitives,
    for (final (id, _) in _namedCalls.values) id,
  ])
    if (id.library != runRanges.library) _serviceSymbol(id),
};

/// What the code of the runtime depends on besides its target: whether each
/// isolate has a heap of its own, and what the program is.
typedef _RuntimeCase = ({Target target, bool isolated, _RuntimeUse use});

enum _RuntimeUse() {
  command,

  /// Links the C library, which starts the threads of isolates.
  hostedCommand,

  /// A linker of the host places it.
  library,

  /// That becomes a part of another image.
  staticLibrary,

  /// Each thread has an isolate, for whose heaps there is less room.
  mobileLibrary,
  staticMobileLibrary;

  bool get isCommand => this == command || this == hostedCommand;
  bool get isShared => this == library || this == mobileLibrary;
  bool get _isMobile => this == mobileLibrary || this == staticMobileLibrary;

  HeapSpace get space => _isMobile ? HeapSpace.mobile : const HeapSpace();
}

/// The place of the code for [wanted] in what [packRuntime] gives.
int _placeOfCase(_RuntimeCase wanted) =>
    (wanted.target.index * _RuntimeUse.values.length + wanted.use.index) * 2 +
    (wanted.isolated ? 1 : 0);

/// The functions of the runtime in Dart, compiled from the source that the
/// [libraries] of a checkout have, for all programs. For each case it has the
/// number of the code of each function, and then all codes with their lengths
/// before them. Numbers and lengths take two bytes.
///
/// If they are for programs that test the collector, those have so many
/// [testedChunks] for new objects.
Future<Uint8List> packRuntime(
  StandardLibraries libraries, {
  required int testedChunks,
}) async {
  final each = _writtenFunctions.length, uses = _RuntimeUse.values;
  final made = <int, List<Uint8List>>{};
  final programs = {
    for (final use in uses)
      for (final isolated in [false, true])
        (use, isolated): _runtimeProgram(
          libraries,
          use,
          isolated: isolated,
          testedChunks: testedChunks,
        ),
  };
  for (final use in uses) {
    for (final target in Target.values) {
      final isPossible = switch (use) {
        .command => target.makes(null),
        .hostedCommand => target.makes(null) && target.kernel == .linux,
        .library || .staticLibrary => true,
        .mobileLibrary || .staticMobileLibrary => target.system.isMobile,
      };
      if (!isPossible) continue;
      for (final isolated in [false, true]) {
        final wanted = (target: target, isolated: isolated, use: use);
        made[_placeOfCase(wanted)] = await _compileRuntime(
          programs[(use, isolated)]!,
          wanted,
        );
      }
    }
  }
  final cases = List.filled(Target.values.length * uses.length * 2 * each, 0);
  final numbers = <String, int>{}, codes = BytesBuilder();
  // Compression finds only what is near, so all codes of a function lie together.
  for (var i = 0; i < each; i++) {
    for (final MapEntry(key: place, value: functions) in made.entries) {
      final code = functions[i];
      cases[place * each + i] = numbers.putIfAbsent(
        String.fromCharCodes(code),
        () {
          codes
            ..add(_twoBytes(code.length))
            ..add(code);
          return numbers.length;
        },
      );
    }
  }
  return Uint8List.fromList([
    for (final number in cases) ..._twoBytes(number),
    ...codes.takeBytes(),
  ]);
}

List<int> _twoBytes(int n) => n <= 0xffff
    ? [n & 0xff, n >> 8]
    : throw StateError('The code of the runtime needs $n in two bytes.');

int _twoBytesAt(Uint8List packed, int at) => packed[at] + (packed[at + 1] << 8);

extension on _Codegen {
  _RuntimeUse _libraryUse({
    required bool isPerThread,
    required bool isShared,
  }) => switch ((isPerThread && target.system.isMobile, isShared)) {
    (true, true) => .mobileLibrary,
    (true, false) => .staticMobileLibrary,
    (false, true) => .library,
    (false, false) => .staticLibrary,
  };

  Future<List<Uint8List>> _libraryRuntime(
    _ExportPlan plan,
    _CompiledCode code,
    Map<int, HeapLayout> heap,
  ) => _runtimeFor(
    _libraryUse(isPerThread: plan.isPerThread, isShared: plan.isShared),
    code,
    heap,
    plan.isolates,
  );

  /// The packed code of each function in [_writtenFunctions] for a program that
  /// has [isolates] if its [heap] is for one of them. One without layouts has
  /// no heap, and needs nothing if its [code] starts no threads and nothing
  /// [watches] its stack.
  Future<List<Uint8List>> _runtimeFor(
    _RuntimeUse use,
    _CompiledCode code,
    Map<int, HeapLayout> heap,
    IsolateLayout? isolates, {
    bool watches = false,
  }) async {
    final services = {
      for (final id in [runRanges, openThread, failThread]) _serviceSymbol(id),
    };
    if (heap.isEmpty &&
        !_throws(code.fragments) &&
        isolates == null &&
        !watches &&
        !code.fragments.any(
          (f) => f.relocations.any((r) => services.contains(r.symbol)),
        )) {
      return const [];
    }
    final wanted = (target: target, isolated: isolates != null, use: use);
    if (libraries.runtime case final packed?) {
      return _unpackRuntime(packed(), _placeOfCase(wanted));
    }
    return _compiledRuntimes[wanted] ??= _compileRuntime(
      _runtimeProgram(
        libraries,
        use,
        isolated: wanted.isolated,
        testedChunks: stressedChunks,
      ),
      wanted,
    );
  }
}

/// The codes of the case at [place] in [packed]. They lie in the order of their
/// numbers, so one walk finds all.
List<Uint8List> _unpackRuntime(Uint8List packed, int place) {
  final each = _writtenFunctions.length;
  final cases = Target.values.length * _RuntimeUse.values.length * 2;
  final starts = <int>[];
  for (var at = cases * each * 2; at < packed.length;) {
    starts.add(at + 2);
    at += 2 + _twoBytesAt(packed, at);
  }
  return [
    for (var i = 0; i < each; i++)
      if (starts[_twoBytesAt(packed, (place * each + i) * 2)] case final at)
        Uint8List.sublistView(packed, at, at + _twoBytesAt(packed, at - 2)),
  ];
}

/// Adds to [code] the functions out of the [runtime] that it and they use. All
/// that they use goes into [used]. A library with isolates has the services of
/// [names]. This comes before the frames of a program are told, for what it adds
/// keeps references while it allocates.
void _addRuntime(
  _CompiledCode code,
  List<Uint8List> runtime,
  Set<String> used,
  String Function(Declaration) symbolOf,
  Map<String, String> names,
) {
  // Where they were compiled, nothing told what moves and fills the bytes of
  // this program, or what a library has.
  final limit = _serviceSymbol(capacity);
  final isLimited = code.fragments.any((f) => f.symbol == limit);
  String named(String symbol) {
    if (symbol == limit && !isLimited) return _serviceSymbol(processors);
    final service = names[symbol] ?? symbol;
    for (final id in const [moveBytes, fillBytes]) {
      if (service != id.name) continue;
      code.imports.add(service);
      return symbolOf(id);
    }
    if (_systemCalls.contains(service)) code.imports.add(service);
    return service;
  }

  // What starts and ends a program names these, and is made after this.
  if (used.contains(_serviceSymbol(runRanges))) {
    used.addAll([closePool, openPool].map(_serviceSymbol));
  }
  for (final (i, packed) in runtime.indexed) {
    final symbol = _serviceSymbol(_writtenFunctions[i]);
    // The code can have one already that a service needs too.
    if (!used.contains(symbol) ||
        code.fragments.any((f) => f.symbol == symbol)) {
      continue;
    }
    final added = Fragment.unpack(packed, named);
    code.fragments.add(added);
    used.addAll(added.relocations.map((r) => r.symbol));
  }
}

/// Adds [services] to [code] with what only they use of the [runtime], and what
/// finds handlers in the table of [unwinding], if something throws.
void _addServices(
  _CompiledCode code,
  List<Uint8List> runtime,
  String Function(Declaration) symbolOf,
  UnwindTable? unwinding,
  List<Fragment> services, {
  required bool shares,
}) {
  final fragments = code.fragments..addAll(services);
  final stray = _serviceSymbol(strayThrow);
  final used = {
    for (final id in [
      lookupFrame,
      ...nurseryFunctions.keys,
      ...tracingFunctions.keys,
    ])
      if (_enters(services, id)) _serviceSymbol(id),
    if (unwinding != null) _serviceSymbol(unwinding.layout.search),
  };
  _addRuntime(code, runtime, used, symbolOf, {
    // Where nothing reports what nobody catches, all throws are caught.
    if (!fragments.any((f) => f.symbol == stray))
      stray: _serviceSymbol(_reports(fragments) ? uncaughtObject : doNothing),
    if (!shares) _serviceSymbol(shareTrace): _serviceSymbol(doNothing),
  });
}

/// What a checkout compiled so far, for it has only the sources.
final _compiledRuntimes = <_RuntimeCase, Future<List<Uint8List>>>{};

Program _runtimeProgram(
  StandardLibraries libraries,
  _RuntimeUse use, {
  required bool isolated,
  required int testedChunks,
}) => Program.load(
  libraries.runtimeSource!,
  libraries,
  declared: {
    'heap.bits': '${use.space.bits}',
    'heap.testedChunks': '$testedChunks',
    'heap.held': '${IsolateLayout.heldPlace}',
    'pool.persists': '${use.isCommand}',
    'pool.isolates': '$isolated',
    'command.isHosted': '${use == .hostedCommand}',
    'library.isShared': '${use.isShared}',
  },
);

/// Compiles the functions in [_writtenFunctions].
Future<List<Uint8List>> _compileRuntime(
  Program program,
  _RuntimeCase wanted,
) async {
  final (:target, :isolated, :use) = wanted;
  final plan = ObjectPlan(target: target), code = plan._code;
  final foreign = _ForeignTypes(target, code._assets, program);
  final read = readShared(
    program.tables,
    (model) => plan._frontEnd(program, model, foreign, null, true).library({
      for (final id in _writtenFunctions)
        model.root.getTopLevelFunction(id.name)!,
    }),
  );
  plan._front = read.facts;
  code._signatures?.addAll({
    for (final name in _writtenAddresses.keys) _runtimeFunction(name): 0,
    for (final id in _allocating) id: 2,
    _runtimeFunction(_prefetch): 1,
    for (final MapEntry(key: name, value: (_, count)) in _namedCalls.entries)
      _runtimeFunction(name): count,
  });
  plan._open(read);
  code._take(read.facts);
  final bodies = {...plan._functions};
  final roots = {for (final id in bodies.keys) _runtimeFunction(id.name): id};
  await code._prepare(
    [for (final id in _writtenFunctions) roots[id]!],
    bodies,
    parts: {
      for (final id in bodies.keys)
        if (id.name.startsWith('_')) id,
    },
  );
  code._settleLoops(bodies, late: false);
  final hasServices = servicesOf(target) != null;
  String symbol(Declaration id) {
    if (_writtenAddresses[id.name] case final name?) return name;
    final own =
        _namedCalls[id.name]?.$1 ??
        (bodies.containsKey(id) ? _runtimeFunction(id.name) : id);
    if (!hasServices && _isService(own) && own.library != 'libc') {
      throw StateError('Nothing on ${target.name} gives ${own.name}.');
    }
    return _serviceSymbol(own);
  }

  final functions = _lowerRuntime([
    for (final id in _writtenFunctions) bodies[roots[id]]!,
  ], symbol);
  final named = {for (final id in bodies.keys) id: _runtimeFunction(id.name)};
  return [
    for (final (i, id) in _writtenFunctions.indexed)
      if (_lacks(wanted, id))
        Uint8List(0)
      else
        isaOf(target)
            .compile(
              _checked(functions[i], named),
              _serviceSymbol(id),
              symbol,
              isolated: {
                if (isolated) ...{
                  heapState: IsolateLayout.heapPlace,
                  isolateState: 0,
                  caughtObject: isolateCaught,
                },
              },
              hostLinked: !use.isCommand,
            )
            .packed,
  ];
}

/// Whether no program of the [wanted] case can use [id].
bool _lacks(_RuntimeCase wanted, Declaration id) {
  final (:target, :isolated, use: _RuntimeUse(:isCommand)) = wanted;
  final isWindows = target.kernel == .windows;
  if (overflowFunctions.contains(id)) return !isCommand || isWindows;
  if (exhaustedIsolateFunctions.contains(id)) {
    return !isCommand || !isolated || isWindows && id != isolateExhausted;
  }
  if (hostFunctions.contains(id) || workerFunctions.contains(id)) {
    return !isolated || isCommand;
  }
  if (isolateFunctions.contains(id)) return !isolated;
  if (tracingFunctions.containsKey(id)) return !isCommand;
  return id == isEnding && (isCommand || !isWindows);
}

/// Lowers [bodies], in which a call collects if what it calls can.
List<LirFunction> _lowerRuntime(
  List<MirFunction> bodies,
  String Function(Declaration) symbol,
) {
  final collecting = {..._allocating};
  CallSignature? signed(Declaration id) =>
      barrierSignatures[_runtimeFunction(id.name)];
  WordOp direct(ValueId _, WordOp op) => switch (op) {
    CallDirect(target: Declaration(name: _prefetch), :final arguments) =>
      Prefetch(arguments.single),
    CallDirect(:final target, :final arguments) when signed(target) != null =>
      CallDirect(target, arguments, signature: signed(target)!),
    _ => op,
  };
  while (true) {
    final functions = [
      for (final body in bodies)
        if (body.lower(
              symbol: symbol,
              heapCalls: (collecting: collecting, retainingNothing: const {}),
            )
            case final function)
          LirFunction(function.declaration, [
            for (final block in function.blocks) block.replacing(direct),
          ], signature: signed(function.declaration) ?? function.signature),
    ];
    final known = collecting.length;
    for (final function in functions) {
      final calls = function.blocks
          .expand((b) => b.definitions)
          .map((d) => d.$2);
      if (calls.any((op) => op is CallDirect && op.collects)) {
        collecting.add(function.declaration);
      }
    }
    if (collecting.length == known) return functions;
  }
}

Declaration _runtimeFunction(String name) =>
    Declaration(library: growStorage.library, name: name);

/// [function], if it can be part of the runtime. It calls only what it says,
/// so it neither throws nor makes an object by itself. And no word that it
/// works out from a reference, such as an address in an object, or reads from
/// the state of the heap is needed after a call that collects, for that can move
/// or free the object and changes the state.
LirFunction _checked(
  LirFunction function,
  Map<Declaration, Declaration> named,
) {
  Declaration own(Declaration id) => named[id] ?? id;
  final name = own(function.declaration);
  final called = {
    ..._writtenFunctions,
    ..._allocating,
    moveBytes,
    fillBytes,
    ..._primitives,
    for (final name in _namedCalls.keys) _runtimeFunction(name),
  };
  Never refuse(String what) =>
      throw StateError('${name.name} of the runtime $what.');
  for (final block in function.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is CallDirect && !called.contains(own(op.target))) {
        refuse('calls ${op.target.name}');
      }
    }
  }
  if (_keepsAddress(function)) refuse('needs an address after a collection');
  return function;
}

/// Whether [function] needs a word after a call that collects which it made of
/// a reference or read from the state of the heap before.
bool _keepsAddress(LirFunction function) {
  final references = <ValueId>{
    for (final i in function.signature.references) function.parameters[i],
  };
  final made = <ValueId>{}, states = <ValueId>{};
  final parameters = {for (final b in function.blocks) b.id: b.parameters};
  // A value is a reference or made of one if any way brings it one.
  for (var known = -1; known != references.length + made.length;) {
    known = references.length + made.length;
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is LoadReference ||
            op is CallDirect && op.signature.returnsReference ||
            op is CopyI64 && references.contains(op.value) ||
            op is SelectI64 &&
                references.contains(op.ifTrue) &&
                references.contains(op.ifFalse)) {
          references.add(id);
        } else if (op is DataAddress && op.symbol == heapState) {
          states.add(id);
        } else if (op is LoadWord && states.contains(op.address)) {
          made.add(id);
        } else if (op is ComputeOp &&
            op is! Comparison &&
            op.inputs.any((v) => references.contains(v) || made.contains(v))) {
          made.add(id);
        }
      }
      for (final edge in block.end.edges) {
        for (final (i, v) in edge.arguments.indexed) {
          final to = parameters[edge.block]![i];
          if (references.contains(v)) references.add(to);
          if (made.contains(v)) made.add(to);
        }
      }
    }
  }
  final live = {for (final b in function.blocks) b.id: <ValueId>{}};
  for (var changed = true; changed;) {
    changed = false;
    for (final block in function.blocks.reversed) {
      final now = {
        for (final edge in block.end.edges) ...live[edge.block]!,
        ...block.end.inputs,
      };
      for (final (id, op) in block.definitions.reversed) {
        now.remove(id);
        if (op is CallOp && op.collects && now.any(made.contains)) return true;
        now.addAll(op.inputs);
      }
      now.removeAll(block.parameters);
      changed = changed || now.length != live[block.id]!.length;
      live[block.id] = now;
    }
  }
  return false;
}
