part of 'formal.dart';

/// Reconstruct the decision operands from the LIR definitions, including
/// the value on each incoming edge. The sampled ABI trace also checks the
/// prefix, address and destination of the complete service.
final class _ParseLoop(final LirFunction f) {
  late final _ops = {
    for (final b in f.blocks)
      for (final (v, o) in b.definitions) v: o,
  };

  int literal(ValueId v) => (_ops[v] as ConstI64).bits;

  String _expression(ValueId v, Map<ValueId, String> inputs) {
    if (inputs[v] case final slot?) return '.$slot';
    String use(ValueId n) => _expression(n, inputs);
    String binary(String tag, ValueId x, ValueId y) =>
        '(.$tag ${use(x)} ${use(y)})';
    if (_ops[v] case SelectI64(
      :final condition,
      :final ifTrue,
      :final ifFalse,
    )) {
      final EqualI64(:left, :right) = _ops[condition] as EqualI64;
      return '(.choose ${use(left)} ${use(right)} ${use(ifTrue)} ${use(ifFalse)})';
    }
    return switch (_ops[v]) {
      ConstI64(:final bits) => '(.imm ($bits))',
      AddI64(:final left, :final right) => binary('add', left, right),
      SubI64(:final left, :final right) => binary('sub', left, right),
      MulI64(:final left, :final right) => binary('mul', left, right),
      OrI64(:final left, :final right) => binary('bor', left, right),
      final op => throw StateError('Unexpected parser operand $op'),
    };
  }

  String _test(Branch end, Map<ValueId, String> inputs) {
    final SignedLessI64(:left, :right) = _ops[end.condition] as SignedLessI64;
    if (literal(right) != 0) throw StateError('Expected a sign test');
    return _expression(left, inputs);
  }

  String _limits(
    BasicBlock<WordOp> from,
    BlockId range, {
    bool signed = false,
  }) {
    final edge = (from.end as Jump).edge;
    if (edge.block != range) throw StateError('Wrong radix destination');
    final [_, r, q, last] = edge.arguments;
    var top = last;
    if (signed) {
      final AddI64(:left, :right) = _ops[last] as AddI64;
      final eq = _ops[left] as EqualI64;
      final load = _ops[eq.left] as LoadWord;
      if (literal(eq.right) != 45 ||
          load.width != AccessWidth.byte ||
          load.address != f.parameters.first ||
          load.offset != 0) {
        throw StateError('Decimal limit ignores sign');
      }
      top = right;
    }
    return '(${literal(r)},${literal(q)},${literal(top)})';
  }

  String rule() {
    final [_, _, dec, hex, range, digit, alpha, accept, step, fail, done] =
        f.blocks;
    final [_, base, q, r] = range.parameters;
    final [_, code, value] = digit.parameters;
    final number = digit.end as Branch, letter = alpha.end as Branch;
    final guard = accept.end as Branch, more = step.end as Branch;
    if (number.yes.block != alpha.id ||
        number.no.block != accept.id ||
        letter.yes.block != fail.id ||
        letter.no.block != accept.id ||
        guard.yes.block != fail.id ||
        guard.no.block != step.id ||
        more.yes.block != digit.id ||
        more.no.block != done.id ||
        literal((fail.end as Return).value) != 0) {
      throw StateError('The parser changed its success or failure path');
    }
    String arm(Branch end) {
      final inputs = {code: 'char', base: 'base'};
      final supplies = _expression(end.no.arguments.single, inputs);
      return '(${_test(end, inputs)},$supplies)';
    }

    final inputs = {
      base: 'base',
      q: 'quotient',
      r: 'remainder',
      value: 'acc',
      accept.parameters.single: 'x',
    };
    return '⟨${_limits(dec, range.id, signed: true)},${_limits(hex, range.id)},'
        '${arm(number)},${arm(letter)},${_test(guard, inputs)},'
        '${_expression(more.yes.arguments[2], inputs)}⟩';
  }
}

void _checkParseLoop(List<String> lines, LirFunction f) {
  final rule = _ParseLoop(f).rule();
  void check(String code, bool ok) => lines.add(
    'example : command.matchesLoop $code = $ok := by decide +kernel',
  );
  check(rule, true);
  for (final (from, to) in [
    ('922337203685477580', '922337203685477581'),
    ('-11', '-10'),
    ('-48', '-47'),
    ('.sub .remainder .x', '.sub .x .remainder'),
    ('.mul .acc .base', '.mul .acc .acc'),
  ]) {
    check(rule.replaceFirst(from, to), false);
  }
}
