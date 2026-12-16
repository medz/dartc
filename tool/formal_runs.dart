part of 'formal.dart';

extension on _HeapTrace {
  int _state(int offset) => load(_HeapTrace._symbols[heapState]! + offset);
  int _relative(int offset) => _state(offset) - _HeapTrace.arena;
  int _array(int bytes) =>
      allocate(3, (bytes - heapFormat.payload) ~/ 8) - _HeapTrace.arena;
  (int, int, int) get _sweep => (_relative(0), _relative(168), _relative(160));

  void _collectLive(List<String> lines, int live) {
    final prior = _state(88);
    call(collectGarbage, []);
    final check = 'runs.allowance $prior $live';
    final next = _state(88);
    lines.add('example : $check $next = true := by decide +kernel');
    lines.add('example : $check ${next + 1} = false := by decide +kernel');
  }

  List<int> _watchLines() {
    final words = <int>[];
    final bottom = _state(56);
    final service = fixed ? 'hole' : 'refill';
    observeLoad = (owner, at) {
      final delta = bottom - at;
      if (owner.name == service &&
          delta > 0 &&
          delta <= (1 << 25) + 8 &&
          delta % 8 == 0) {
        words.add(delta ~/ 8 - 1);
      }
    };
    return words;
  }

  void _checkScan(List<String> lines, int prefix, int stop, List<int> reads) {
    final grant = (_relative(youngCursor), _relative(youngLimit));
    final claim = 'runs.scanned $prefix $stop $grant';
    lines.add('example : $claim $reads = true := by decide +kernel');
    lines.add('example : $claim ${[0, ...reads]} = false := by decide +kernel');
  }

  // An empty work stack ends the occupancy map. Its contents
  // must agree with the extents of the actual live allocations.
  void _stamp(List<String> lines, List<(int, int)> live, int word) {
    final bottom = _state(56);
    final bits = load(bottom - 8 * (word + 1));
    final check = 'runs.stamp $fixed $live $word';
    lines.add('example : $check ${_nat64(bits)} = true := by decide +kernel');
    lines.add(
      'example : $check ${_nat64(bits ^ 1)} = false := by decide +kernel',
    );
  }
}

BigInt _nat64(int bits) => BigInt.from(bits).toUnsigned(64);

int _checkRuns(List<String> lines) {
  final start = lines.length;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    _wordSweep(lines, _HeapTrace(unit, linux));
    _straddle(lines, _HeapTrace(unit, linux));
    _isolatedLines(lines, _HeapTrace(unit, linux));
    for (final (prefix, stop) in [
      (64, 128),
      (4032, 4096),
      (4096, 16448),
      (2016, 2080),
    ]) {
      _firstRun(lines, _HeapTrace(unit, linux), prefix, stop);
    }
    _pressure(lines, _HeapTrace(unit, linux));
    for (final live in [32768, 65536, 524288, 524296]) {
      final m = _HeapTrace(unit, linux);
      final root = m.call(allocateObject, [7, live]);
      m.store(root + heapFormat.count, live - heapFormat.payload);
      m.objects[root] = 0;
      m.stack(1, [root, root]);
      m._collectLive(lines, live);
      m._collectLive(lines, live);
    }
    for (final bytes in [32, 40, 48, 56]) {
      _prefix(lines, _HeapTrace(unit, linux), bytes);
    }
    for (var size = 16; size <= 64; size += 8) {
      _returnGrant(lines, _HeapTrace(unit, linux), size);
    }
    for (final n in referenceAllocations.keys) {
      _returnGrant(lines, _HeapTrace(unit, linux), 24 + 8 * n, count: n);
    }
    _upperBound(lines, _HeapTrace(unit, linux), 1 << 20, 1);
    _upperBound(lines, _HeapTrace(unit, linux), 5 << 20, 2);
    _lastPage(lines, _HeapTrace(unit, linux));
    _compactLines(lines, _HeapTrace(unit, linux, fixed: true));
  }
  return lines.length - start;
}

// The only remaining gap has the last 63 lines of one word and the
// first 63 of the next. A wide request must leave it intact.
void _straddle(List<String> lines, _HeapTrace m) {
  const base = _HeapTrace.arena;
  final cap = m._relative(youngLimit);
  m._array(64);
  final left = m._array(2016);
  m._array(4032);
  final right = m._array(cap - 6112);
  final roots = [base + left, base + right];
  m.objects.addAll({roots.first: 0, roots.last: 1});
  m.stack(1, roots);
  final upper = m.call(allocateObject, [7, 1 << 20]);
  m.store(upper + heapFormat.count, (1 << 20) - heapFormat.payload);
  m._collectLive(lines, cap - 4096);
  final epoch = m.collections;
  final prefix = m._array(64);
  final stop = m._relative(48);
  final first = m._array(4096);
  final (fine, _, high) = m._sweep;
  final tail = m._array(4032);
  m._array(stop - cap - 4032);
  final later = m._array(4032);
  final claim =
      'runs.straddle $cap $left $right $prefix $tail $stop '
      '${upper - base} $first $fine $high';
  lines.add(
    'example : $claim $later ${epoch == m.collections} = true := by decide +kernel',
  );
  lines.add('example : $claim $first true = false := by decide +kernel');
}

