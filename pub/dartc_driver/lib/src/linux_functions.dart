part of '../dartc_driver.dart';

/// Follow calls from the actual object. A C export needing only a mutex
/// has no worker pool, stack or condition-variable code.
NativeObject _closedObject(
  NativeObject object,
  Target target, {
  bool command = false,
}) {
  if (target.system != .linux) return object;
  final imports = object.externals.toSet();
  // Only the command's owner can reach a closed pair. Host callers may
  // enter concurrently, and an arbitrary lookup can cross allocator ABIs.
  final slots =
      command &&
      !imports.contains(openLibrary.name) &&
      imports.contains(nativeAllocate.name) &&
      imports.contains(nativeFree.name);
  bool defines(Declaration id) =>
      object.text.symbols.containsKey(_serviceSymbol(id));
  final functions = _linuxFunctions(
    target,
    imports,
    workers: defines(threadMain),
    resources: defines(closeResourcesAtExit),
    slots: slots,
  );
  return object.including(
    functions,
    imports: imports,
    zeroFill: {
      if (slots) linuxNativeSlots: linuxNativeBytes,
      if (transferStorage(object.text.relocations).isEmpty)
        for (final f in functions) ...transferStorage(f.relocations),
    },
  );
}

String _localLinux(String name) => 'linux.local.$name';

bool _isService(Declaration id) =>
    id.library == 'libc' || id.library == 'linux';

String _privateService(Declaration id, Set<String> local) {
  final name = _serviceSymbol(id);
  local.add(name);
  return _localLinux(name);
}

/// Give services local names in a program of the compiler in src/. Its
/// code keeps its own ABI, including any references to host pthread objects,
/// the process allocator, or the C library's errno.
List<Fragment> _linuxFunctions(
  Target target,
  Set<String> imports, {
  bool isolated = false,
  bool workers = false,
  bool resources = false,
  bool slots = false,
}) {
  final services = {
    for (final entry in linuxServices(
      foreign: imports.contains(openLibrary.name),
      workers: workers,
      resources: resources,
      slots: slots,
    ).entries)
      _serviceSymbol(entry.key): entry.value,
  };
  final pending = imports.toList();
  final functions = <Fragment>[];
  String label(String name) => isolated ? _localLinux(name) : name;
  String symbol(Declaration id) {
    final name = _serviceSymbol(id);
    if (!_isService(id)) return name;
    if (imports.add(name)) pending.add(name);
    return label(name);
  }

  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    final build = services[name];
    if (build == null) {
      final leaf = linuxLeafFor(target, name, label(name));
      if (leaf != null) {
        functions.add(leaf);
      } else if (isolated) {
        throw StateError('Unbound Linux service $name');
      }
      continue;
    }
    final body = build();
    assert(() {
      verifyLir(body, linuxServiceCalls);
      return true;
    }());
    functions.add(emitNativeFunction(target, body, label(name), symbol));
  }
  return functions;
}
