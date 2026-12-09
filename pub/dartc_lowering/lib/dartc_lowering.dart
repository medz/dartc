import 'dart:convert';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

extension MirLowering on MirFunction {
  /// This function in 64-bit machine words. A branch whose edges reach the
  /// same block selects each argument that differs, since both are computed.
  LirFunction lower({
    String Function(String)? literal,
    String Function(Declaration)? symbol,
    Map<BindingWord, int> bindings = const {},
    bool needsClassTags = true,
  }) => _Lowering(this, literal, symbol, bindings, needsClassTags).build();
}

final class _Lowering(
  final MirFunction function,
  final String Function(String)? literal,
  final String Function(Declaration)? symbol,
  final Map<BindingWord, int> bindings,
  final bool needsClassTags,
) {
  late var _next = function.valueLimit;
  late final _result = function.signature.recordResult == 0
      ? null
      : ValueId(_next++);
  final _records = <ValueId, List<ValueId>>{};
  late final _borrowed = function.borrowedArguments.toSet();
  late List<(ValueId, WordOp)> _definitions;
  ValueId? _bindingBase;

  LirFunction build() => LirFunction(
    function.declaration,
    function.blocks.map(_block),
    signature: function.signature,
  );

  ValueId _add(WordOp op) {
    final id = ValueId(_next++);
    _definitions.add((id, op));
    return id;
  }

  ValueId _bindingAddress() => _bindingBase ??= _add(DataAddress(bindingData));

  BasicBlock<WordOp> _block(BasicBlock<MirOp> block) {
    _definitions = [];
    _bindingBase = null;
    for (final (id, op) in block.definitions) {
      final word = _operation(id, op);
      if (word != null) _definitions.add((id, word));
    }
    var end = _lowerTransfer(block.end, _add);
    final result = _result;
    if (result != null && end is Return) {
      final source = end.value, fields = _records[source];
      _writeFields(
        result,
        function.signature.recordResult,
        (i) => fields?[i] ?? _add(LoadWord(source, .word, 8 * i)),
      );
      end = Return(result);
    }
    final parameters = result != null && block.id == function.blocks.first.id
        ? [...block.parameters, result]
        : block.parameters;
    return BasicBlock(block.id, parameters, _definitions, end);
  }

  void _writeFields(ValueId area, int width, ValueId Function(int) field) {
    for (var i = 0; i < width; i++) {
      _add(StoreWord(area, field(i), .word, 8 * i));
    }
  }

  Null _construct(ValueId id, List<ValueId> fields) {
    _records[id] = fields;
    if (_borrowed.contains(id)) {
      _definitions.add((id, StackSpace(8 * fields.length)));
      _writeFields(id, fields.length, fields.elementAt);
    }
    return null;
  }

  WordOp? _operation(ValueId id, MirOp operation) => switch (operation) {
    NewInstance(:final classTag, :final fields) => _newInstance(
      id,
      classTag,
      fields,
    ),
    NewCells(:final count) => StackSpace(8 * (count == 0 ? 1 : count)),
    ReadCell(:final area, :final slot) => LoadWord(area, .word, 8 * slot),
    WriteCell(:final area, :final slot, :final value) => StoreWord(
      area,
      value,
      .word,
      8 * slot,
    ),
    ClassTag(:final receiver) => LoadWord(receiver, .word),
    ReadField(:final receiver, :final field) => LoadWord(
      receiver,
      .word,
      8 * (field + 1),
    ),
    WriteField(:final receiver, :final field, :final value) => StoreWord(
      receiver,
      value,
      .word,
      8 * (field + 1),
    ),
    IntLiteral(:final value) => ConstI64(value),
    IntToDouble(:final value) => SignedI64ToF64(value),
    DoubleSqrt(:final value) => SqrtF64(value),
    StringLiteral(:final text) => DataAddress(literal!(text)),
    IntToString(:final value) => CallDirect(decimalText, [
      value,
      _add(StackSpace(decimalBufferBytes)),
    ]),
    IsNull(:final value) => IsZeroI64(value),
    FunctionReference(:final target) => DataAddress(symbol!(target)),
    Invoke(:final function, :final arguments) => CallAddress(
      function,
      arguments,
    ),
    NullLiteral() => ConstI64(0),
    IntAdd(:final left, :final right) => AddI64(left, right),
    IntSubtract(:final left, :final right) => SubI64(left, right),
    IntMultiply(:final left, :final right) => MulI64(left, right),
    WordEquals(:final left, :final right) => IsZeroI64(
      _add(SubI64(left, right)),
    ),
    ReadBinding(:final word) => LoadWord(
      _bindingAddress(),
      .word,
      bindings[word]!,
    ),
    WriteBinding(:final word, :final value) => StoreWord(
      _bindingAddress(),
      value,
      .word,
      bindings[word]!,
    ),
    IntLess(:final left, :final right) => SignedLessI64(left, right),
    ProjectRecord(:final record, :final index) => switch (_records[record]) {
      final fields? => CopyI64(fields[index]),
      null => LoadWord(record, .word, index * 8),
    },
    ListLength(:final list) => CopyI64(list),
    StaticCall(:final target, :final arguments, :final signature) => CallDirect(
      target,
      signature.recordResult == 0
          ? arguments
          : [...arguments, _add(StackSpace(8 * signature.recordResult))],
      signature: signature,
    ),
    ConstructRecord(:final fields) => _construct(id, fields),
  };

  Null _newInstance(ValueId id, int? tag, int fields) {
    _definitions.add((id, StackSpace(8 * (fields + 1))));
    if (needsClassTags && tag != null) {
      _add(StoreWord(id, _add(ConstI64(tag)), .word));
    }
    return null;
  }
}