// Reach single lines on either side of a word boundary and inside it,
// separated by live arrays. A two-line run straddles another boundary.
const _isolatedHoles = [
  (0, 1),
  (2, 1),
  (5, 2),
  (62, 1),
  (64, 1),
  (68, 1),
  (127, 2),
  (130, 1),
  (191, 1),
  (193, 1),
  (258, 1),
];

void _isolatedLines(List<String> lines, _HeapTrace m) {
  const base = _HeapTrace.arena;
  final fill = m._array;
  final roots = <int>[], live = <(int, int)>[], free = <(int, int)>[];
  var offset = 0, total = 0;
  void retain(int stop) {
    if (stop == offset) return;
    final p = fill(stop - offset);
    m.objects[base + p] = roots.length;
    roots.add(base + p);
    live.add((p, p + stop - offset));
    total += stop - offset;
  }

  for (final (i, count) in _isolatedHoles) {
    retain(i * 32);
    final p = fill(count * 32);
    offset = p + count * 32;
    free.add((p, offset));
  }
  retain(266 * 32);
  m.stack(roots.length - 1, roots);
  m._collectLive(lines, total);
  for (var i = 0; i < 5; i++) {
    m._stamp(lines, live, i);
  }
  free.add((live.last.$2, m._relative(48)));
  final epoch = m.collections, grants = <(int, int)>[], cursors = <int>[];
  const position = _SpanRoute._table;
  final bottom = m._state(56);
  int? row, mask;
  var scanning = false;
  m.observeLoad = (owner, at) {
    if (owner.name != 'refill') return;
    if (at == _HeapTrace._symbols[heapState]! + position) scanning = true;
    final distance = bottom - at;
    if (scanning && distance > 0 && distance <= (1 << 25)) {
      row = distance ~/ 8 - 1;
    }
  };
  m.observeLeadingZeros = (owner, bits) {
    if (scanning && owner.name == 'refill') mask = bits;
  };
  for (var i = 0; i < free.length; i++) {
    scanning = false;
    row = mask = null;
    final prior = m._state(position);
    final lo = fill(32);
    final hi = m._relative(youngLimit);
    grants.add((lo, hi));
    cursors.add(m._state(position));
    if (scanning) {
      final word = m.load(bottom - 8 * (row! + 1));
      final check = 'runs.single $live $prior $row ${_nat64(word)}';
      final result = '$lo ${cursors.last}';
      lines.add(
        'example : $check ${_nat64(mask!)} $result = true := by decide +kernel',
      );
      lines.add(
        'example : $check ${_nat64(mask! ^ 1)} $result = false := by decide +kernel',
      );
    }
    if (hi > lo + 32) fill(hi - lo - 32);
  }
  final check = 'runs.isolated $live $free ${epoch == m.collections}';
  lines.add('example : $check $grants $cursors = true := by decide +kernel');
  lines.add(
    'example : $check ${[...grants]..last = grants.first} $cursors = false := by decide +kernel',
  );
  lines.add(
    'example : $check $grants ${[...cursors]..last = 0} = false := by decide +kernel',
  );
}

// An unchanged old set first leaves a short grant, then a long one.
// Check the choice of trace as well as the threshold it leaves behind.
void _pressure(List<String> lines, _HeapTrace m) {
  m.allocate(7, 40);
  final a = m.allocate(1), b = m.allocate(7, 8192);
  m.objects.addAll({a: 0, b: 1});
  m.stack(1, [a, b]);
  for (var i = 0; i < 3; i++) {
    if (i == 2) m.allocate(7, 1024);
    final prior = m._state(80), old = m._state(72), spent = m._state(144);
    final young = m.call(collectGarbage, []);
    final claim = 'runs.pressure $prior $old $spent ${m._state(72)}';
    final next = m._state(80);
    lines.add('example : $claim $young $next = true := by decide +kernel');
    lines.add(
      'example : $claim ${1 - young} $next = false := by decide +kernel',
    );
  }
}

void _prefix(List<String> lines, _HeapTrace m, int bytes) {
  m._array(bytes);
  final root = m.allocate(2);
  m.objects[root] = 0;
  m.stack(1, [root, root]);
  m.call(collectGarbage, []);
  final start = m._relative(youngCursor), end = m._relative(youngLimit);
  final claim = 'runs.beforeHeader ${root - _HeapTrace.arena} $start';
  lines.add('example : $claim $end = true := by decide +kernel');
  lines.add('example : $claim ${end + 16} = false := by decide +kernel');
}

