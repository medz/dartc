part of 'formal.dart';

const _callee = (library: 'formal', name: 'controlled');
final _callees = [
  for (var arity = 0; arity < 3; arity++)
    (library: 'formal', name: 'callee$arity'),
];

var _controlled = 0;

/// How often the generated functions use each rule of the emitter's control
/// flow, as their code shows it.
final _ruleCounts = {
  for (final rule in [
    'fused comparisons',
    'reused flags',
    'inverted branches',
    'shared epilogues',
    'threaded jumps',
    'tests against zero',
    'guards',
  ])
    rule: 0,
};

/// A Lean file in which the proved checker must accept the code dartc emits
/// for functions a fixed seed generates, and reject that code where each rule
/// is broken.
String _control() {
  final lines = ['import dartc.aarch64.control', 'open control'];
  final random = Random(11);
  final signatures = {
    _callee: 0,
    for (final (arity, callee) in _callees.indexed) callee: arity,
  };
  for (var i = 0; i < 300; i++) {
    final function = _controlFunction(random);
    signatures[_callee] = function.parameters.length;
    verifyLir(function, signatures);
    final emitter = FunctionEmitter(function, 'f', (d) => d.name);
    final fragment = emitter.emit();
    if (fragment == null) continue;
    _controlled++;
    final words = [
      for (var at = 0; at < fragment.code.length; at += 4)
        ByteData.sublistView(fragment.code).getUint32(at, .little),
    ];
    final calls = [
      for (final site in fragment.relocations)
        if (site.kind.isCall) site.offset ~/ 4,
    ];
    String fn(List<int> code) => _leanFn(function, emitter, code, calls);
    lines.add('example : ${fn(words)}.accepts = true := by decide +kernel');
    for (final (rule, wrong) in _breaks(function, emitter, words, calls)) {
      _ruleCounts[rule] = _ruleCounts[rule]! + 1;
      lines.add(
        'example : ${fn(wrong)}.accepts = false := by decide +kernel -- $rule',
      );
    }
  }
  return '${lines.join('\n')}\n';
}

/// What the code of [function] does with each rule, and the code with that
/// rule broken where it applies.
Iterable<(String, List<int>)> _breaks(
  LirFunction function,
  FunctionEmitter emitter,
  List<int> words,
  List<int> calls,
) sync* {
  final code = _Code(function, emitter, words, calls);
  for (final (b, block) in function.blocks.indexed) {
    yield* code.branchBreaks(b, block);
    yield* code.jumpBreaks(b, block);
  }
}

