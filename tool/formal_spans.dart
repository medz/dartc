part of 'formal.dart';

const _spanCases = [
  ([768, 128], 512),
  ([128, 128], 32),
  ([256], 112),
  ([128, 768], 512),
  ([640, 256], 512),
  ([256, 640], 512),
  ([512, 384, 256, 128], 512),
  ([1024, 1920, 1152], 1536),
  ([8192, 768, 256], 896),
  ([4480, 4224, 4096], 4224),
  ([896, 128, 640], 512),
  ([6144, 4096, 4096], 5120),
  ([5120, 6144, 7168, 4096], 6656),
  ([768, 640, 640, 512, 512, 896], 704),
];

/// Reclaim real inline arrays, then consume a prefix of each grant.
/// Asking for more than any suffix first puts every suffix in the index.
/// Record the actual bucket reads in the LIR. The expected runs and
/// their sizes come from the allocations, independently of the links.
int _spanSearches(List<String> lines) {
  final start = lines.length;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    for (final (lengths, request) in _spanCases) {
      _checkSearch(lines, _HeapTrace(unit, linux), lengths, request);
    }
  }
  return lines.length - start;
}

/// The first table access selects a size class. The mapped end of a
/// shorter run reveals each inspected size, independently of the table.
final class _SpanRoute(List<(int, int)> free) {
  // The grant slots and nine row masks precede the head table.
  static const _table = 176 + 7 * 64 * 16 + 9 * 8;
  String index(int Function(int) state, {bool flip = false}) {
    final rows = [for (var i = 9; i > 0; i--) _nat64(state(_table - i * 8))];
    final top = state(128);
    return '(${_nat64(flip ? top ^ 1 : top)}, $rows)';
  }

  final _lengths = {for (final (lo, hi) in free) lo + 8: hi - lo};
  final _probes = <(int, int)>[];
  int? _first;

  void read(int address) {
    final offset = address - _HeapTrace._symbols[heapState]!;
    if (offset >= _table && offset < heapStateBytes) _first ??= offset - _table;
    final at = address - _HeapTrace.arena;
    if (_lengths[at] case final length?) {
      _probes.add((at - 8, length));
    }
  }

  void check(
    List<String> lines,
    int bytes,
    int result,
    String occupied,
    int Function(int) state, {
    required bool controls,
  }) {
    final skipped = [
      for (final (at, n) in _probes)
        if (at != result) n,
    ];
    final rest = [
      for (final e in _lengths.entries)
        if (e.key != result + 8) e.value,
    ];
    void record(int offset, String remaining, bool ok) => lines.add(
      'example : spans.route $bytes $offset ${_lengths.values.toList()} '
      '$skipped $rest $occupied $remaining = $ok := by decide +kernel',
    );
    final remaining = index(state);
    record(_first!, remaining, true);
    if (controls) {
      record(_first! + 8, remaining, false);
      record(_first!, index(state, flip: true), false);
    }
  }
}

/// The call returns a scalar and retains nothing. The larger request
/// changes grants without collecting and leaves a suffix in the index.
int _rewinds(List<String> lines) {
  final count = lines.length;
  const use = (library: 'formal', name: 'useGrant');
  const region = (library: 'formal', name: 'stretch');
  final caller = MirFunction(region, [
    BasicBlock(
      BlockId(0),
      [ValueId(0)],
      [
        (ValueId(1), StaticCall(use, [ValueId(0)])),
      ],
      Return(ValueId(1)),
    ),
  ]);
  final callee = _useSpace(use, true);

  for (final stress in [false, true]) {
    for (final size in [32, 144]) {
      final m = _HeapTrace(4, false);
      m.code[use] = callee;
      m.code[region] = caller.lower(
        heapCalls: const (
          collecting: {use},
          retainingNothing: {use},
          givingBack: {},
        ),
        everyAllocation: stress,
      );
      const base = _HeapTrace.arena;
      int raw(int offset) => m.load(_HeapTrace._symbols[heapState]! + offset);
      int array(int bytes) => m.allocate(3, (bytes - 24) ~/ 8);
      array(128);
      final live = array(128);
      m.objects[live] = 0;
      m.stack(1, [live, live]);
      m.call(collectGarbage, []);
      final epoch = m.collections;
      array(48);
      m.call(region, [(size - 24) ~/ 8]);
      final cursor = raw(youngCursor), limit = raw(youngLimit);
      final next = array(limit - cursor) - base;
      final tail = size > 80 ? array(80) - base : 0;
      final same = m.collections == epoch;
      lines.add(
        'example : spans.rewind $size $stress $next ${limit - base} $tail $same = true := by decide +kernel',
      );
    }
  }
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    _rememberedRegion(lines, caller, use, _HeapTrace(unit, linux, fixed: true));
  }
  for (final n in [1, 8190]) {
    for (final gap in ['scalar', 'allocating', 'indirect']) {
      _consecutive(lines, n, gap);
    }
  }
  return lines.length - count;
}