/// A small hole remains between two runs containing completely free
/// words. Consume each whole grant so no free-list search can mask a
/// duplicate, omission or return across a live boundary.
void _wordSweep(List<String> lines, _HeapTrace m) {
  const base = _HeapTrace.arena;
  final live = <(int, int)>[], free = <(int, int)>[];
  final roots = <int>[];
  for (final (space, bytes) in [
    (128, 128),
    (256, 1600),
    (8192, 128),
    (384, 256),
    (6144, 128),
    (512, 128),
  ]) {
    final hole = m._array(space);
    free.add((hole, hole + space));
    final p = m._array(bytes);
    live.add((p, p + bytes));
    m.objects[p + base] = roots.length;
    roots.add(p + base);
  }
  m.stack(roots.length - 1, roots);
  final total = live.fold<int>(0, (n, r) => n + r.$2 - r.$1);
  m._collectLive(lines, total);
  final epoch = m.collections;
  free.add((live.last.$2, m._relative(48)));
  for (final i in [0, 1, 5]) {
    m._stamp(lines, live, i);
  }
  final grants = <(int, int)>[];
  for (var i = 0; i < free.length; i++) {
    final before = m._sweep;
    final lo = m._array(24);
    final hi = m._relative(youngLimit);
    if (i > 0) {
      lines.add(
        'example : runs.advances ${1 << 33} $before ${m._sweep} = true := by decide +kernel',
      );
    }
    grants.add((lo, hi));
    m._array(hi - lo - 24);
  }
  lines.add(
    'example : runs.partition $live $free $grants ${epoch == m.collections} = true := by decide +kernel',
  );
}

// The two roots delimit the whole initial run. Its last line can be
// in the word that supplied the first line or beyond several blank words.
void _firstRun(List<String> lines, _HeapTrace m, int prefix, int stop) {
  final left = _HeapTrace.arena + m._array(prefix);
  m._array(stop - prefix);
  final right = _HeapTrace.arena + m._array(32);
  m.objects[left] = 0;
  m.objects[right] = 1;
  m.stack(1, [left, right]);
  final reads = m._watchLines();
  m.call(collectGarbage, []);
  m._checkScan(lines, prefix, stop, reads);
}

void _compactLines(List<String> lines, _HeapTrace m) {
  const base = _HeapTrace.arena;
  for (var i = 0; i < 7; i++) {
    m.allocate(2);
  }
  final root = m.allocate(1);
  m.objects[root] = 0;
  m.stack(1, [root, root]);
  final reads = m._watchLines();
  m.call(collectGarbage, []);
  m._checkScan(lines, 256, m._relative(48), reads);
  final lo = root - base;
  final live = [(lo, lo + 32)];
  m._stamp(lines, live, 0);
  final grant = (m._relative(youngCursor), m._relative(youngLimit));
  lines.add(
    'example : collection.reusable ${m._relative(48)} $live $grant = true := by decide +kernel',
  );
}

void _returnGrant(List<String> lines, _HeapTrace m, int width, {int? count}) {
  final cap = m._relative(youngLimit);
  final epoch = m.collections;
  // Exercise both ends of the table and two tags per slot.
  final tag = width == 16 ? 64 : width - 1;
  for (final key in [tag, tag + 64]) {
    m.classes[key] = count == null
        ? HeapLayout(width ~/ 8 - 1, [])
        : HeapLayout(0, [], stride: 8);
  }
  m.data(heapLayouts, HeapLayout.encode(m.classes));
  final reads = <int>[];
  m.observeLoad = (_, at) => reads.add(at - _HeapTrace._symbols[heapState]!);
  final service = count == null
      ? fixedAllocations[width]!
      : referenceAllocations[count]!;
  int reserve(int key) => m.call(service, [key]) - _HeapTrace.arena;
  final first = reserve(tag);
  final cut = m._relative(youngLimit);
  final second = reserve(tag + 64);
  m.observeLoad = null;
  final a64 = m.unit == 4;
  final fragment = (a64 ? arm.compileFunction : compileFunction)(
    m.code[service]!,
    service.name,
    (d) => d.name,
    isolated: {heapState: 0},
  );
  // Entry through both loads, including the optional frame record.
  final start = (count ?? 0) == 0 ? 0 : (a64 ? 2 : 4);
  final code = a64
      ? Uint32List.sublistView(fragment.code)
            .take(start + (width < 48 ? 4 : 5))
            .toList()
      : fragment.code.take(start + 29).toList();
  final check = 'runs.group $cap $width $tag $cut $first $second $a64';
  void emit(List<int> words, bool ok) =>
      lines.add('example : $check $words $reads = $ok := by decide +kernel');
  emit(code, true);
  // Change the mask, the row address and the final load independently.
  emit([...code]..[start + (a64 ? 0 : 6)] ^= a64 ? 1 << 10 : 1, false);
  emit([...code]..[start + (a64 ? 1 : 10)] ^= a64 ? 1 << 10 : 8, false);
  emit([...code]..[code.length - 1] ^= a64 ? 1 << 15 : 8, false);
  final front = m._array(cut);
  final rest = m.allocate(2) - _HeapTrace.arena;
  final stop = m._relative(youngLimit);
  final debit = m._state(144);
  lines.add(
    'example : runs.transfer $cap $width $cut $first $second $front $rest $stop $debit ${epoch == m.collections} = true := by decide +kernel',
  );
}