/// A function's emitted words, read as the rules lay them out.
final class _Code(
  LirFunction function,
  FunctionEmitter emitter,
  final List<int> words,
  final List<int> calls,
) {
  final List<BasicBlock<WordOp>> blocks = function.blocks;
  final List<int> starts = emitter.starts;
  final int? exit = emitter.earlyExit?.index;
  final Allocation allocation = Allocation(function);
  late final _sorted = {...starts, words.length}.toList()..sort();

  /// Where the words of block [b] end.
  int limit(int b) => _sorted.firstWhere((s) => s > starts[b]);

  static bool conditional(int w) =>
      w >> 24 == 0x54 && w & 0x10 == 0 || w >> 25 == 0x5A;
  static bool jump(int w) => w >> 26 == 5;
  static bool setsFlags(int w) =>
      const [0x162, 0x1E2].contains(w >> 23 & 0x1FF) ||
      const [0x558, 0x758].contains(w >> 21);
  static int distance(int w) =>
      jump(w) ? (w & 0x3FFFFFF).toSigned(26) : (w >> 5 & 0x7FFFF).toSigned(19);
  static int retarget(int w, int at, int to) => jump(w)
      ? w & ~0x3FFFFFF | (to - at) & 0x3FFFFFF
      : w & ~(0x7FFFF << 5) | ((to - at) & 0x7FFFF) << 5;
  static int invert(int w) => w >> 25 == 0x5A ? w ^ 1 << 24 : w ^ 1;

  List<int> changed(int at, int word) => [...words]..[at] = word;

  /// Whether [edge] moves no value.
  bool still(Edge edge) => [
    for (final (i, parameter) in blocks[edge.block.index].parameters.indexed)
      if (allocation.locations[parameter] case final to?)
        allocation.locations[edge.arguments[i]] == to,
  ].every((same) => same);

  /// The blocks a branch to [t] may reach: [t] and the blocks it only jumps
  /// on to.
  List<int> reach(int t, [int depth = 0]) => [
    t,
    if (blocks[t] case BasicBlock(definitions: [], end: Jump(:final edge))
        when t != 0 && depth < blocks.length && still(edge))
      ...reach(edge.block.index, depth + 1),
  ];

  /// Whether block [b]'s code calls or branches, which a block may not do in
  /// another's words.
  bool busy(int b) =>
      [for (var at = starts[b]; at < limit(b); at++) words[at]]
          .any((w) => conditional(w) || jump(w) || w >> 26 == 0x25);

  /// The first branch of block [b], inverted, and the comparison its flags
  /// reuse, skipped.
  Iterable<(String, List<int>)> branchBreaks(
    int b,
    BasicBlock<WordOp> block,
  ) sync* {
    final end = block.end;
    final branches = [
      for (var at = starts[b]; at < limit(b); at++)
        if (conditional(words[at])) at,
    ];
    Set<int> startsOf(Edge edge) => {
      for (final t in reach(edge.block.index)) starts[t],
    };
    if (end is! Branch ||
        branches.isEmpty ||
        startsOf(end.yes).intersection(startsOf(end.no)).isNotEmpty) {
      return;
    }
    final at = branches.first, word = words[at];
    final fused = allocation.comparisons.containsKey(end.condition);
    final inverted =
        at + distance(word) == starts[end.no.block.index] &&
        starts[end.yes.block.index] != starts[end.no.block.index];
    final rule = b == 0 && exit != null
        ? 'guards'
        : inverted
        ? 'inverted branches'
        : fused
        ? 'fused comparisons'
        : 'tests against zero';
    yield (rule, changed(at, invert(word)));
    // Flags that a select's comparison set, reused by the branch.
    final comparison = allocation.comparisons[end.condition];
    final reused = block.definitions.any(
      (d) =>
          d.$1 != end.condition &&
          d.$2.runtimeType == comparison.runtimeType &&
          comparison != null &&
          _sameOperands(d.$2, comparison),
    );
    final setter = [
      for (var i = at - 1; i >= starts[b]; i--)
        if (setsFlags(words[i])) i,
    ].firstOrNull;
    // A select between the comparison and the branch reads the same flags.
    bool select(int w) => w & 0xFFE00C00 == 0x9A800000;
    if (reused &&
        setter != null &&
        word >> 24 == 0x54 &&
        words.sublist(setter + 1, at).any(select)) {
      yield ('reused flags', changed(setter, 0xD503201F));
    }
  }

  /// Block [b]'s threaded jumps, sent through a block that calls, and its
  /// jumps to the shared epilogue, sent past the restore.
  Iterable<(String, List<int>)> jumpBreaks(
    int b,
    BasicBlock<WordOp> block,
  ) sync* {
    final end = block.end;
    final outside = {
      for (final edge in end.edges)
        ...reach(edge.block.index).map((t) => starts[t]),
    };
    final direct = {for (final edge in end.edges) starts[edge.block.index]};
    for (var at = starts[b]; at < limit(b); at++) {
      final word = words[at];
      if (!jump(word) && !conditional(word) || calls.contains(at)) continue;
      final to = at + distance(word);
      if (to >= starts[b] && to < limit(b)) continue;
      if (outside.contains(to)) {
        if (direct.contains(to)) continue;
        final wrong = [
          for (final (c, _) in blocks.indexed)
            if (busy(c) && !outside.contains(starts[c])) starts[c],
        ].firstOrNull;
        if (wrong != null) {
          yield ('threaded jumps', changed(at, retarget(word, at, wrong)));
        }
      } else if (jump(word)) {
        if (words.indexOf(0xD65F03C0, to) case final ret when ret > to) {
          yield ('shared epilogues', changed(at, retarget(word, at, ret)));
        }
      }
    }
  }
}