/// A local owner survives collection while constructing its child. Its
/// queued store must keep naming that child even after the call returns.
void _rememberedRegion(
  List<String> lines,
  MirFunction caller,
  Declaration use,
  _HeapTrace m,
) {
  const scalar = (library: 'formal', name: 'identity');
  const v = ValueId.new;
  final inside = MirFunction(use, [
    BasicBlock(
      BlockId(0),
      [v(0)],
      [
        (v(1), NewInstance(1, 3, storage: .heap)),
        (v(2), StaticCall(scalar, [v(0)])),
        (v(3), NewInstance(2, 1, storage: .heap)),
        (v(4), WriteField(v(3), 0, v(2))),
        (v(5), WriteField(v(1), 0, v(3), reference: true)),
        (v(6), ReadField(v(1), 0, reference: true)),
        (v(7), ReadField(v(6), 0)),
      ],
      Return(v(7)),
    ),
  ]);
  final id = MirFunction(scalar, [
    BasicBlock(BlockId(0), [v(0)], [], Return(v(0))),
  ]);
  final bodies = {caller.declaration: caller, use: inside, scalar: id};
  final stores = storedParameters(bodies);
  final calls = (
    collecting: {use, caller.declaration},
    retainingNothing: stores.keys.where((d) => stores[d]!.isEmpty).toSet(),
    givingBack: <Declaration>{},
  );
  for (final f in bodies.values) {
    verifyMir(f, .frontend, {for (final d in bodies.keys) d: 1});
    m.code[f.declaration] = f.lower(heapCalls: calls);
  }
  if (caller.regions(calls).values.single[0] != 0) {
    throw StateError('Caller did not reserve a region.');
  }

  // Leave room only for the owner. The next allocation must collect.
  final keep = m.allocate(1);
  final spare = m._state(24) - m._state(16) - 32;
  for (var bytes = 0; bytes < spare; bytes += 32) {
    m.allocate(1);
  }
  final owner = m._state(16), prior = m._state(32), top = m._state(48);
  m.objects.addAll({keep: keep, owner: owner});
  m.stack(1, [keep, owner]);
  late int child;
  m.afterCall = (d, args, p) {
    if (d == allocateObject && args.first == 2) child = p;
  };
  final got = m.call(caller.declaration, [73]);
  final grant = m._state(32), cursor = m._state(16);
  final queued = [for (var i = top; i < m._state(48); i += 8) m.load(i)];
  m.stack(1, [keep, keep]);
  final next = m.allocate(2);
  m.objects.addAll({child: child, next: next});
  m.visited.clear();
  final young = m.call(collectGarbage, []);
  void check(int at, bool expected) => lines.add(
    'example : spans.remembered $prior $grant $owner $child ${m.load(owner + 8)} '
    '$got $queued $cursor $at $young ${m.visited} = $expected := by decide +kernel',
  );
  check(next, true);
  check(child, false);
}

LirFunction _useSpace(Declaration name, bool allocates) {
  final f = WordBuilder(name), b = f.block(1);
  if (allocates) {
    b.add(
      CallDirect(
        allocateReferences,
        [b.number(3), b.parameters.single],
        collects: true,
        signature: const CallSignature(returnsReference: true),
      ),
    );
  }
  b.end = Return(b.number(0));
  return f.finish();
}

