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
  }) {
    var next = valueLimit;
    final records = <ValueId, List<ValueId>>{};
    BasicBlock<WordOp> lowerBlock(BasicBlock<MirOp> block) {
      final definitions = <(ValueId, WordOp)>[];
      ValueId add(WordOp op) {
        final id = ValueId(next++);
        definitions.add((id, op));
        return id;
      }

      ValueId? base;
      ValueId address() => base ??= add(DataAddress(bindingData));

      for (final (id, operation) in block.definitions) {
        if (operation case ConstructRecord(:final fields)) records[id] = fields;
        final op = switch (operation) {
          IntLiteral(:final value) => ConstI64(value),
          IntToDouble(:final value) => SignedI64ToF64(value),
          DoubleSqrt(:final value) => SqrtF64(value),
          StringLiteral(:final text) => DataAddress(literal!(text)),
          IntToString(:final value) => CallDirect(decimalText, [
            value,
            add(StackSpace(decimalBufferBytes)),
          ]),
          IsNull(:final value) => IsZeroI64(value),
          FunctionReference(:final target) => DataAddress(symbol!(target)),
          Invoke(:final function, :final arguments) => CallAddress(
            function,
            arguments,
          ),
          // The result of a void call is unused by these native callers.
          NullLiteral() => ConstI64(0),
          IntAdd(:final left, :final right) => AddI64(left, right),
          IntSubtract(:final left, :final right) => SubI64(left, right),
          ReadBinding(:final word) => LoadWord(
            address(),
            .word,
            bindings[word]!,
          ),
          WriteBinding(:final word, :final value) => StoreWord(
            address(),
            value,
            .word,
            bindings[word]!,
          ),
          IntLess(:final left, :final right) => SignedLessI64(left, right),
          ConstructRecord() => null,
          ProjectRecord(:final record, :final index) => CopyI64(
            records[record]![index],
          ),
          ListLength(:final list) => CopyI64(list),
          StaticCall(:final target, :final arguments, :final signature) =>
            CallDirect(target, arguments, signature: signature),
        };
        if (op != null) definitions.add((id, op));
      }
      final end = _lowerTransfer(block.end, add);
      return BasicBlock(block.id, block.parameters, definitions, end);
    }

    return LirFunction(
      declaration,
      blocks.map(lowerBlock),
      signature: signature,
    );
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
        IntLiteral() ||
        NullLiteral() ||
        StringLiteral() ||
        FunctionReference() ||
        ReadBinding() => true,
        WriteBinding(:final value) => !lists.contains(value),
        IntToString(:final value) ||
        IntToDouble(:final value) ||
        DoubleSqrt(:final value) ||
        IsNull(:final value) => !lists.contains(value),
        Invoke(:final function, :final arguments) =>
          !lists.contains(function) && !arguments.any(lists.contains),
        ListLength(:final list) => lists.contains(list),
        ConstructRecord(:final fields) => !fields.any(lists.contains),
        ProjectRecord() => true,
        IntAdd(:final left, :final right) ||
        IntSubtract(:final left, :final right) ||
        IntLess(
          :final left,
          :final right,
        ) => !lists.contains(left) && !lists.contains(right),
        StaticCall(:final target, :final arguments) => arguments.indexed.every(
          (arg) =>
              lists.contains(arg.$2) ==
              (signatures[target]?.contains(arg.$1) ?? false),
        ),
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