bool _sameOperands(WordOp a, WordOp b) => switch ((a, b)) {
  (SignedLessI64 a, SignedLessI64 b) => a.left == b.left && a.right == b.right,
  (EqualI64 a, EqualI64 b) => a.left == b.left && a.right == b.right,
  _ => false,
};

String _leanFn(
  LirFunction function,
  FunctionEmitter emitter,
  List<int> code,
  List<int> calls,
) {
  final allocation = Allocation(function);
  String word(int bits) => '${BigInt.from(bits).toUnsigned(64)}';
  String list(Iterable<Object> items) => '[${items.join(', ')}]';
  String edge(Edge edge) =>
      '⟨${edge.block.index}, ${list(edge.arguments.map((v) => v.index))}⟩';
  String op(ValueId id, WordOp operation) => switch (operation) {
    ConstI64() => '.const',
    SignedLessI64(:final left, :final right) =>
      '.less ${left.index} ${right.index}',
    EqualI64(:final left, :final right) =>
      '.equal ${left.index} ${right.index}',
    CallDirect() => '.call ${allocation.tailCalls.contains(id)}',
    _ => '.other',
  };
  final blocks = [
    for (final block in function.blocks)
      '⟨${list(block.parameters.map((v) => v.index))}, '
          '${list([for (final (id, o) in block.definitions) '(${id.index}, ${op(id, o)})'])}, '
          '${switch (block.end) {
            Return(:final value) => '.ret ${value.index}',
            Jump(edge: final e) => '.jump ${edge(e)}',
            Branch(:final condition, :final yes, :final no) => '.branch ${condition.index} ${edge(yes)} ${edge(no)}',
          }}⟩',
  ];
  final saved = allocation.saved.length;
  return '({ blocks := ${list(blocks)}, code := ${list(code)}, '
      'calls := ${list(calls)}, starts := ${list(emitter.starts)}, '
      'exit := ${switch (emitter.earlyExit) {
        final b? => 'some ${b.index}',
        null => 'none',
      }}, '
      'consts := ${list([for (final MapEntry(:key, :value) in allocation.constants.entries) '(${key.index}, ${word(value)})'])}, '
      'args := ${list([for (final (v, r) in argumentRegisters(function.parameters, function.signature)) '(${v.index}, $r)'])}, '
      'locs := ${list([for (final MapEntry(:key, :value) in allocation.locations.entries) '(${key.index}, ${value.isRegister ? '.reg ${value.register}' : '.slot ${8 * (saved + value.slot)}'})'])}, '
      'saved := ${emitter.savedBytes}, link := ${emitter.recordOffset} } : Fn)';
}

/// A LIR function whose blocks branch on comparisons, test values against
/// zero, compare a sum's sign, call and return from several blocks, jump
/// through empty blocks and pass values along edges.
LirFunction _controlFunction(Random random) {
  final generator = _Generator(random);
  final blocks = [
    for (var b = 0; b < generator.count; b++) _Block(generator, b).build(),
  ];
  if (generator.early && !generator.called) {
    // An early return needs a frame to skip. A block that only returns what
    // the early return passes it stays empty.
    final i = generator.forwards ? 2 : blocks.length - 1;
    final block = blocks[i];
    blocks[i] = BasicBlock(block.id, block.parameters, [
      ...block.definitions,
      (generator.fresh(), CallDirect(_callees[0], const [])),
    ], block.end);
  }
  return LirFunction(_callee, blocks);
}

