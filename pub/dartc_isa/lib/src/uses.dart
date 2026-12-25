part of '../allocation.dart';

extension on RegisterAllocation {
  /// Makes what a block reads from others live on every path to it.
  void _spread() {
    final liveIn = _liveIn;
    for (final block in function.blocks) {
      final id = block.id;
      liveIn[id]!.addAll(
        _lastRead[id]!.keys.where((v) => _origin[v.index] != id.index),
      );
    }
    // Each pair (block, value) can enter a live set only once. A block takes
    // from each edge only what came there since it last looked.
    final needed = {
      for (final MapEntry(:key, :value) in liveIn.entries) key: [...value],
    };
    final edges = function.blocks.expand((b) => b.end.edges).length;
    final seen = Int32List(edges);
    for (var changed = true; changed;) {
      changed = false;
      var number = 0;
      for (final block in function.blocks.reversed) {
        final id = block.id, end = _end[id.index];
        for (final edge in block.end.edges) {
          final values = needed[edge.block]!;
          final first = seen[number];
          seen[number++] = values.length;
          for (final value in values.sublist(first)) {
            if (_lastRead[id]![value] == end) continue;
            _lastRead[id]![value] = end;
            _extend(value, end);
            if (_origin[value.index] != id.index && liveIn[id]!.add(value)) {
              needed[id]!.add(value);
              changed = true;
            }
          }
        }
      }
    }
    for (final block in function.blocks) {
      for (final value in liveIn[block.id]!) {
        _extend(value, _start[block.id.index]);
      }
    }
  }

  /// Where [floatingWords], a choice, a negation or a magnitude that only
  /// floating-point arithmetic reads stays in the registers of that.
  void _count(bool immediateCopies, bool floatingWords) {
    void use(ValueId value) => _uses[value] = uses(value) + 1;
    final tests = <ValueId, int>{};
    late final floating = <ValueId, int>{};
    final passes = <ValueId, List<ValueId>>{};
    bool floatingOnly(ValueId id) =>
        floating[id] == uses(id) && !references.contains(id);
    void test(ValueId v) => tests[v] = (tests[v] ?? 0) + 1;
    for (final block in function.blocks) {
      var lanes = const <Lane>[];
      for (final (id, operation) in block.definitions) {
        if (operation case ResultLane(:final call, :final index)) {
          (_lanes[call] ??= {})[index] = id;
          if (lanes[index] == .floating) doubles.add(id);
          continue;
        }
        if (operation
            case CallDirect(:final signature) ||
                CallAddress(abi: final signature?)) {
          lanes = signature.resultLanes;
        }
        if (operation
            case CallDirect(:final arguments, :final signature) ||
                CallAddress(:final arguments, abi: final signature?)) {
          _passes(registers.arguments(arguments.length, signature));
          _passes(registers.results(signature));
        }
        if (_producesDouble(operation)) doubles.add(id);
        if (operation is FrameAddress) _addressesFrame = true;
        if (operation is StackArguments && operation.outgoing > outgoingBytes) {
          outgoingBytes = operation.outgoing;
        }
        if (operation case ConstI64(:final bits)) constants[id] = bits;
        _testedBy(operation).forEach(test);
        if (floatingWords) {
          if (_floatingInputs(operation) case final values?) {
            passes[id] = values;
          }
        }
        final fp = _readsDoubles(operation);
        final passed = _doublesOf(operation);
        for (final (i, v) in operation.inputs.indexed) {
          use(v);
          if (fp || passed.contains(i)) floating[v] = (floating[v] ?? 0) + 1;
        }
      }
      _noteLastCall(block);
      switch (block.end) {
        case Return(:final inputs):
          for (final (i, v) in inputs.indexed) {
            use(v);
            if (function.signature.returnsDouble ||
                function.signature.resultLanes.elementAtOrNull(i) ==
                    .floating) {
              floating[v] = (floating[v] ?? 0) + 1;
            }
          }
        case Branch(:final condition):
          test(condition);
          use(condition);
        case Jump() || Catch() || Stop() || Unreachable():
          break;
      }
      for (final edge in block.end.edges) {
        final parameters = blockParameters[edge.block]!;
        for (final (i, v) in edge.arguments.indexed) {
          use(v);
          (passes[parameters[i]] ??= []).add(v);
        }
      }
    }
    doubles.addAll(wide);
    _lendWords();
    _passFloating(floating, passes);
    _fold(tests, floating, floatingOnly, immediateCopies, floatingWords);
    _repeatReads();
  }