Transfer _lowerTransfer(Transfer end, ValueId Function(WordOp) add) {
  if (end case Branch(:final condition, :final yes, :final no)
      when yes.block == no.block) {
    final arguments = <ValueId>[];
    for (final (i, ifTrue) in yes.arguments.indexed) {
      final ifFalse = no.arguments[i];
      arguments.add(
        ifTrue == ifFalse ? ifTrue : add(SelectI64(condition, ifTrue, ifFalse)),
      );
    }
    return Jump(Edge(yes.block, arguments));
  }
  return end;
}

enum ListUse() {
  unused,
  length,
  other,
}

/// The largest UTF-8 view that can reach this parameter from the closed MIR
/// graph. An unknown producer or an address-taken callee keeps the general ABI.
int? maxUtf8Argument(
  Iterable<MirFunction> bodies,
  Declaration callee,
  int parameter,
) {
  int? maximum;
  for (final body in bodies) {
    if (!body.callees.contains(callee)) continue;
    final sizes = <ValueId, int>{};
    for (final block in body.blocks) {
      for (final (id, op) in block.definitions) {
        switch (op) {
          case IntToString():
            sizes[id] = maxDecimalBytes;
          case StringLiteral(:final text):
            sizes[id] = utf8.encode(text).length;
          case FunctionReference(:final target) when target == callee:
            return null;
          case StaticCall(:final target, :final arguments)
              when target == callee:
            final bytes = sizes[arguments[parameter]];
            if (bytes == null) return null;
            if (maximum == null || bytes > maximum) maximum = bytes;
          default:
            break;
        }
      }
    }
  }
  return maximum;
}

/// A parameter can cross native calls as its length if every observation in
/// the closed call graph is a length read or forwarding to such a parameter.
/// Other operations, returns and control-flow edges keep the full list.
ListUse listUse(MirFunction body, Map<Declaration, Set<int>> signatures) {
  final indices = signatures[body.declaration];
  if (indices == null) return .unused;
  final lists = {for (final i in indices) body.parameters[i]};
  var uses = ListUse.unused;
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      final allowed = switch (op) {
        ListLength(:final list) => lists.contains(list),
        StaticCall(:final target, :final arguments) => arguments.indexed.every(
          (arg) =>
              lists.contains(arg.$2) ==
              (signatures[target]?.contains(arg.$1) ?? false),
        ),
        _ => !mirInputs(op).any(lists.contains),
      };
      if (!allowed) return .other;
      if (op is ListLength ||
          op is StaticCall && op.arguments.any(lists.contains)) {
        uses = .length;
      }
    }
    if (block.end case Return(:final value) when lists.contains(value)) {
      return .other;
    }
    if (block.end case Branch(:final condition)
        when lists.contains(condition)) {
      return .other;
    }
    if (block.end.edges.any((e) => e.arguments.any(lists.contains))) {
      return .other;
    }
  }
  return uses;
}