/// The shape of a function [_controlFunction] generates, and what its blocks
/// share.
final class _Generator(final Random random) {
  this {
    count = 2 + random.nextInt(6);
    final arity = 1 + random.nextInt(4);
    final entry = [for (var i = 0; i < arity; i++) fresh()];
    early = count >= 4 && random.nextInt(3) == 0;
    forwards = early && random.nextBool();
    parameters = {
      0: entry,
      for (var b = 1; b < count; b++)
        b: early && b == 1
            ? const []
            : forwards && b == count - 1
            ? [fresh()]
            : [for (var i = random.nextInt(3); i > 0; i--) fresh()],
    };
    shared.addAll(entry);
  }

  late final int count;

  /// Whether the entry is the guard of an early return in block 1.
  late final bool early;

  /// Whether the early return jumps with a constant to the last block, which
  /// only returns its parameter.
  late final bool forwards;
  late final Map<int, List<ValueId>> parameters;

  /// The blocks some edge reaches so far.
  final reached = {0};

  /// The values every block may read: the entry's.
  final shared = <ValueId>[];
  var called = false;
  var _next = 0;

  ValueId fresh() => ValueId(_next++);
}

/// One block of a function [_Generator] shapes.
final class _Block(final _Generator g, final int b) {
  final List<ValueId> pool = [...g.shared, if (b > 0) ...g.parameters[b]!];
  final definitions = <(ValueId, WordOp)>[];

  Random get random => g.random;

  ValueId pick() => pool[random.nextInt(pool.length)];

  ValueId define(WordOp operation, {bool keep = true}) {
    final id = g.fresh();
    definitions.add((id, operation));
    if (keep) pool.add(id);
    return id;
  }

  ValueId constant() => define(
    ConstI64(switch (random.nextInt(4)) {
      0 => random.nextInt(8),
      1 => -1 - random.nextInt(8),
      2 => random.nextInt(1 << 20) - (1 << 19),
      _ => random.nextInt(5000),
    }),
  );

  /// A call, which may be lent a buffer in the frame as its first argument.
  ValueId call({bool lend = false}) {
    g.called = true;
    final callee = _callees[lend ? 1 + random.nextInt(2) : random.nextInt(3)];
    final buffer = lend
        ? define(StackSpace(8 << random.nextInt(4)), keep: false)
        : null;
    return define(
      CallDirect(callee, [
        ?buffer,
        for (var i = buffer == null ? 0 : 1; i < _arity(callee); i++) pick(),
      ]),
    );
  }

  Edge edgeTo(int target) =>
      Edge(BlockId(target), [for (final _ in g.parameters[target]!) pick()]);

  int target({int? not}) {
    final choices = [
      for (var t = g.early ? 2 : 1; t < g.count; t++)
        if (t != not) t,
    ];
    return choices.isEmpty ? not! : choices[random.nextInt(choices.length)];
  }

  BasicBlock<WordOp> build() {
    if (g.early && b == 0) return _guard();
    if (g.early && b == 1) {
      if (!g.forwards) {
        return BasicBlock(
          BlockId(b),
          const [],
          definitions,
          Return(constant()),
        );
      }
      g.reached.add(g.count - 1);
      final edge = Edge(BlockId(g.count - 1), [constant()]);
      return BasicBlock(BlockId(b), const [], definitions, Jump(edge));
    }
    if (g.forwards && b == g.count - 1) {
      final [parameter] = g.parameters[b]!;
      return BasicBlock(BlockId(b), [parameter], const [], Return(parameter));
    }
    // An empty block that jumps on, which branches to it pass through.
    final onward = [
      if (b + 1 < g.count && !g.reached.contains(b + 1))
        b + 1
      else
        for (var t = g.early ? 2 : 1; t < g.count; t++)
          if (t != b) t,
    ].where((t) => g.parameters[t]!.isEmpty).toList();
    final empty =
        b > 0 &&
        g.parameters[b]!.isEmpty &&
        onward.isNotEmpty &&
        (b + 1 == g.count ||
            g.reached.contains(b + 1) ||
            onward.first == b + 1) &&
        random.nextInt(3) == 0;
    if (!empty) _body();
    if (b == 0) g.shared.addAll(pool.skip(g.shared.length));
    final end = empty
        ? Jump(Edge(BlockId(onward[random.nextInt(onward.length)])))
        : _end();
    for (final edge in end.edges) {
      g.reached.add(edge.block.index);
    }
    return BasicBlock(BlockId(b), g.parameters[b]!, definitions, end);
  }