// The byte array has no traced elements. Its storage comes from fresh
// pages, so a count and tag suffice before exposing it to the collector.
void _upperBound(List<String> lines, _HeapTrace m, int extent, int passes) {
  const base = _HeapTrace.arena;
  final bytes = extent + 8;
  final small = m.allocate(2);
  m.objects[small] = 0;
  m.stack(1, [small, small]);
  final wide = m.call(allocateObject, [7, bytes]);
  m.store(wide + heapFormat.count, bytes - heapFormat.payload);
  m.objects[wide] = 1;
  m.stack(1, [small, wide]);
  final origin = m._state(56);
  final front = m._relative(48), back = m._relative(152);
  m.fills.clear();
  m._collectLive(lines, 16 + bytes);
  final state = _HeapTrace._symbols[heapState]!;
  lines.add(
    'example : runs.clears $state $heapStateBytes $base $origin $front $back '
    '${m.fills} = true := by decide +kernel',
  );
  final low = m._relative(48), high = m._relative(152);
  final probes = _arenaEdges(m, low, high);
  final offset = wide - base;
  lines.add(
    'example : runs.arena $low $high $bytes $offset $probes = true := by decide +kernel',
  );
  final live = [(small - base, small - base + 16), (offset, offset + bytes)];
  m._stamp(lines, live, offset ~/ 2048);
  m._stamp(lines, live, ((1 << 33) ~/ 2048) - 1);

  // A request for the whole arena cannot fit around these two live roots.
  // Only the smaller live set leaves more than twice its size free below.
  // Both cases must finish by retracing both roots in full.
  final epoch = m.collections;
  final walked = <(int, int)>[];
  (int, int, int) colors() =>
      (m._state(64), m.load(small + 5, 1), m.load(wide + 5, 1));
  final prior = colors();
  final traces = <(int, int, int, int)>[];
  m.afterTrace = (young) {
    final (state, left, right) = colors();
    traces.add((young, state, left, right));
  };
  m.observeMark = (address) =>
      walked.add((m.collections - epoch, address - base));
  try {
    m.call(allocateObject, [7, 1 << 33]);
    throw StateError('Allocation overlapped a live object.');
  } on Declaration catch (id) {
    if (id != _HeapTrace._abort) rethrow;
  }
  m.observeMark = null;
  m.afterTrace = null;
  if (m.collections - epoch != passes) {
    throw StateError('Expected $passes passes for $bytes bytes, got $traces.');
  }
  walked.sort((a, b) => a.$2.compareTo(b.$2));
  final check =
      'runs.exhausted ${m.collections - epoch} ${small - base} $offset $walked $prior';
  lines.add('example : $check $traces = true := by decide +kernel');
  final (young, current, left, _) = traces.last;
  for (final stale in [
    (young, current, left, prior.$3),
    (young, prior.$1, prior.$2, prior.$3),
  ]) {
    lines.add(
      'example : $check ${[...traces.take(passes - 1), stale]} = false := by decide +kernel',
    );
  }
}

// Start a refill with one occupancy word of space left between both ends.
// No GC is due here. Every allocation and access uses the actual services.
void _lastPage(List<String> lines, _HeapTrace m) {
  const state = _HeapTrace._symbols;
  const base = _HeapTrace.arena;
  final end = m._relative(48);
  final high = end + 2048;
  m._array(end);
  m.store(state[heapState]! + 152, base + high);
  m.store(state[heapState]! + 88, 2 * end);
  final epoch = m.collections;
  final block = m._array(1024);
  lines.add(
    'example : runs.growth $end $high 1024 $block ${m._relative(48)} ${m._relative(152)} ${m.collections == epoch} = true := by decide +kernel',
  );
}

List<(int, bool)> _arenaEdges(_HeapTrace m, int low, int high) {
  const base = _HeapTrace.arena;
  return [
    for (final p in [
      0,
      low - 8,
      low,
      high - 8,
      high,
      high + 1,
      high + 8,
      (1 << 33) - 8,
      1 << 33,
    ])
      (p, m.call(inArena, [base + p]) != 0),
  ];
}
