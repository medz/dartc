import 'package:dartc_compiler/lir.dart';

import 'allocate.dart';
import 'code.dart';
import 'conventions.dart';
import 'frame_region.dart';
import 'liveness.dart';
import 'machine.dart';
import 'moves.dart';
import 'roots.dart';
import 'selection.dart';
import 'stack_maps.dart';
import 'support.dart';

/// Emits one function.
final class FunctionEmitter(
  final LirFunction function,
  final Machine _machine,
  final Set<String> _fixedRoots,
) {
  final _labels = <LirBlock, CodeLabel>{};
  late final _registers = _machine.registers;

  /// What the calls keep alive, and where they continue if they throw.
  final List<StackMap> stackMaps = [];

  /// Where calls return to, and where they are in the source.
  final List<(int, LirPlace)> places = [];
  final List<ThrowTarget> throwTargets = [];
  late final _selection = Selection(function, _machine);
  late final _liveness = Liveness(function, _selection);
  late final _nonHeap = nonHeapRoots(
    function,
    _liveness.referencesAcrossCalls,
    _fixedRoots,
  );
  late final _allocation = Allocation(
    _liveness,
    _registers.values,
    _nonHeap,
    conventionalRegisters(function, _registers),
  );
  late final int _outgoing = _outgoingWords();
  late final List<InRegister> _saved = _savedRegisters();

  late final _region = _isLong
      ? null
      : FrameRegion.of(function, _liveness, _allocation, _registers);
  bool _beforeFrame = false;
  Location _temporary(Location allocated) =>
      _region!.temporary[allocated] ?? allocated;

  /// Adds the code.
  void emit() {
    for (final block in _liveness.order) {
      _labels[block] = CodeLabel();
    }
    final region = _region;
    _beforeFrame = region != null;
    // A checked call must fail before any observable work, even on a bare return.
    if (region != null && _checksStack) {
      _machine.checkFrameSpace(_frameBytes, _labels[region.entry]!);
    }
    _prologue();
    final order = _liveness.order;
    for (final (i, block) in order.indexed) {
      _next = order.elementAtOrNull(i + 1);
      _beforeFrame = region != null && region.bare.contains(block);
      _machine.bind(_labels[block]!);
      if (region != null && block == region.entry) _startFrame(block);
      for (final instruction in block.instructions) {
        if (!_selection.isFolded(instruction)) _instruction(instruction);
      }
      _terminator(block);
    }
  }

  /// The caller's registers are still untouched. Save them before installing
  /// this region's registers and stack roots.
  void _startFrame(LirBlock block) {
    _enterFrame();
    _move([
      for (final v in [..._liveness.liveIn(block), ...block.parameters])
        if (_allocation.locations[v] case final place?)
          ..._into(v, _temporary(place)),
    ]);
  }

  /// The block whose code comes next.
  LirBlock? _next;

  /// The registers that callers rely on and this function changes, the word
  /// registers last, nearest the frame address, where the collector finds
  /// them.
  ///
  /// It saves them all if a throw caught here skips the functions that would
  /// restore the others, if it calls C, which may save them where the
  /// collector cannot find them, or if it walks the stack.
  List<InRegister> _savedRegisters() {
    final used = _allocation.locations.values.toSet();
    final savesAll = function.blocks.any(
      (block) =>
          block.terminator is Invoke ||
          block.instructions.any(
            (instruction) =>
                instruction is FrameAddress ||
                instruction is Call && instruction.symbol == callNativeSymbol,
          ),
    );
    List<InRegister> saved(RegisterBank bank) => [
      for (final number in _registers.values[bank]!.preserved)
        if (InRegister(bank, number) case final register
            when savesAll || used.contains(register))
          register,
    ];
    return [
      // What calls it from C has a value of its own there.
      if (function.isEntered) InRegister(.word, _registers.isolate),
      ...saved(.float),
      ...saved(.word),
    ];
  }

  int _outgoingWords() {
    var words = 0;
    for (final block in function.blocks) {
      for (final call in callsOf(block)) {
        final extra = _registers.stackWords(call.signature);
        if (extra > words) words = extra;
      }
    }
    return words;
  }

  int _savedOffset(int index) => _frameBytes - (_saved.length - index) * 8;

  late final int _frameBytes =
      ((_outgoing + _allocation.spillCount + _saved.length) * 8 + 15) & ~15;

  /// Whether the frame is checked against the limit of the stack. One that
  /// calls nothing and is little needs no check: there is more below the
  /// limit than its caller's frame and its own.
  late final bool _checksStack =
      function.checksStack &&
      (_frameBytes > littleFrame ||
          function.blocks.any(
            (block) => callsOf(block).isNotEmpty || block.terminator is Throw,
          ));

  late final bool _hasFrame =
      _checksStack ||
      _frameBytes != 0 ||
      _registers.stackWords(function.signature) != 0 ||
      _liveness.order.any(
        (block) =>
            block.terminator is Invoke ||
            block.terminator is Throw ||
            block.instructions.any(
              (op) => op is LirCall || op is FrameAddress || op is Resume,
            ),
      );

  void _prologue() {
    if (!_beforeFrame && _hasFrame) _enterFrame();
    if (function.isEntered) {
      _machine.enterIsolate(fromArgument: function.takesIsolate);
    }
    final incoming = _registers.argumentLocations(
      function.signature,
      .incoming,
    );
    _move([
      for (final (i, parameter) in function.entry.parameters.indexed)
        ..._into(parameter, incoming[i]),
    ]);
  }

  void _enterFrame() {
    _machine.enter(
      _frameBytes,
      checksStack: _checksStack,
      // Nothing is saved yet when the frame is checked.
      onCheck: () => stackMaps.add(StackMap(_machine.offset, const [])),
    );
    _accessSaved(store: true);
  }

  void _epilogue() {
    if (!_beforeFrame) _accessSaved(store: false);
    _machine.leave(hasFrame: !_beforeFrame && _hasFrame);
  }

  void _accessSaved({required bool store}) =>
      _machine.accessAll(_saved, _savedOffset(0), store: store);

  void _accessStack(InRegister register, OnStack word, {required bool store}) {
    final (fromFrame, index) = switch (word.area) {
      // Above the saved frame and return addresses.
      .incoming => (true, word.index + 2),
      .outgoing => (false, word.index),
      .spill => (false, _outgoing + word.index),
    };
    _machine.access(register, index * 8, fromFrame: fromFrame, store: store);
  }

  /// Where [value] is.
  Location _place(LirValue value) =>
      _location(value) ??
      switch (Selection.constantOf(value)) {
        final constant? => IsConstant(constant),
        null => throw StateError('A value has no place.'),
      };

  Location? _location(LirValue value) {
    final location = _allocation.locations[value];
    return _beforeFrame && location != null ? _temporary(location) : location;
  }

  /// What copies [value] from [source] to where it is.
  List<Move> _into(LirValue value, Location source) => [
    // Parameters that nothing uses are nowhere.
    if (_location(value) case final place?)
      _between(source, place, value.type!),
  ];

  static Move _between(Location source, Location destination, LirType type) =>
      (source: source, destination: destination, bank: .of(type));

  /// The register holding [value], loading it into scratch [slot] if spilled.
  int _use(LirValue value, int slot) {
    switch (_place(value)) {
      case InRegister(:final number):
        return number;
      case IsConstant(value: final constant):
        final number = _registers.operands[RegisterBank.word]![slot];
        _machine.constant(number, constant);
        return number;
      case final OnStack word:
        final bank = RegisterBank.of(value.type!);
        final number = _registers.operands[bank]![slot];
        _accessStack(InRegister(bank, number), word, store: false);
        return number;
    }
  }

  /// Computes [value] into its own register, or through one to its spill.
  void _define(LirValue value, void Function(int register) compute) {
    switch (_place(value)) {
      case final InRegister register:
        compute(register.number);
      case IsConstant():
        throw StateError('A constant is computed.');
      case final OnStack word:
        final bank = RegisterBank.of(value.type!);
        final number = _registers.operands[bank]!.first;
        compute(number);
        _accessStack(InRegister(bank, number), word, store: true);
    }
  }

  void _move(Iterable<Move> moves) {
    final temporaries = {
      for (final MapEntry(key: bank, value: number)
          in _registers.cycles.entries)
        bank: InRegister(bank, number),
    };
    final carrier = InRegister(.word, _registers.carrier);
    for (final move in sequentialize(moves, temporaries)) {
      switch ((move.source, move.destination)) {
        case (InRegister source, InRegister destination):
          _machine.copy(source, destination);
        case (InRegister source, OnStack destination):
          _accessStack(source, destination, store: true);
        case (OnStack source, InRegister destination):
          _accessStack(destination, source, store: false);
        case (OnStack source, OnStack destination):
          _accessStack(carrier, source, store: false);
          _accessStack(carrier, destination, store: true);
        case (IsConstant(:final value), InRegister(:final number)):
          _machine.constant(number, value);
        case (IsConstant(:final value), OnStack destination):
          _machine.constant(carrier.number, value);
          _accessStack(carrier, destination, store: true);
        case (_, IsConstant()):
          throw StateError('A constant is changed.');
      }
    }
  }

  void _instruction(LirInstruction instruction) {
    switch (instruction) {
      case final LirCall call:
        _transfer(call);
        if (call.type case final type?) {
          _move(_into(call, _registers.resultLocation(type)));
        }

      case Resume(:final frame, :final code, :final exception, :final trace):
        final [first, second] = _caught;
        _move([
          _between(_place(exception), first, .ref),
          _between(_place(trace), second, .ref),
          _between(
            _place(frame),
            InRegister(.word, _registers.resumedFrame),
            .i64,
          ),
          _between(_place(code), _callee, .i64),
        ]);
        _machine.resume();
      case Packed():
        _machine.operation(instruction, 0, _operands(instruction.inputs));
      case Store(:final value):
        final [base, ...rest] = _selection.inputsOf(instruction);
        final at = _use(base, 0);
        final by = rest.length == 1 ? null : _use(rest.first, 1);
        _machine.store(instruction, at, by, switch (_place(value)) {
          IsConstant(value: 0) when _registers.zero != null => _registers.zero!,
          _ => _use(value, 2),
        }, isScaled: _selection.isScaled(instruction));
      default:
        // What nothing uses has no place.
        if (!_allocation.locations.containsKey(instruction)) return;
        final displacement = instruction is Load
            ? _selection.isolateDisplacementOf(instruction)
            : null;
        final operands = displacement == null
            ? _operands(_selection.inputsOf(instruction))
            : [_registers.isolate];
        _define(
          instruction,
          (result) => _machine.operation(
            instruction,
            result,
            operands,
            immediate: _selection.immediateOf(instruction),
            displacement: displacement,
            isScaled: _selection.isScaled(instruction),
          ),
        );
    }
  }

  List<int> _operands(List<LirValue> inputs) => [
    for (final (i, input) in inputs.indexed) _use(input, i),
  ];

  List<InRegister> get _caught => [
    for (final number in _registers.caught) InRegister(.word, number),
  ];

  InRegister get _callee => InRegister(.word, _registers.callee);

  /// Makes [call], leaving its result where calls leave it, and records what
  /// it keeps alive.
  void _transfer(LirCall call) {
    final outgoing = _registers.argumentLocations(call.signature, .outgoing);
    final (arguments, address) = switch (call) {
      Call(:final arguments) => (arguments, null),
      CallIndirect(:final arguments, :final address) => (arguments, address),
      Alloc(:final size) => ([size], null),
    };
    _move([
      for (final (i, argument) in arguments.indexed)
        _between(_place(argument), outgoing[i], argument.type!),
      if (address != null) _between(_place(address), _callee, .ptr),
    ]);
    switch (call) {
      case Call(:final symbol):
        _machine.call(symbol, call.signature);
      case CallIndirect():
        _machine.callRegister(_registers.callee);
      case Alloc():
        _machine.call(allocateSymbol, call.signature);
    }
    stackMaps.add(
      StackMap(
        _machine.offset,
        _references(call),
        registers: _registerReferences(call),
        saved: _savedMask,
      ),
    );
    if (call.place case final place?) places.add((_machine.offset, place));
  }

  /// The references alive across [call] that the collector follows.
  Iterable<Location> _managedAfter(LirCall call) => [
    for (final value in _liveness.liveAfter(call))
      if (value.type == .ref && !_nonHeap.contains(value)) _place(value),
  ];

  /// Where references alive across [call] are on the stack, from the frame
  /// address.
  List<int> _references(LirCall call) => [
    for (final place in _managedAfter(call))
      if (place case OnStack(:final index))
        (_outgoing + index) * 8 - _frameBytes,
  ]..sort();

  /// The preserved word registers that hold references alive across [call],
  /// as bits in the order of [RegisterSet.preserved].
  int _registerReferences(LirCall call) => _maskOf([
    for (final place in _managedAfter(call))
      if (place case InRegister register) register,
  ]);

  int _maskOf(Iterable<InRegister> registers) {
    final preserved = _registers.values[RegisterBank.word]!.preserved;
    var mask = 0;
    for (final InRegister(:bank, :number) in registers) {
      if (bank == .word && preserved.contains(number)) {
        mask |= 1 << preserved.indexOf(number);
      }
    }
    return mask;
  }

  /// The preserved word registers that this function saves.
  late final int _savedMask = _maskOf(_saved);

  /// Whether [block] ends in a call that never returns, and another block of
  /// this function follows: the address it would return to is then in this
  /// function, and nothing needs to stop a return that never comes.
  bool _returnsInside(LirBlock block) =>
      _next != null && block.instructions.lastOrNull is LirCall;

  void _terminator(LirBlock block) {
    switch (block.terminator!) {
      case Return(:final value):
        if (value != null) {
          final type = value.type!;
          _move([
            _between(_place(value), _registers.resultLocation(type), type),
          ]);
        }
        _epilogue();
      case Jump(:final edge):
        _follow(edge);
      case final Branch branch:
        _branch(branch);
      case Unreachable():
        if (!_returnsInside(block)) _machine.breakpoint();
      case Throw(:final exception, :final trace):
        final [first, second] = _caught;
        _move([
          _between(_place(exception), first, .ref),
          _between(_place(trace), second, .ref),
        ]);
        _machine.call(throwSymbol, LirSignature([.ref, .ref]));
        stackMaps.add(StackMap(_machine.offset, const [], saved: _savedMask));
        if (_next == null) _machine.breakpoint();
      case final Invoke invoke:
        _invoke(invoke);
    }
  }

  /// Makes a call and continues on one of its edges.
  void _invoke(Invoke invoke) {
    final Invoke(:call, :onReturn, :onThrow) = invoke;
    _transfer(call);
    final returnOffset = _machine.offset;
    _follow(
      onReturn,
      supplied: [
        if (call.type case final type?) _registers.resultLocation(type),
      ],
      isLast: false,
    );
    // The frame is found here again, without the stack it reached down to.
    throwTargets.add(ThrowTarget(returnOffset, _machine.offset));
    _machine.restoreStack(_frameBytes);
    _follow(onThrow, supplied: _caught);
  }

  /// Whether branches on conditions may not reach all of the function.
  late final bool _isLong =
      function.blocks.fold(0, (sum, b) => sum + b.instructions.length + 8) >
      10000;

  void _branch(Branch branch) {
    final Branch(:ifTrue, :ifFalse) = branch;
    final comparison = _selection.comparisonOf(branch);
    final operands = _operands(_selection.endInputsOf(branch));
    final immediate = comparison == null
        ? null
        : _selection.immediateOf(comparison);
    void jump(CodeLabel label, {required bool holds}) {
      if (comparison == null ||
          immediate == 0 &&
              (comparison.relation == .eq || comparison.relation == .ne)) {
        _machine.jumpIfZero(
          operands.single,
          label,
          isZero: holds == (comparison?.relation == .eq),
        );
      } else {
        _machine.jumpIf(
          comparison,
          operands,
          label,
          holds: holds,
          immediate: immediate,
        );
      }
    }

    final trueMoves = _movesFor(ifTrue), falseMoves = _movesFor(ifFalse);
    final canJumpIfTrue = trueMoves.isEmpty,
        canJumpIfFalse = falseMoves.isEmpty;
    if (!_isLong &&
        canJumpIfFalse &&
        (!canJumpIfTrue || ifTrue.target == _next)) {
      jump(_labels[ifFalse.target]!, holds: false);
      _follow(ifTrue);
    } else if (!_isLong && canJumpIfTrue) {
      jump(_labels[ifTrue.target]!, holds: true);
      _follow(ifFalse);
    } else {
      final otherwise = CodeLabel();
      jump(otherwise, holds: false);
      _follow(ifTrue, isLast: false);
      _machine.bind(otherwise);
      _follow(ifFalse);
    }
  }

  /// The copies that following [edge] needs, whose target first receives what
  /// is at [supplied].
  List<Move> _movesFor(LirEdge edge, [List<Location> supplied = const []]) {
    final parameters = edge.target.parameters;
    return [
      for (final (i, source) in supplied.indexed)
        ..._into(parameters[i], source),
      for (final (i, argument) in edge.arguments.indexed)
        if (parameters[supplied.length + i] case final parameter
            when _allocation.locations.containsKey(parameter))
          ..._into(parameter, _place(argument)),
    ].where((move) => move.source != move.destination).toList();
  }

  /// Continues on [edge], whose target first receives what is at [supplied].
  void _follow(
    LirEdge edge, {
    List<Location> supplied = const [],
    bool isLast = true,
  }) {
    _move(_movesFor(edge, supplied));
    if (!isLast || edge.target != _next) {
      _machine.jump(_labels[edge.target]!);
    }
  }
}
