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
    return switch (_ops[v]) {
      ConstI64(:final bits) => '(.imm ($bits))',
      AddI64(:final left, :final right) => binary('add', left, right),
      MulI64(:final left, :final right) => binary('mul', left, right),
      OrI64(:final left, :final right) => binary('bor', left, right),
      final op => throw StateError('Unexpected parser operand $op'),
    };
  }

  String _test(Branch end, Map<ValueId, String> inputs, {bool equal = false}) {
    final op = _ops[end.condition];
    if (equal ? op is! EqualI64 : op is! UnsignedLessI64) {
      throw StateError('Unexpected digit comparison $op');
    }
    final CompareI64(:left, :right) = op as CompareI64;
    return '(${_expression(left, inputs)},${_expression(right, inputs)})';
  }

  String _limits(
    BasicBlock<WordOp> from,
    BlockId range, {
    bool signed = false,
  }) {
    final edge = (from.end as Jump).edge;
    if (edge.block != range) throw StateError('Wrong radix destination');
    final [start, first, r, q, last] = edge.arguments;
    final load = _ops[first] as LoadWord;
    if (load.address != start ||
        load.offset != 0 ||
        load.width != AccessWidth.byte) {
      throw StateError('Wrong first digit');
    }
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
    final [
      _,
      _,
      dec,
      hex,
      range,
      digit,
      alpha,
      accept,
      near,
      check,
      fail,
      step,
      done,
    ] = f.blocks;
    final [start, first, base, q, r] = range.parameters;
    final [cursor, code, value] = digit.parameters;
    final number = digit.end as Branch, letter = alpha.end as Branch;
    final guard = accept.end as Branch, more = step.end as Branch;
    final tie = near.end as Branch, excess = check.end as Branch;
    final begin = (range.end as Jump).edge;
    final [p, c, n] = begin.arguments;
    final [next, ch, updated] = more.yes.arguments;
    final load = _ops[ch] as LoadWord;
    final advance = _ops[next] as AddI64;
    if (begin.block != digit.id ||
        p != start ||
        c != first ||
        literal(n) != 0 ||
        load.address != next ||
        load.width != AccessWidth.byte ||
        load.offset != 0 ||
        advance.left != cursor ||
        literal(advance.right) != 1 ||
        ch != more.condition ||
        number.yes.block != accept.id ||
        number.no.block != alpha.id ||
        letter.yes.block != accept.id ||
        letter.no.block != fail.id ||
        guard.yes.block != step.id ||
        guard.no.block != near.id ||
        tie.yes.block != check.id ||
        tie.no.block != fail.id ||
        excess.yes.block != fail.id ||
        excess.no.block != step.id ||
        more.yes.block != digit.id ||
        more.no.block != done.id ||
        literal((fail.end as Return).value) != 0) {
      throw StateError('The parser changed its success or failure path');
    }
    String arm(Branch end) {
      final inputs = {code: 'char', base: 'base'};
      final supplies = _expression(end.yes.arguments.single, inputs);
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
        '${_test(tie, inputs, equal: true)},${_test(excess, inputs)},'
        '${_expression(updated, inputs)}⟩';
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
    ('-10', '-11'),
    ('-48', '-47'),
    ('.remainder,.x', '.x,.remainder'),
    ('.acc,.quotient', '.quotient,.acc'),
    ('.mul .acc .base', '.mul .acc .acc'),
  ]) {
    check(rule.replaceFirst(from, to), false);
  }
}