  /// Each test of a folded comparison reads its operands again. The tests
  /// that a joined one reads come before it.
  void _repeatReads() {
    for (final id in comparisons.keys.toList().reversed) {
      for (final v in comparisons[id]!.inputs) {
        _uses[v] = uses(v) + uses(id) - 1;
      }
    }
  }

  /// What [op] only asks whether it is zero.
  List<ValueId> _testedBy(WordOp op) => switch (op) {
    SelectI64(:final condition) => [condition],
    JoinedTest(:final inputs) => inputs,
    _ => const [],
  };

  /// The doubles that [op] chooses from or gives another sign.
  List<ValueId>? _floatingInputs(WordOp op) => switch (op) {
    SelectI64(:final ifTrue, :final ifFalse) => [ifTrue, ifFalse],
    AddI64(:final left, :final right) when constants[right] == 1 << 63 => [
      left,
    ],
    AndI64(:final left, :final right) when constants[right] == ~(1 << 63) => [
      left,
    ],
    _ => null,
  };

  /// Settles what calls need of this frame. A callee can read storage that it
  /// borrows until it returns, and arguments that a call of C has on the stack.
  void _lendWords() {
    final definitions = function.blocks.expand((b) => b.definitions);
    if (definitions.any((d) => _lends(d.$2) && uses(d.$1) != 0)) {
      tailCalls.clear();
    }
    final home = registers.homeWords;
    if (home != null &&
        definitions.any((d) => d.$2 is CallOp && !tailCalls.contains(d.$1))) {
      outgoingBytes = max(outgoingBytes, 8 * home);
    }
  }

  /// Counts the passing of a value to a parameter in [floating] unless
  /// something other than floating-point arithmetic reads that, itself or
  /// through the parameters that it is passed to in turn. [passes] has the
  /// values for each parameter.
  void _passFloating(
    Map<ValueId, int> floating,
    Map<ValueId, List<ValueId>> passes,
  ) {
    final edges = <ValueId, int>{};
    for (final v in passes.values.expand((values) => values)) {
      edges[v] = (edges[v] ?? 0) + 1;
    }
    bool isWord(ValueId p) =>
        references.contains(p) ||
        uses(p) > (floating[p] ?? 0) + (edges[p] ?? 0);
    final words = {...function.parameters, ...passes.keys.where(isWord)};
    final pending = words.toList();
    while (pending.isNotEmpty) {
      for (final v in passes[pending.removeLast()] ?? const <ValueId>[]) {
        if (words.add(v)) pending.add(v);
      }
    }
    for (final MapEntry(key: parameter, value: values) in passes.entries) {
      if (words.contains(parameter)) continue;
      for (final v in values) {
        floating[v] = (floating[v] ?? 0) + 1;
      }
    }
  }

