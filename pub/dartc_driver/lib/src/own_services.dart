part of '../dartc_driver.dart';

/// Follow calls from the actual object. A C export needing only a mutex
/// has no worker pool, stack or condition-variable code.
NativeObject _closedObject(
  NativeObject object,
  Target target, {
  required bool isCommand,
  bool isHosted = false,
}) {
  if (servicesOf(target) == null) return object;
  final imports = object.externals.toSet();
  bool defines(Declaration id) =>
      object.text.symbols.containsKey(_serviceSymbol(id));
  final functions = _ownFunctions(
    target,
    imports,
    workers: defines(threadMain),
    libraryIsolates: defines(openHost) || defines(openThreadHost),
    resources: defines(closeResourcesAtExit),
    isCommand: isCommand,
    isHosted: isHosted,
  );
  final defined = transferStorage(object.text.relocations);
  return object.including(
    functions,
    imports: imports,
    zeroFill: {for (final f in functions) ...transferStorage(f.relocations)}
      ..removeWhere((name, _) => defined.containsKey(name)),
  );
}

const _serviceLibraries = {'libc', 'linux', 'system', windowsLibrary};

bool _isService(Declaration id) => _serviceLibraries.contains(id.library);

/// The services among [imports], which then holds only what no service gives.
List<Fragment> _ownFunctions(
  Target target,
  Set<String> imports, {
  bool workers = false,
  bool libraryIsolates = false,
  bool resources = false,
  bool isCommand = false,
  bool isHosted = false,
}) {
  final pending = imports.toList();
  String symbol(Declaration id) {
    final name = _serviceSymbol(id);
    if (!_isService(id)) return name;
    if (imports.add(name)) pending.add(name);
    return name;
  }

  final system = servicesOf(target)!;
  final calls = system.calls;
  final bodies = system.bodies(
    symbol: symbol,
    isCommand: isCommand,
    // An unloadable library using pthreads can use the host allocator.
    // Private size classes would keep their pages after the image is gone.
    foreign:
        isHosted ||
        libraryIsolates ||
        imports.contains(openLibrary.name) ||
        imports.contains(findSymbol.name),
    workers: workers,
    resources: resources,
  );
  final services = {
    for (final entry in bodies.entries) _serviceSymbol(entry.key): entry.value,
  };
  final functions = <Fragment>[];
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    final build = services[name];
    if (build == null) {
      final leaf = serviceLeafFor(target, name, name);
      if (leaf != null) functions.add(leaf);
      continue;
    }
    final body = build();
    assert(() {
      verifyLir(body, calls);
      return true;
    }());
    functions.add(emitNativeFunction(target, body, name, symbol));
  }
  return functions;
}
