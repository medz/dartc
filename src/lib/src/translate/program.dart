import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_driver/dartc_driver.dart' as ssa;

import 'apply_table.dart';
import 'builder.dart';
import 'c_header.dart';
import 'captures.dart';
import 'classes.dart';
import 'closure.dart';
import 'closure_table.dart';
import 'constant_table.dart';
import 'creators.dart';
import 'deferred.dart';
import 'dispatch.dart';
import 'dynamic_shape.dart';
import 'dynamic_table.dart';
import 'entry.dart';
import 'exports.dart';
import 'expression.dart';
import 'field_table.dart';
import 'forwarders.dart';
import 'function_objects.dart';
import 'function_table.dart';
import 'global_table.dart';
import 'levels.dart';
import 'members.dart';
import 'native_table.dart';
import 'reasons.dart';
import 'runtime_links.dart';
import 'runtime_needs.dart';
import 'scope.dart';
import 'statement.dart';
import 'test_table.dart';
import 'type_functions.dart';
import 'type_table.dart';
import 'type_values.dart';
import 'types.dart';

/// Finds the functions a program needs and translates each once.
///
/// Functions, classes and selectors only grow and are bounded by the source.
final class ProgramTranslator(
  final SourceProgram program,
  @override final Target target, {
  @override required final bool checksAssertions,
  @override final Map<ssa.Declaration, String> leaves = const {},
  @override final Set<ssa.Declaration> leafExports = const {},

  /// Where to record why functions are part of the program, if anywhere.
  final Reasons? reasons,
}) with TypeValues {
  SourceUnit get _unit => program.main.units.first;
  @override
  late final bool hasNativeAssets = _links.hasNativeAssets;
  @override
  LibraryElement get core =>
      program.main.element.typeProvider.objectElement.library;
  late final _declarations = Declarations([
    ...program.libraries,
    ...program.sdk,
  ]);
  late final _classes = ClassTable(_declarations);
  late final _dispatch = DispatchBuilder(this, _declarations, _unit);
  @override
  late final ConstantTable constants = ConstantTable(
    _declarations,
    _classes,
    core,
    boxElement,
    (uri) => _links.library(uri),
    (object) => _objects.constant(object),
    (types) => typeTable.list(types),
    typeObject,
    (class_) => _dispatch.instantiate(_work.creates(class_)),
  );

  @override
  late final TypeTable typeTable = TypeTable(this, _classes, constants);
  late final _typeFunctions = TypeFunctions(this, _unit, _classes, typeTable);
  late final _closures = ClosureTable(
    this,
    _unit,
    (element) => _creators.of(element),
  );
  late final _dynamics = DynamicTable(this, _unit);
  late final _fields = FieldTable(this, _declarations, _classes);
  late final _tests = TestTable(_classes);
  late final _applications = ApplyTable(this, _unit);
  late final _forwarders = ForwarderTable(this, _declarations, _unit);
  late final _links = RuntimeLinks(program, core, createdClass, constants);
  late final _globals = GlobalTable(this, _declarations, constants, schedule);
  late final _functions = FunctionTable(this, _declarations);
  late final _work = Worklist.of(reasons, () => _functionSources);
  final _captures = <AstNode, Captures>{};
  final _cells = <HirType, HirClass>{};

  /// The functions of closures and local variables.
  final _bodies = <HirFunction>[];
  late final _creators = CreatorTable(this, _unit);

  /// The classes of local functions and variables that are no values.
  final _localClasses = <HirClass>[];
  var _hasStringOperations = false;
  var _hasNativeMessageEntry = false;

  @override
  HirVirtualCall virtualCall(
    ExecutableElement member,
    HirSelector selector,
    HirValue receiver,
    Iterable<HirValue> arguments,
    HirTypeTest? bound,
  ) {
    final operation = switch (selector.name) {
      'toLowerCase' => HirStringOperation.lowerCase,
      'endsWith' => HirStringOperation.endsWith,
      _ => null,
    };
    final stringOperation =
        operation != null &&
            member.library.isDartCore &&
            const {
              'String',
              '_StringBase',
              '_OneByteString',
              '_TwoByteString',
            }.contains(member.enclosingElement?.displayName)
        ? operation
        : null;
    if (stringOperation != null) _hasStringOperations = true;
    return HirVirtualCall(
      selector,
      receiver,
      arguments,
      bound: bound,
      stringOperation: stringOperation,
    );
  }

  late final _needs = RuntimeNeeds(_links, runtime);

  HirModule translate() {
    final entry = program.main.element.entryPoint;
    if (entry == null) _fail('The program has no main function.');
    final start = _work.root(
      'the entry of the program',
      () => EntryTranslator(this, _unit, entry, _functions.of(entry))..begin(),
    );
    _translateAll();
    start.finish(_needs.eventLoop, _typeFunctions.finalizeAll, _needs.exitCode);
    return _module(start.function, const {});
  }

  /// The library with its own exports, if it has any, and a header for all.
  ({HirModule? module, String header}) translateLibrary() {
    final exports = exportsOf(program), table = ExportTable(this);
    if (exports.isEmpty) _fail('The library exports no functions.');
    _work.root('exported', () => exports.forEach(table.add));
    final header = HeaderWriter(natives.types).write(exports);
    if (table.functions.isEmpty) return (module: null, header: header);
    _translateAll();
    final start = HirFunction('start', const [])
      ..define([HirBlock()..end(HirReturn())]);
    return (module: _module(start, table.functions), header: header);
  }

  /// Stops with [message] about the whole program.
  Never _fail(String message) =>
      throw CompileFailure([_unit.problemAt(0, message)]);

  /// Translates all that what is translated already can reach.
  void _translateAll() {
    do {
      _work.drain();
      _work.root('needed by the runtime', _addRuntime);
    } while (_dispatch.update(_work.entry) ||
        _work.any([
          ('calls of functions that are values', _closures.update),
          ('dynamic calls', _updateDynamics),
          ('Function.apply', () => _applications.update(_closures.closures)),
          (
            'tests of types',
            () => _typeFunctions.update(_dispatch.classes, _closures.closures),
          ),
        ]) ||
        _work.hasWork);
    _work.root('tests of types', _typeFunctions.finish);
  }

  bool _updateDynamics() => _dynamics.update(
    _dispatch.classes.where(
      (class_) => !RuntimeLinks.isRuntime(class_.library),
    ),
    _classes.classOf,
    _closures.closures,
    _functionClass,
  );

  HirModule _module(HirFunction start, Map<String, HirFunction> exports) {
    final module = HirModule(
      start,
      [start, ...exports.values, ..._allFunctions],
      classes: [
        ..._dispatch.classes.map(_classes.classOf),
        for (final closure in _closures.closures) closure.class_,
        ..._localClasses,
        ..._cells.values,
        ?_typeFunctions.tableClass,
        ?_typeFunctions.supertypeIndexClass,
      ],
      dispatch: {
        ..._dispatch.result(_classes.classOf, _closures, _functionClass),
        ..._closures.dispatch,
        ..._dynamics.dispatch,
        ..._typeFunctions.dispatch,
        ..._applications.dispatch,
      },
      globals: [..._globals.globals, ...natives.globals, ...deferred.globals],
      tests: _tests.results(
        _dispatch.classes,
        _closures.closures,
        _functionClass,
      ),
      likely: _dispatch.likely(_classes.classOf),
      integers: _dispatch.created(boxElement(.integer), _classes.classOf),
      allocate: _needs.allocate,
      remember: _needs.remember,
      raise: _needs.raise,
      stackOverflow: _needs.stackOverflow,
      uncaught: _needs.uncaught,
      callback: _needs.callback,
      api: _needs.api,
      spawned: _needs.spawned,
      handleImmediateKill: _needs.handleImmediateKill,
      exports: exports,
      eventLoop: _needs.eventLoop,
      isInstance: _needs.isInstance,
      castTo: _needs.castTo,
      sealedTypes: _needs.sealedTypes,
      topTypes: _needs.topTypes,
      hasStringOperations: _hasStringOperations,
      hasNativeMessageEntry: _hasNativeMessageEntry,
    );
    _needs.addInterruptChecks(module.functions);
    _work.finish(
      module,
      () => [..._functions.declared, ..._fields.declared, ..._globals.declared],
    );
    return module;
  }

  Iterable<HirFunction> get _allFunctions => _functionSources.expand((s) => s);

  /// What [_allFunctions] are of.
  List<Iterable<HirFunction>> get _functionSources => [
    _functions.all,
    _globals.getters,
    _fields.functions,
    _dispatch.made,
    _closures.made,
    _dynamics.made,
    _bodies,
    _creators.functions,
    _typeFunctions.functions,
    _links.functions,
    _applications.functions,
    _forwarders.functions,
  ];

  /// Adds what the functions found so far need of the runtime.
  void _addRuntime() {
    if (_closures.closures.isNotEmpty) createdClass(_functionClass);
    _needs.addInstanceTests(_functions.contains, sealedTypes, topTypes);
    _needs.update(_allFunctions, _functions.contains);
  }

  @override
  HirFunction runtime(String name) => functionOf(_links.function(name))!;

  @override
  Captures capturesOf(AstNode declaration) =>
      _captures[declaration] ??= Captures.of(declaration);

  @override
  HirClass cellClass(HirType type) {
    _needs.addAllocation();
    return _cells[type] ??= HirClass('cell of ${type.dartName}', null, [
      HirField('value', type),
    ]);
  }

  @override
  void addClosure(Closure closure) {
    _closures.add(closure);
    _needs.addAllocation();
  }

  @override
  void addLocalFunction(HirFunction function) {
    _work.local(function);
    _bodies.add(function);
  }

  @override
  void addLocalClass(HirClass class_) {
    _localClasses.add(class_);
    _needs.addAllocation();
  }

  @override
  HirSelector callSelector(int types, int positional, List<String> named) =>
      _closures.selectorOf(types, positional, named);

  /// Whether the program declares [element].
  bool _declares(ExecutableElement element) =>
      _declarations[element is ConstructorElement
          ? element.enclosingElement
          : element] !=
      null;

  late final _objects = FunctionObjects(_closures, typeTable, _declares);

  @override
  HirConstObject? functionObject(
    ExecutableElement element,
    FunctionType type,
  ) => _objects.of(element, type);

  @override
  HirValue? instantiate(
    FunctionBuilder builder,
    ExecutableElement element,
    List<DartType> types,
  ) {
    _needs.addAllocation();
    return _objects.instantiate(builder, element, types);
  }

  @override
  ClassElement runtimeClass(String name) => _links.heapClass(name);

  @override
  ClassElement get functionClass => core.getClass('Function')!;

  /// The class of objects that are functions.
  ClassElement get _functionClass => core.getClass('_Closure')!;

  @override
  void addCallbacks() => _needs.addCallbacks();

  @override
  void addSpawning() => _needs.addSpawning();

  @override
  void addApi() => _needs.addApi();

  @override
  void addNativeMessageEntry() => _hasNativeMessageEntry = true;

  @override
  void addNativeFinalizers() => _typeFunctions.addNativeFinalizers(runtime);

  @override
  late final NativeTable natives = NativeTable(this, _unit);

  @override
  late final DeferredTable deferred = DeferredTable(this, _unit);

  @override
  ClassElement get futureClass => core.typeProvider.futureElement;

  @override
  FunctionType runtimeFunctionType(String name) => _links.functionType(name);

  @override
  ClassElement get recordClass => core.getClass('_Record')!;

  @override
  HirField? argumentsOf(Level level) => _classes.argumentsOf(level);

  @override
  HirSelector tearOffSelector(
    ExecutableElement element,
    InterfaceElement receiver,
  ) => _work.calls(_dispatch.tearOffSelector(element, receiver), receiver);

  @override
  HirValue tearOff(
    FunctionBuilder builder,
    Implementation found,
    HirValue receiver, {
    bool isForwarder = false,
    InterfaceElement? class_,
  }) {
    _needs.addAllocation();
    return _closures.tearOff(
      builder,
      found,
      receiver,
      isForwarder: isForwarder,
      class_: class_,
    );
  }

  @override
  HirValue extensionTearOff(
    FunctionBuilder builder,
    MethodElement element,
    HirValue receiver,
    HirValue? types,
  ) {
    _needs.addAllocation();
    return _closures.extensionTearOff(builder, element, receiver, types);
  }

  @override
  HirSelector get applySelector => _applications.use();

  @override
  HirValue partial(
    FunctionBuilder builder,
    HirValue function,
    (HirValue, int) types,
  ) {
    _needs.addAllocation();
    return _closures.partial(builder, function, types);
  }

  @override
  HirFunction forwarderOf(Level level, ExecutableElement element) =>
      _forwarders.of(level, element);

  @override
  void translateBody(
    FunctionBuilder builder,
    FunctionBody body, [
    HirCoroutine? coroutine,
  ]) {
    StatementTranslator(this, builder).body(body);
    if (builder.finish(coroutine) case final frame?) addLocalClass(frame);
  }

  @override
  HirValue evaluate(FunctionBuilder builder, Expression node, DartType type) =>
      ExpressionTranslator(this, builder).valueTo(node, type);

  @override
  HirSelector dynamicSelector(DynamicShape shape) =>
      _dynamics.selectorOf(shape);

  @override
  HirFunction dynamicNull(HirSelector selector) =>
      _dynamics.forNull(selector, core.getClass('Null')!);

  @override
  HirStatic text(String value) => HirStatic(constants.text(value));

  @override
  void schedule(HirFunction function, void Function() work) =>
      _work.schedule(function, work);

  @override
  HirClass boxClass(HirType type) => createdClass(boxElement(type));

  @override
  ClassElement boxElement(HirType type) => core.getClass(boxName(type))!;

  @override
  HirConstObject boxOf(Object value) => constants.box(value);

  @override
  HirTypeTest get errorTest => _tests.extendsOf(core.getClass('Error')!);

  @override
  TestTable get tests => _tests;

  @override
  HirTypeTest testOf(InterfaceElement class_) => _tests.testOf(class_);

  @override
  HirFunction? functionOf(ExecutableElement element) {
    final library = element.library;
    if ('${library.uri}' == 'dart:_heap/program.dart') {
      final name = element.displayName;
      if (name == 'outOfMemory') return _links.exhaustion('OutOfMemoryError');
      return _typeFunctions.named(name);
    }
    return _declarations[element] == null ? null : _functions.of(element);
  }

  @override
  bool declares(InstanceElement class_) =>
      _declarations[class_.baseElement] != null;

  @override
  HirClass classAt(Level level) => _classes.atLevel(level);

  @override
  GlobalVariable? globalOf(PropertyInducingElement element) =>
      _globals.of(element);

  @override
  HirInstruction? constantOf(HirType? type, DartObject? object) =>
      constants.of(type, object)?.instruction;

  @override
  HirInstruction defaultOf(FormalParameterElement parameter) =>
      constants.defaultOf(parameter);

  @override
  HirFunction memberOf(Level level, ExecutableElement element) =>
      _functions.of(element, level);

  @override
  HirFunction? functionAt(
    Level level,
    ExecutableElement member,
    int positional,
    List<String> named,
    Reject reject, {
    bool isUnboxed = false,
    bool orForwarder = false,
  }) => _dispatch.functionAt(
    level,
    member,
    positional,
    named,
    reject,
    isUnboxed: isUnboxed,
    orForwarder: orForwarder,
  );

  @override
  Level levelOf(InterfaceElement class_) => _classes.levels.of(class_);

  @override
  HirFunction initializerOf(ConstructorElement element) =>
      _functions.of(element);

  @override
  HirFunction factoryOf(ConstructorElement element) {
    final name = RuntimeLinks.environmentFunction(element);
    return name == null ? _functions.of(element) : runtime(name);
  }

  @override
  HirClass createdClass(InterfaceElement element) {
    final class_ = _classes.classOf(element);
    _dispatch.instantiate(_work.creates(element));
    _needs.addAllocation();
    return class_;
  }

  @override
  FieldPlace fieldOf(Level level, FieldElement element) =>
      _classes.fieldOf(level, element);

  @override
  HirValue loadField(
    FunctionBuilder builder,
    Level level,
    FieldElement element,
    HirValue object,
  ) => _fields.load(builder, level, element, object);

  @override
  void storeField(
    FunctionBuilder builder,
    Level level,
    FieldElement element,
    HirValue object,
    HirValue value,
  ) => _fields.store(builder, level, element, object, value);

  @override
  HirSelector selectorOf(
    ExecutableElement member,
    InterfaceElement receiver,
    int positional,
    List<String> named,
    Reject reject, {
    required bool isOwn,
  }) => _work.calls(
    _dispatch.selectorOf(
      member,
      receiver,
      positional,
      named,
      reject,
      isOwn: isOwn,
    ),
    receiver,
  );
}