  /// Finds the constants, the comparisons made where they are tested and the
  /// words that only floating-point arithmetic reads.
  void _fold(
    Map<ValueId, int> tests,
    Map<ValueId, int> floating,
    bool Function(ValueId) floatingOnly,
    bool immediateCopies,
    bool floatingWords,
  ) {
    // A sign test needs only the original word. Keep that word live in
    // place of a boolean when every observer can test its sign directly.
    for (final block in function.blocks) {
      // Internal values used only by scalar arithmetic can stay in
      // floating registers. Entry parameters must retain their ABI.
      if (doubles.isNotEmpty && block != function.blocks.first) {
        for (final p in block.parameters) {
          if (floatingOnly(p)) doubles.add(p);
        }
      }
      final tested = <ValueId, int>{};
      void test(ValueId id) => tested[id] = (tested[id] ?? 0) + 1;
      for (final (_, operation) in block.definitions) {
        _testedBy(operation).forEach(test);
      }
      if (block.end case Branch(:final condition)) test(condition);
      for (final (id, operation) in block.definitions) {
        final moves = switch (operation) {
          CopyI64() || LoadWord(width: .word) => true,
          _ => floatingWords && _floatingInputs(operation) != null,
        };
        // A choice of two results of floating-point arithmetic stays with them
        // if any more of it reads the choice.
        final stays = switch (operation) {
          SelectI64(:final ifTrue, :final ifFalse) =>
            floatingWords &&
                floating.containsKey(id) &&
                doubles.contains(ifTrue) &&
                doubles.contains(ifFalse),
          _ => false,
        };
        if (stays || moves && floatingOnly(id)) doubles.add(id);
        if (operation is CopyI64) {
          // Some targets can store a literal directly or synthesize a
          // single-bit mask with the index alone.
          if (constants[operation.value] case final bits?
              when immediateCopies) {
            constants[id] = bits;
          }
        }
        if (operation is Comparison &&
            (uses(id) != 0 && tested[id] == uses(id) ||
                operation is SignedLessI64 &&
                    constants[operation.right] == 0 &&
                    tests[id] == uses(id))) {
          comparisons[id] = operation;
        }
      }
    }
  }

  /// Reserves the words of the outgoing area among [places].
  void _passes(List<Location> places) {
    for (final at in places) {
      final end = 8 * ((at.outgoingWord ?? -1) + 1);
      outgoingBytes = max(outgoingBytes, (end + 15) & -16);
    }
  }

  /// Notes the call that ends [block] if nothing needs to come back to it.
  void _noteLastCall(BasicBlock<WordOp> block) {
    switch (block.end) {
      case final Return end:
        if (_tail(block.definitions, end) case final call?) tailCalls.add(call);
      case Stop(:final call, frame: final frame && != .kept)
          when _passesInRegisters(block.definitions.last.$2 as CallDirect):
        // The frame has the words that a callee for Windows may write.
        (frame == .any && registers.homeWords == null ? stops : tailCalls).add(
          call,
        );
      default:
    }
  }

  /// The call that ends the block and returns just what [end] returns. Its
  /// arguments fit in registers, as the frame that would hold others is gone.
  ValueId? _tail(List<(ValueId, WordOp)> definitions, Return end) {
    final at = definitions.length - end.inputs.length;
    if (at < 0) return null;
    if (definitions[at] case (final id, final CallOp call) when _canEnd(call)) {
      for (final (i, value) in end.inputs.indexed) {
        if (laneOf(id, i) != value) return null;
      }
      final ours = registers.results(function.signature);
      final theirs = registers.results(_signatureOf(call));
      if (ours.length == theirs.length &&
          ours.indexed.every((r) => r.$2 == theirs[r.$1]) &&
          _passesInRegisters(call)) {
        return id;
      }
    }
    return null;
  }

  bool _passesInRegisters(CallOp call) => registers
      .arguments(call.arguments.length, _signatureOf(call))
      .every((a) => a.isRegister);
}

/// Whether [op] is the address of words of this frame for a callee.
bool _lends(WordOp op) => switch (op) {
  StackSpace() => true,
  StackArguments(:final outgoing) => outgoing != 0,
  _ => false,
};

CallSignature _signatureOf(CallOp call) => switch (call) {
  CallDirect(:final signature) ||
  CallAddress(abi: final signature?) => signature,
  _ => const CallSignature(),
};

/// Whether a jump can take the place of [call]. One through another function
/// or to a variadic one needs registers that a jump does not have.
bool _canEnd(CallOp call) => switch (call) {
  CallDirect() => true,
  CallAddress(:final through, :final variadic) => through == null && !variadic,
};

/// The inputs of [op] that a call takes in registers for doubles.
Set<int> _doublesOf(WordOp op) => switch (op) {
  CallDirect(:final signature) => signature.doubles,
  CallAddress(:final abi?) => {for (final i in abi.doubles) i + 1},
  _ => const {},
};
