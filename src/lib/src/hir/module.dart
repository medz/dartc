import 'block.dart';
import 'class.dart';
import 'global.dart';
import 'value.dart';

/// A function compiled elsewhere, called by its symbol with the platform's C
/// convention. It uses the same heap and frame maps.
final class HirLeafFunction(
  @override final String name,
  Iterable<HirType> parameters,
  @override final HirType? result,
  final List<HirClass> creates,
  final List<HirFunction> calls,
) extends HirCallable {
  @override
  final List<HirType> parameters = .unmodifiable(parameters);
}

/// A function, which may be called before its body is known.
///
/// One that [checksStack] throws instead of running where the stack is used up.
final class HirFunction(
  @override final String name,
  Iterable<HirType> parameters, [
  @override final HirType? result,
  final bool checksStack = true,

  /// Shared by the applications of one mixin member.
  final Object? mixinMember,

  /// Whether calls stay calls, as `@pragma('vm:never-inline')` asks: for paths
  /// that are rarely taken.
  final bool staysCalled = false,

  /// The name used by SSA callers.
  final String? linkedAs,
]) extends HirCallable {
  @override
  final List<HirType> parameters = .unmodifiable(parameters);
  List<HirBlock>? _blocks;

  /// Whether asynchronous isolate control may interrupt this Dart frame.
  bool get canInterrupt => _canInterrupt;
  var _canInterrupt = false;

  /// The body, whose first block is its entry.
  List<HirBlock> get blocks =>
      _blocks ?? (throw StateError('$name has no body.'));
  HirBlock get entry => blocks.first;

  /// Supplies the body, once.
  void define(Iterable<HirBlock> blocks, {bool canInterrupt = false}) {
    if (_blocks != null) throw StateError('$name already has a body.');
    _blocks = .unmodifiable(blocks);
    _canInterrupt = canInterrupt;
  }

  /// Discard the body while preserving its signature and identity.
  void releaseBody() => _blocks = null;

  /// Replaces the body by one that does the same.
  void redefine(Iterable<HirBlock> blocks) {
    if (_blocks == null) throw StateError('$name has no body.');
    _blocks = .unmodifiable(blocks);
  }
}

/// A whole program, started by [main], which takes no arguments.
///
/// [functions] includes [main] and everything it can call, and [classes] every
/// class it creates objects of. [dispatch] gives the function for a selector
/// and a class whose objects can receive it; its first parameter is the
/// receiver, and [tests] the classes that pass a test.
///
/// A library has [exports], which do the work of functions of C by their names,
/// given the addresses of the block of the call and of what is passed on the
/// stack, and [eventLoop], which does what those left to be done later.
///
/// Objects that receive calls of a selector are often of the classes that
/// [likely] gives for it.
///
/// Integers are boxed in objects of [integers], or in references themselves.
///
/// [raise] throws an exception with its trace. [stackOverflow]
/// throws its error.
/// [uncaught] reports an exception that ends the program. [callback] does what
/// a function of C that the program made does, given its number, the address
/// of the block of the call, and that of what is passed on the stack.
/// [api] does what a function of the Dart API that C calls does, given its
/// number and the address of the block of the call.
/// [spawned] runs an isolate other than the first on a thread of its own, given
/// the address of a word that has where the data of the isolate is.
/// [isInstance] tells whether an object is of a type that the program made;
/// where that type is a key of [sealedTypes], no class is of it but those
/// that pass the test it gives. [castTo] throws unless an object is of such a
/// type, which it is if its class passes that test. Every value, null too, is
/// of each of [topTypes].
final class HirModule(
  final HirFunction main,
  Iterable<HirFunction> functions, {
  Iterable<HirClass> classes = const [],
  Map<HirSelector, Map<HirClass, HirFunction>> dispatch = const {},
  Iterable<HirGlobal> globals = const [],
  Map<HirTypeTest, Set<HirClass>> tests = const {},
  final Map<HirSelector, List<HirClass>> likely = const {},
  final HirClass? integers,
  final HirFunction? raise,
  final HirFunction? stackOverflow,
  final HirFunction? uncaught,
  final HirFunction? callback,
  final HirFunction? api,
  final HirFunction? spawned,

  /// The shared slow path for pending immediate isolate control.
  final HirFunction? handleImmediateKill,
  Map<String, HirFunction> exports = const {},
  final HirFunction? eventLoop,
  final HirFunction? isInstance,
  final HirFunction? castTo,
  Map<HirConstObject, HirTypeTest> sealedTypes = const {},
  Set<HirConstObject> topTypes = const {},
  final bool hasStringOperations = false,

  /// Whether C has an entry that can queue messages for this program.
  final bool hasNativeMessageEntry = true,
}) {
  /// The numbers of classes whose objects code compiled elsewhere reads.
  Map<HirClass, int> get fixedNumbers => {
    for (final class_ in classes) class_: ?class_.fixedNumber,
  };

  final Map<HirConstObject, HirTypeTest> sealedTypes = .unmodifiable(
    sealedTypes,
  );
  final Set<HirConstObject> topTypes = .unmodifiable(topTypes);
  final Map<String, HirFunction> exports = .unmodifiable(exports);
  final Map<HirTypeTest, Set<HirClass>> tests = .unmodifiable(tests);
  final List<HirGlobal> globals = .unmodifiable(globals);
  final List<HirClass> classes = .unmodifiable(classes);

  /// For each field, the classes of which it is the only one: those whose
  /// boxes have it.
  late final boxes = () {
    final boxes = <HirField, Set<HirClass>>{};
    for (final class_ in classes) {
      if (class_.fields case [final field]) {
        (boxes[field] ??= {}).add(class_);
      }
    }
    return boxes;
  }();
  final Map<HirSelector, Map<HirClass, HirFunction>> dispatch = .unmodifiable({
    for (final MapEntry(:key, :value) in dispatch.entries)
      key: Map<HirClass, HirFunction>.unmodifiable(value),
  });
  final List<HirFunction> functions = .unmodifiable(functions);

  Iterable<HirFunction> _retain(bool Function(HirFunction) live) sync* {
    for (final function in functions) {
      if (live(function)) {
        yield function;
      } else {
        function.releaseBody();
      }
    }
  }

  /// Discards unreachable bodies and keeps the surviving virtual rows.
  HirModule retainReachable(
    bool Function(HirFunction) live,
    Map<HirSelector, Map<HirClass, HirFunction>> dispatch, {
    Iterable<HirClass>? classes,
  }) => HirModule(
    main,
    _retain(live),
    classes: classes ?? this.classes,
    dispatch: dispatch,
    globals: globals,
    tests: tests,
    likely: {
      for (final MapEntry(:key, :value) in likely.entries)
        if (dispatch[key] case final row?)
          key: value.where(row.containsKey).toList(),
    },
    integers: integers,
    raise: raise,
    stackOverflow: stackOverflow,
    uncaught: uncaught,
    callback: callback,
    api: api,
    spawned: spawned,
    handleImmediateKill: handleImmediateKill,
    exports: exports,
    eventLoop: eventLoop,
    isInstance: isInstance,
    castTo: castTo,
    sealedTypes: sealedTypes,
    topTypes: topTypes,
    hasStringOperations: hasStringOperations,
    hasNativeMessageEntry: hasNativeMessageEntry,
  );
}
