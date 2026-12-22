part of '../dartc_driver.dart';

/// Follow calls from the actual object. A C export needing only a mutex
/// has no worker pool, stack or condition-variable code.
NativeObject _closedObject(NativeObject object, Target target) {
  if (!hostOf(target).hasOwnServices) return object;
  final imports = object.externals.toSet();
  bool defines(Declaration id) =>
      object.text.symbols.containsKey(_serviceSymbol(id));
  final functions = _ownFunctions(
    target,
    imports,
    workers: defines(threadMain),
    resources: defines(closeResourcesAtExit),
  );
  return object.including(
    functions,
    imports: imports,
    zeroFill: {
      if (transferStorage(object.text.relocations).isEmpty)
        for (final f in functions) ...transferStorage(f.relocations),
    },
  );
}

String _localService(String name) => 'linux.local.$name';

const _serviceLibraries = {'libc', 'linux', 'system', windowsLibrary};

bool _isService(Declaration id) => _serviceLibraries.contains(id.library);

String _privateService(Declaration id, Set<String> local) {
  final name = _serviceSymbol(id);
  local.add(name);
  return _localService(name);
}

typedef _OwnServices = ({
  Map<Declaration, LirFunction Function()> bodies,
  Map<Declaration, int> calls,
});

_OwnServices _servicesOf(
  Target target, {
  required bool foreign,
  required bool workers,
  required bool resources,
}) => target.kernel == .windows
    ? (
        bodies: windowsServices(workers: workers, resources: resources),
        calls: windowsServiceCalls,
      )
    : (
        bodies: linuxServices(
          foreign: foreign,
          workers: workers,
          resources: resources,
        ),
        calls: linuxServiceCalls,
      );

/// Give services local names in a program of the compiler in src/. Its
/// code keeps its own ABI, including any references to host pthread objects,
/// the process allocator, or the C library's errno.
List<Fragment> _ownFunctions(
  Target target,
  Set<String> imports, {
  bool isolated = false,
  bool workers = false,
  bool resources = false,
}) {
  final (:bodies, :calls) = _servicesOf(
    target,
    foreign: imports.contains(openLibrary.name),
    workers: workers,
    resources: resources,
  );
  final services = {
    for (final entry in bodies.entries) _serviceSymbol(entry.key): entry.value,
  };
  final pending = imports.toList();
  final functions = <Fragment>[];
  String label(String name) => isolated ? _localService(name) : name;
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
      final leaf = serviceLeafFor(target, name, label(name));
      if (leaf != null) {
        functions.add(leaf);
      } else if (isolated) {
        throw StateError('Unbound Linux service $name');
      }
      continue;
    }
    final body = build();
    assert(() {
      verifyLir(body, calls);
      return true;
    }());
    functions.add(emitNativeFunction(target, body, label(name), symbol));
  }
  return functions;
}
