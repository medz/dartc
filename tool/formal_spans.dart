part of 'formal.dart';

const _spanCases = [
  ([768, 128], 512),
  ([128, 128], 32),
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
      final m = _HeapTrace(unit, linux);
      const base = _HeapTrace.arena;
      int state(int offset) => m.load(_HeapTrace._symbols[heapState]! + offset);
      int array(int bytes) => m.allocate(3, (bytes - 24) ~/ 8);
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

      // Runs are offered shortest first, newest first for a tie.
      free.sort((a, b) {
        final order = (a.$2 - a.$1).compareTo(b.$2 - b.$1);
        return order == 0 ? b.$1.compareTo(a.$1) : order;
      });

      final route = _SpanRoute(free);
      final occupied = route.index(state);
      m.observeLoad = (_, at) => route.read(at);
      final got = (array(request) - base, state(youngLimit) - base);
      m.observeLoad = null;
      final claim = route.check(request, got.$1, occupied, route.index(state));
      lines.add('example : $claim = true := by decide +kernel');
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
        final need = split && i == 1 ? got.$2 - suffix + 8 : 24;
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
  }
  return lines.length - start;
}

/// The first table access selects a size class. The mapped end of a
/// shorter run reveals each inspected size, independently of the table.
final class _SpanRoute(List<(int, int)> free) {
  // Exact heads for 8-byte steps below 4 KiB, then exponents 12 to 33.
  static const _table = heapStateBytes - 534 * 8;
  String index(int Function(int) state) {
    final rows = [for (var i = 9; i > 0; i--) _nat64(state(_table - i * 8))];
    return '(${_nat64(state(136))}, $rows)';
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

  String check(int bytes, int result, String occupied, String remaining) {
    final skipped = [
      for (final (at, n) in _probes)
        if (at != result) n,
    ];
    final rest = [
      for (final e in _lengths.entries)
        if (e.key != result + 8) e.value,
    ];
    return 'spans.route $bytes ${_first!} ${_lengths.values.toList()} '
        '$skipped $rest $occupied $remaining';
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
  final f = WordBuilder(use);
  final b = f.block(1);
  b.add(
    CallDirect(
      allocateReferences,
      [b.number(3), b.parameters.single],
      collects: true,
      signature: const CallSignature(returnsReference: true),
    ),
  );
  b.end = Return(b.number(0));
  final callee = f.finish();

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
  return lines.length - count;
}
