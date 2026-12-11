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
    final calls = [for (final site in fragment.calls) site.offset ~/ 4];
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
  final allocation = Allocation(function);
  final blocks = function.blocks, starts = emitter.starts;
  final sorted = {...starts, words.length}.toList()..sort();
  int limit(int b) => sorted.firstWhere((s) => s > starts[b]);
  bool conditional(int w) =>
      w >> 24 == 0x54 && w & 0x10 == 0 || w >> 25 == 0x5A;
  bool jump(int w) => w >> 26 == 5;
  bool setsFlags(int w) =>
      const [0x162, 0x1E2].contains(w >> 23 & 0x1FF) ||
      const [0x558, 0x758].contains(w >> 21);
  int distance(int w) =>
      jump(w) ? (w & 0x3FFFFFF).toSigned(26) : (w >> 5 & 0x7FFFF).toSigned(19);
  int retarget(int w, int at, int to) => jump(w)
      ? w & ~0x3FFFFFF | (to - at) & 0x3FFFFFF
      : w & ~(0x7FFFF << 5) | ((to - at) & 0x7FFFF) << 5;
  int invert(int w) => w >> 25 == 0x5A ? w ^ 1 << 24 : w ^ 1;
  List<int> changed(int at, int word) => [...words]..[at] = word;
  bool still(Edge edge) => [
    for (final (i, parameter) in blocks[edge.block.index].parameters.indexed)
      if (allocation.locations[parameter] case final to?)
        allocation.locations[edge.arguments[i]] == to,
  ].every((same) => same);
  List<int> reach(int t, [int depth = 0]) => [
    t,
    if (blocks[t] case BasicBlock(definitions: [], end: Jump(:final edge))
        when t != 0 && depth < blocks.length && still(edge))
      ...reach(edge.block.index, depth + 1),
  ];
  final exit = emitter.earlyExit?.index;
  // The first block that a branch reaches of a block's code, and whether it
  // calls or branches, which a block may not do in another's words.
  bool busy(int b) =>
      [for (var at = starts[b]; at < limit(b); at++) words[at]]
          .any((w) => conditional(w) || jump(w) || w >> 26 == 0x25);
  for (final (b, block) in blocks.indexed) {
    final branches = [
      for (var at = starts[b]; at < limit(b); at++)
        if (conditional(words[at])) at,
    ];
    final end = block.end;
    Set<int> startsOf(Edge edge) => {
      for (final t in reach(edge.block.index)) starts[t],
    };
    if (end is Branch &&
        branches.isNotEmpty &&
        startsOf(end.yes).intersection(startsOf(end.no)).isEmpty) {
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
      if (reused && setter != null && word >> 24 == 0x54) {
        yield ('reused flags', changed(setter, 0xD503201F));
      }
    }
    final outside = {
      for (final edge in end.edges)
        ...reach(edge.block.index).map((t) => starts[t]),
    };
    for (var at = starts[b]; at < limit(b); at++) {
      final word = words[at];
      if (!jump(word) && !conditional(word) || calls.contains(at)) continue;
      final to = at + distance(word);
      if (to >= starts[b] && to < limit(b)) continue;
      if (outside.contains(to)) {
        final direct = {for (final edge in end.edges) starts[edge.block.index]};
        if (direct.contains(to)) continue;
        // A threaded jump: one through a block that calls is wrong.
        final wrong = [
          for (final (c, _) in blocks.indexed)
            if (busy(c) && !outside.contains(starts[c])) starts[c],
        ].firstOrNull;
        if (wrong != null) {
          yield ('threaded jumps', changed(at, retarget(word, at, wrong)));
        }
      } else if (!jump(word)) {
        continue;
      } else if (words.indexOf(0xD65F03C0, to) case final ret when ret > to) {
        // The shared epilogue: skipping its restore is wrong.
        yield ('shared epilogues', changed(at, retarget(word, at, ret)));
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
      'locs := ${list([for (final MapEntry(:key, :value) in allocation.locations.entries) '(${key.index}, ${value.isRegister ? '.reg ${value.register}' : '.slot ${8 * (saved + value.slot)}'})'])} } : Fn)';
}

/// A LIR function whose blocks branch on comparisons, test values against
/// zero, compare a sum's sign, call and return from several blocks, jump
/// through empty blocks and pass values along edges.
LirFunction _controlFunction(Random random) {
  var next = 0;
  ValueId fresh() => ValueId(next++);
  final count = 2 + random.nextInt(6);
  final arity = 1 + random.nextInt(4);
  final entryParameters = [for (var i = 0; i < arity; i++) fresh()];
  final early = count >= 4 && random.nextInt(4) == 0;
  final parameters = <int, List<ValueId>>{
    0: entryParameters,
    for (var b = 1; b < count; b++)
      b: early && b == 1
          ? const []
          : [for (var i = random.nextInt(3); i > 0; i--) fresh()],
  };
  final reached = {0};
  final shared = <ValueId>[...entryParameters];
  final blocks = <BasicBlock<WordOp>>[];
  var called = false;
  for (var b = 0; b < count; b++) {
    final definitions = <(ValueId, WordOp)>[];
    final pool = [...shared, if (b > 0) ...parameters[b]!];
    ValueId pick() => pool[random.nextInt(pool.length)];
    ValueId define(WordOp operation, {bool keep = true}) {
      final id = fresh();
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
    Edge edgeTo(int target) =>
        Edge(BlockId(target), [for (final _ in parameters[target]!) pick()]);
    int target({int? not}) {
      final choices = [
        for (var t = early ? 2 : 1; t < count; t++)
          if (t != not) t,
      ];
      return choices.isEmpty ? not! : choices[random.nextInt(choices.length)];
    }

    // The guard of an early return: the entry only compares, and its block
    // only returns a constant.
    if (early && b == 0) {
      final tested = random.nextBool() ? constant() : pick();
      final c = define(
        random.nextBool()
            ? SignedLessI64(pick(), tested)
            : EqualI64(pick(), tested),
        keep: false,
      );
      reached.addAll([1, 2]);
      final (yes, no) = random.nextBool() ? (1, 2) : (2, 1);
      blocks.add(
        BasicBlock(
          BlockId(b),
          parameters[b]!,
          definitions,
          Branch(c, edgeTo(yes), edgeTo(no)),
        ),
      );
      shared.addAll(pool.skip(shared.length));
      continue;
    }
    if (early && b == 1) {
      blocks.add(
        BasicBlock(BlockId(b), const [], definitions, Return(constant())),
      );
      continue;
    }
    // An empty block that jumps on, which branches to it pass through.
    final onward = [
      if (b + 1 < count && !reached.contains(b + 1))
        b + 1
      else
        for (var t = early ? 2 : 1; t < count; t++)
          if (t != b) t,
    ].where((t) => parameters[t]!.isEmpty).toList();
    final empty =
        b > 0 &&
        parameters[b]!.isEmpty &&
        onward.isNotEmpty &&
        (b + 1 == count || reached.contains(b + 1) || onward.first == b + 1) &&
        random.nextInt(3) == 0;
    if (!empty) {
      for (var d = random.nextInt(5); d > 0; d--) {
        switch (random.nextInt(8)) {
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
          default:
            final callee = _callees[random.nextInt(_callees.length)];
            called = true;
            define(
              CallDirect(callee, [
                for (var i = 0; i < int.parse(callee.name.substring(6)); i++)
                  pick(),
              ]),
            );
        }
      }
    }
    if (b == 0) shared.addAll(pool.skip(shared.length));
    final must = b + 1 < count && !reached.contains(b + 1) ? b + 1 : null;
    Transfer end;
    if (empty) {
      end = Jump(Edge(BlockId(onward[random.nextInt(onward.length)])));
    } else if (must == null && random.nextInt(3) == 0 || b + 1 == count) {
      if (random.nextInt(3) == 0) {
        called = true;
        final callee = _callees[random.nextInt(_callees.length)];
        end = Return(
          define(
            CallDirect(callee, [
              for (var i = 0; i < int.parse(callee.name.substring(6)); i++)
                pick(),
            ]),
          ),
        );
      } else {
        end = Return(pick());
      }
    } else if (random.nextInt(4) == 0) {
      end = Jump(edgeTo(must ?? target()));
    } else {
      final ValueId condition;
      switch (random.nextInt(6)) {
        case 0:
          condition = pick();
        case 1:
          final zero = define(ConstI64(0));
          condition = define(EqualI64(pick(), zero), keep: false);
        case 2:
          final sum = define(AddI64(pick(), pick()));
          final zero = define(ConstI64(0));
          condition = define(SignedLessI64(sum, zero), keep: false);
        case 3:
          final (left, right) = (pick(), pick());
          final c = define(SignedLessI64(left, right), keep: false);
          define(SelectI64(c, pick(), pick()));
          condition = define(SignedLessI64(left, right), keep: false);
        case 4:
          final negative = define(ConstI64(-1 - random.nextInt(100)));
          condition = define(EqualI64(pick(), negative), keep: false);
        default:
          condition = define(
            random.nextBool()
                ? SignedLessI64(pick(), pick())
                : EqualI64(pick(), pick()),
            keep: false,
          );
      }
      final first = must ?? target();
      final second = target(not: first);
      final (yes, no) = random.nextBool() ? (first, second) : (second, first);
      end = Branch(condition, edgeTo(yes), edgeTo(no));
    }
    for (final edge in end.edges) {
      reached.add(edge.block.index);
    }
    blocks.add(BasicBlock(BlockId(b), parameters[b]!, definitions, end));
  }
  if (early && !called) {
    // An early return needs a frame to skip.
    final last = blocks.removeLast();
    blocks.add(
      BasicBlock(last.id, last.parameters, [
        ...last.definitions,
        (fresh(), CallDirect(_callees[0], const [])),
      ], last.end),
    );
  }
  return LirFunction(_callee, blocks);
}