/// The callee's entry and exit expose the true cursor independent of
/// any values that the caller saved or reused.
void _consecutive(List<String> lines, int count, String gap) {
  const region = (library: 'formal', name: 'pair');
  const use = (library: 'formal', name: 'transient');
  const other = (library: 'formal', name: 'interrupt');
  const v = ValueId.new;
  final clean = gap == 'scalar';
  final f = MirFunction(region, [
    BasicBlock(
      BlockId(0),
      [v(0), v(1)],
      [
        (v(2), StaticCall(use, [v(0)])),
        (v(3), IntLiteral(1)),
        (
          v(4),
          gap == 'indirect' ? Invoke(v(1), [v(3)]) : StaticCall(other, [v(3)]),
        ),
        (v(5), StaticCall(use, [v(0)])),
      ],
      Return(v(5)),
    ),
  ]);
  final signatures = {region: 2, use: 1, other: 1};
  verifyMir(f, .frontend, signatures);
  final m = _HeapTrace(4, false).._array(48);
  m.code[use] = _useSpace(use, true);
  m.code[other] = _useSpace(other, !clean);
  final code = f.lower(
    heapCalls: (
      collecting: {use, if (!clean) other},
      retainingNothing: {use},
      givingBack: {},
    ),
  );
  verifyLir(code, signatures);
  m.code[region] = code;
  final heap = _HeapTrace._symbols[heapState]!;
  String mark() => '(${m.load(heap + 16)}, ${m.load(heap + 32)})';
  final loads = <int>[], begins = <String>[], ends = <String>[];
  late String first;
  m.observeLoad = (owner, at) {
    if (owner == region) loads.add(at - heap);
  };
  m.beforeCall = (d) {
    if (d == use) begins.add(mark());
    if (d == other) first = mark();
  };
  m.afterCall = (d, _, _) {
    if (d == use) ends.add(mark());
  };
  m.foreign = (_, n) {
    first = mark();
    return m.call(other, [n]);
  };
  m.call(region, [count, 42]);
  final a = '⟨${begins.first}, ${ends.first}, $first⟩';
  void check(String b, List<int> reads, bool expected) {
    lines.add(
      'example : spans.consecutive $clean $a $b $reads = $expected := by decide +kernel',
    );
  }

  final b = '⟨${begins.last}, ${ends.last}, ${mark()}⟩';
  check(b, loads, true);
  check(b, loads.skip(2).toList(), false);
  if (!clean) check('⟨${begins.last}, ${ends.last}, $first⟩', loads, false);
}

void _checkSearch(
  List<String> lines,
  _HeapTrace m,
  List<int> lengths,
  int request,
) {
  const base = _HeapTrace.arena;
  int state(int offset) => m.load(_HeapTrace._symbols[heapState]! + offset);
  int array(int bytes) =>
      bytes == 16 ? m.allocate(2) : m.allocate(3, (bytes - 24) ~/ 8);
  final free = <(int, int)>[], live = <(int, int)>[];
  final roots = <int>[];
  final prefix = max(8192, lengths.reduce(max) + 128);
  for (final bytes in [128, ...lengths]) {
    final first = array(prefix + bytes) - base;
    final hole = first + prefix;
    live.add((first, hole));
    free.add((hole, hole + bytes));
    final address = array(128);
    m.objects[address] = roots.length;
    roots.add(address);
    live.add((address - base, address - base + 128));
  }
  m.stack(roots.length - 1, roots);
  m.call(collectGarbage, []);
  for (final (lo, _) in free) {
    if (array(prefix) - base + prefix != lo) {
      throw StateError('Grant crosses a live boundary.');
    }
  }
  final tail = array(16384);
  if (tail != roots.last + 128) throw StateError('Wrong sweep boundary');
  final capacity = state(youngLimit);
  array(capacity - state(youngCursor));
  live.add((tail - base, capacity - base));
  final epoch = m.collections;

  free.sort(_spanOrder);
  final route = _SpanRoute(free);
  final occupied = route.index(state);
  m.observeLoad = (_, at) => route.read(at);
  final got = (array(request) - base, state(youngLimit) - base);
  m.observeLoad = null;
  route.check(
    lines,
    request,
    got.$1,
    occupied,
    state,
    controls: identical(lengths, _spanCases.first.$1),
  );
  final rest = <(int, int)>[];
  // A request wider than a remaining suffix must return that suffix
  // to the chains. Consume the rest of every grant with one allocation.
  final suffix = state(youngCursor) - base;
  final split =
      got.$2 > suffix &&
      free.any((r) => r != got && r.$2 - r.$1 > got.$2 - suffix);
  void finish() {
    final n = state(youngLimit) - state(youngCursor);
    if (n != 0) array(n);
  }

  if (!split) finish();
  for (var i = 1; i < free.length + (split ? 1 : 0); i++) {
    final need = split && i == 1 ? got.$2 - suffix + 8 : 16;
    final lo = array(need) - base;
    final hi = state(youngLimit) - base;
    rest.add((lo, hi));
    finish();
  }
  final same = epoch == m.collections;
  final consumed = split ? (got.$1, suffix) : got;
  lines.add(
    'example : spans.accepts $request $live $free $got $consumed $rest $same = true := by decide +kernel',
  );
}

