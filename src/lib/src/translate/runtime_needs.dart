import 'package:analyzer/dart/element/element.dart';
import 'package:dartc_compiler/hir.dart';

import 'runtime_links.dart';

/// What a program needs of the runtime.
final class RuntimeNeeds(
  final RuntimeLinks _links,
  final HirFunction Function(String name) _runtime,
) {
  HirFunction? get allocate => _allocate;
  HirFunction? get remember => _remember;
  HirFunction? get raise => _raise;
  HirFunction? get stackOverflow => _stackOverflow;
  HirFunction? get uncaught => _uncaught;
  HirFunction? get eventLoop => _eventLoop;
  HirFunction? get callback => _callback;
  HirFunction? get spawned => _spawned;
  HirFunction? get api => _api;
  HirFunction? _allocate, _remember, _raise, _stackOverflow, _uncaught;
  HirFunction? get exitCode => _exitCode;
  HirFunction? get handleImmediateKill => _handleKill;
  HirFunction? _handleKill;
  HirFunction? _eventLoop, _callback, _exitCode, _spawned, _api, _pollKill;

  HirFunction? get isInstance => _isInstance;
  HirFunction? _isInstance;
  HirFunction? get castTo => _castTo;
  HirFunction? _castTo;
  Map<HirConstObject, HirTypeTest> get sealedTypes => _sealedTypes;
  var _sealedTypes = const <HirConstObject, HirTypeTest>{};
  Set<HirConstObject> get topTypes => _topTypes;
  var _topTypes = const <HirConstObject>{};

  /// Says that it tests objects against types that it makes, if [has] the
  /// runtime function for that, where those of [sealed] are decided by the
  /// classes of the objects, and every value is of those of [top].
  void addInstanceTests(
    bool Function(ExecutableElement) has,
    Map<HirConstObject, HirTypeTest> Function() sealed,
    Set<HirConstObject> Function() top,
  ) {
    if (_castTo == null && has(_links.function('castTo'))) {
      _castTo = _runtime('castTo');
    }
    if (_isInstance != null || !has(_links.function('isInstance'))) return;
    _isInstance = _runtime('isInstance');
    _sealedTypes = sealed();
    _topTypes = top();
  }

  /// Says that it creates objects.
  void addAllocation() {
    _allocate ??= _runtime('allocate');
    _remember ??= _runtime('remember');
  }

  /// Says that C calls it.
  void addCallbacks() => _callback ??= _runtime('runCallback');

  /// Says that C can call the functions of the Dart API.
  void addApi() => _api ??= _runtime('runApi');

  /// Says that it starts isolates.
  void addSpawning() => _spawned ??= _runtime('runSpawned');

  /// Adds what [functions], which are those known so far, need.
  void update(
    Iterable<HirFunction> functions,
    bool Function(ExecutableElement) has,
  ) {
    if (_links.schedulers.any(has)) _eventLoop ??= _runtime('runEventLoop');
    if (_links.setExitCode case final setter? when has(setter)) {
      _exitCode ??= _runtime('exitCode');
    }
    if (_links.kill case final kill? when has(kill)) {
      _pollKill ??= _runtime('pollImmediateKill');
      _handleKill ??= _runtime('handleImmediateKill');
    }
    if (!functions.any(_canThrow)) return;
    _stackOverflow ??= _links.exhaustion('StackOverflowError');
    _raise ??= _runtime('raise');
    _uncaught ??= _runtime('reportUncaught');
  }

  /// Whether [function] throws, or calls what may use up the stack.
  static bool _canThrow(HirFunction function) => function.blocks.any(
    (block) =>
        block.terminator is HirInvoke ||
        block.terminator is HirThrow ||
        block.instructions.any((instruction) => instruction is HirCalling),
  );

  /// Each cycle contains an edge to a block already seen in any total order.
  /// Function entries cover recursion. Insert calls before optimization so a
  /// poll in an inlined body remains at its original interruption point.
  void addInterruptChecks(Iterable<HirFunction> functions) {
    final poll = _pollKill;
    if (poll == null) return;
    for (final function in functions) {
      if (!function.canInterrupt) continue;
      final seen = <HirBlock>{}, checks = {function.entry};
      for (final block in function.blocks) {
        seen.add(block);
        for (final edge in block.terminator!.edges) {
          if (seen.contains(edge.target)) checks.add(edge.target);
        }
      }
      for (final block in checks) {
        block.instructions.insert(0, HirCall(poll, const []));
      }
    }
  }
}