  /// The guard of an early return: the entry only compares, and its block
  /// only returns a constant.
  BasicBlock<WordOp> _guard() {
    final tested = random.nextBool() ? constant() : pick();
    final c = define(
      random.nextBool()
          ? SignedLessI64(pick(), tested)
          : EqualI64(pick(), tested),
      keep: false,
    );
    g.reached.addAll([1, 2]);
    final (yes, no) = random.nextBool() ? (1, 2) : (2, 1);
    final block = BasicBlock(
      BlockId(b),
      g.parameters[b]!,
      definitions,
      Branch(c, edgeTo(yes), edgeTo(no)),
    );
    g.shared.addAll(pool.skip(g.shared.length));
    return block;
  }

  void _body() {
    for (var d = random.nextInt(5); d > 0; d--) {
      switch (random.nextInt(9)) {
        case 0:
          constant();
        case 1:
          define(AddI64(pick(), random.nextBool() ? pick() : constant()));
        case 2:
          define(SubI64(pick(), random.nextBool() ? pick() : constant()));
        case 3:
          define(CopyI64(pick()));
        case 4:
          final (left, right) = (pick(), pick());
          final c = define(SignedLessI64(left, right), keep: false);
          define(SelectI64(c, pick(), pick()));
        case 5:
          final c = define(EqualI64(pick(), pick()), keep: false);
          define(SelectI64(c, pick(), pick()));
        case 6:
          define(SignedLessI64(pick(), pick()));
        case 7:
          call(lend: true);
        default:
          call();
      }
    }
  }

  Transfer _end() {
    final must = b + 1 < g.count && !g.reached.contains(b + 1) ? b + 1 : null;
    if (must == null && random.nextInt(3) == 0 || b + 1 == g.count) {
      return Return(random.nextInt(3) == 0 ? call() : pick());
    }
    if (random.nextInt(4) == 0) return Jump(edgeTo(must ?? target()));
    final condition = _condition();
    final first = must ?? target();
    final second = target(not: first);
    final (yes, no) = random.nextBool() ? (first, second) : (second, first);
    return Branch(condition, edgeTo(yes), edgeTo(no));
  }

  /// A branch condition: a value, a comparison with zero, a sum's sign, the
  /// operands of a select's comparison again, or a comparison.
  ValueId _condition() {
    switch (random.nextInt(6)) {
      case 0:
        return pick();
      case 1:
        final zero = define(ConstI64(0));
        return define(EqualI64(pick(), zero), keep: false);
      case 2:
        final sum = define(AddI64(pick(), pick()));
        final zero = define(ConstI64(0));
        return define(SignedLessI64(sum, zero), keep: false);
      case 3:
        final (left, right) = (pick(), pick());
        final c = define(SignedLessI64(left, right), keep: false);
        define(SelectI64(c, pick(), pick()));
        return define(SignedLessI64(left, right), keep: false);
      case 4:
        final negative = define(ConstI64(-1 - random.nextInt(100)));
        return define(EqualI64(pick(), negative), keep: false);
      default:
        return define(
          random.nextBool()
              ? SignedLessI64(pick(), pick())
              : EqualI64(pick(), pick()),
          keep: false,
        );
    }
  }
}

/// How many arguments [callee] takes, as its name says.
int _arity(({String library, String name}) callee) =>
    int.parse(callee.name.substring(6));