// Runs are offered shortest first, newest first for a tie.
int _spanOrder((int, int) a, (int, int) b) {
  final order = (a.$2 - a.$1).compareTo(b.$2 - b.$1);
  return order == 0 ? b.$1.compareTo(a.$1) : order;
}

/// Build two live ranges separated by a dead array. Fill the first grant,
/// then take the next one up to the end of the arena. A one-byte overlap
/// would corrupt the second live header on the following allocation.
int _checkRefills(List<String> lines) {
  var count = 0;
  for (final (prefix, gap, offset) in [
    (1, 1, 0),
    (7, 8, 8),
    (8, 9, 48),
    (9, 7, 112),
    (17, 15, 120),
  ]) {
    final m = _HeapTrace(4, false);
    int state(int offset) =>
        m.load(_HeapTrace._symbols[heapState]! + offset) - _HeapTrace.arena;
    int array(int bytes) => m.allocate(3, (bytes - heapFormat.payload) ~/ 8);
    final left = prefix * 128 - 8;
    final first = array(left);
    // The live bytes increase on both walks. Predict the end of each
    // arena from the roots rather than using a returned grant as a bound.
    const chunk = 65536;
    var budget = chunk;
    int capacity(int live) {
      // The roots here never reach the first 32 KiB of live storage.
      budget = min(budget + 8 * live, 8 * chunk + live ~/ 8);
      final total = live + budget;
      return (total + chunk - 1) ~/ chunk * chunk;
    }

    m.objects[first] = 0;
    m.stack(1, [first, first]);
    m.call(collectGarbage, []);
    if (state(youngLimit) != capacity(left)) {
      throw StateError('Unexpected first grant after the live prefix.');
    }
    array(gap * 128 + offset);
    final second = array(128);
    m.objects[second] = 1;
    m.stack(1, [first, second]);
    final right = second - _HeapTrace.arena;
    final live = [(0, left), (right, right + 128)];
    final cap = capacity(left + 128);
    void check(int lo, int hi, bool valid) {
      lines.add(
        'example : collection.reusable $cap $live ($lo,$hi) = $valid := by decide +kernel',
      );
    }

    m.call(collectGarbage, []);
    final lo = state(youngCursor), hi = state(youngLimit);
    if (hi != right - right % 32) throw StateError('Unused prefix at $hi.');
    check(lo, hi, true);
    check(lo, right + 1, false);
    array(hi - lo);
    final next = m.allocate(2) - _HeapTrace.arena;
    final limit = state(youngLimit);
    if (limit != cap) throw StateError('Wrong last grant end $limit.');
    check(next, limit, true);
    check(next, cap + 1, false);
    count += 2;
  }
  return count;
}
