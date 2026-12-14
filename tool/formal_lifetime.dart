part of 'formal.dart';

// Use nonconsecutive fields so a collector assuming a field order fails.
final _observerLayouts = {
  4: HeapLayout(2, [], weak: WeakFields.reference(1)),
  5: HeapLayout(3, [], weak: WeakFields.property(2, 0)),
  6: HeapLayout(
    7,
    [5],
    weak: WeakFields.attachment(
      target: 2,
      detach: 4,
      owner: 1,
      callback: 6,
      token: 3,
      charge: 0,
    ),
  ),
};

const _lifetimeEntries = {
  registerResource,
  nextAttachment,
  accountExternal,
  runningFinalizer,
  closeResourcesAtExit,
};

/// Object numbers in the input graph do not depend on tracing order.
extension on _HeapTrace {
  List<int> graph(List<int> tags) {
    final addresses = [0, for (final tag in tags) allocate(tag)];
    for (final (id, address) in addresses.indexed) {
      if (id != 0) objects[address] = id;
    }
    return addresses;
  }

  void put(int object, int field, int value) =>
      store(object + heapFormat.offsetOf(field), value);

  int getWord(int object, int field) =>
      load(object + heapFormat.offsetOf(field));

  int name(int address) => address == 0 ? 0 : objects[address]!;

  void collect(List<int> addresses, List<int> roots) {
    stack(roots.length - 1, [for (final r in roots) addresses[r]]);
    call(collectGarbage, []);
  }
}

/// The first live property reveals its value, which owns another property.
/// The last property needs that second value as its key. Neither direction
/// of a separate cycle has a surviving key.
void _conditionalTrace(List<String> lines, _HeapTrace m) {
  final a = m.graph([2, 1, 5, 2, 2, 2, 2, 5, 5, 5, 5, 5, 4, 4, 5, 2]);
  final roots = [1, 8, 9, 10, 11, 12, 13, 14];
  final edges = [
    (8, 1, 2),
    (2, 2, 3),
    (3, 2, 4),
    (9, 4, 5),
    (10, 6, 7),
    (11, 7, 6),
    (12, 6, 1),
    (15, 1, 16),
  ];
  for (final (owner, key, value) in edges) {
    if (key != owner) m.put(a[owner], 2, a[key]);
    m.put(a[owner], 0, a[value]);
  }
  m.put(a[13], 1, a[5]);
  m.put(a[14], 1, a[6]);
  m.collect(a, roots);
  final marked = m.visited.toSet().toList()..sort();
  int after(int obj, int slot) => m.name(m.getWord(a[obj], slot));
  final slots = [
    for (final (owner, key, value) in edges)
      if (owner != 15 && owner != key) ...[
        (key, key, after(owner, 2)),
        (key, value, after(owner, 0)),
      ],
    (5, 5, after(13, 1)),
    (6, 6, after(14, 1)),
  ];
  void check(List<int> reach, List<(int, int, int)> fields, bool valid) {
    lines.add(
      'example : lifetime.accepts $roots $edges $reach $fields = $valid := by decide +kernel',
    );
  }

  check(marked, slots, true);
  check([...marked, 6, 7], slots, false);
  check(marked.where((x) => x != 5).toList(), slots, false);
  check(marked, [...slots, (6, 6, 6)], false);
}

// Two separate registrations owe the same native call. A dropped
// registration must not be invoked, even at normal shutdown.
const _resources = [
  (10, 3, true, 41, 200, 24),
  (11, 2, true, 42, 210, 32),
  (12, 3, false, 43, 220, 48),
  (13, 3, true, 41, 200, 16),
];
List<String> _register(_HeapTrace m, List<int> a) {
  final inputs = <String>[];
  for (final (id, target, active, callback, token, charge) in _resources) {
    inputs.add('⟨$target, $active, ($callback,$token), $charge⟩');
    final record = a[id];
    m.put(record, 0, charge);
    m.put(record, 2, a[target]);
    m.put(record, 3, token);
    m.put(record, 6, callback);
    m.call(registerResource, [record]);
    m.call(accountExternal, [charge]);
    if (!active) {
      m.put(record, 2, 0);
      m.put(record, 6, 0);
      m.call(accountExternal, [-charge]);
    }
  }

  return inputs;
}

void _attachmentTrace(List<String> lines, _HeapTrace m) {
  final a = m.graph([2, 2, 2, 2, 2, 6, 6, 6, 6, 6, 6, 6, 6]);
  final roots = [1, 2, 6, 7, 8, 9];
  // 1 is the owner, 2 stays reachable, 3 is lost, 4 is a token. The
  // final registration lost its owner. A detached one has no target.
  final events = [(6, 1, 3), (7, 1, 0), (8, 1, 2), (9, 5, 3)];
  for (final (id, owner, target) in events) {
    m.put(a[id], 1, a[owner]);
    m.put(a[id], 2, a[target]);
    m.put(a[id], 4, a[3]);
    m.put(a[id], 5, a[4]);
  }
  final inputs = _register(m, a);
  var guarded = true;
  final calls = <(int, int)>[];
  m.foreign = (address, token) {
    guarded &= m.call(runningFinalizer, []) == 1;
    calls.add((address, token));
    return 0;
  };
  m.collect(a, roots);
  final marked = m.visited.toSet().toList()..sort();
  final fields = [
    for (final (id, owner, target) in events) ...[
      (owner, owner, m.name(m.getWord(a[id], 1))),
      (target, target, m.name(m.getWord(a[id], 2))),
      (3, 3, m.name(m.getWord(a[id], 4))),
    ],
  ];
  final nativeRoots = [for (final r in _resources) r.$1];
  final graph = [for (final (id, _, _) in events) (id, id, 4)];
  lines.add(
    'example : lifetime.accepts ${[...roots, ...nativeRoots]} $graph $marked $fields = true := by decide +kernel',
  );

  _deliveries(lines, m, a, events, marked);
  int balance() => m.load(_HeapTrace._symbols[heapState]! + 120);
  final remaining = balance();
  final collected = calls.toList();
  List<(int, int)> close() {
    calls.clear();
    m.call(closeResourcesAtExit, []);
    guarded &= m.call(runningFinalizer, []) == 0;
    return calls.toList();
  }

  final shutdown = close(), again = close();
  final closed = balance();
  void check(List<(int, int)> now, List<(int, int)> exit, bool ok) {
    lines.add(
      'example : lifetime.releases $inputs $marked ⟨$now,$exit,$again,$guarded,$remaining,$closed⟩ = $ok := by decide +kernel',
    );
  }

  check(collected, shutdown, true);
  check(collected.skip(1).toList(), shutdown, false);
  check([...collected, ...shutdown], [], false);
  check(collected, [...shutdown, (43, 220)], false);
}

void _deliveries(
  List<String> lines,
  _HeapTrace m,
  List<int> a,
  List<(int, int, int)> events,
  List<int> marked,
) {
  // Deliveries and native registrations are now the only roots for
  // their records. Read past the end to check consumption.
  m.collect(a, [1, 2]);
  final offered = <int>[];
  for (var i = 0; i <= events.length; i++) {
    final item = m.call(nextAttachment, []);
    if (item != 0) {
      if (m.getWord(item, 5) != a[4]) throw StateError('Lost token');
      offered.add(m.name(item));
    }
  }
  if (offered.isEmpty) throw StateError('No delivery exercised');
  void deliver(List<int> ids, bool ok) {
    lines.add(
      'example : lifetime.deliveries $events $marked $ids = $ok := by decide +kernel',
    );
  }

  deliver(offered, true);
  deliver([], true);
  deliver([...offered, offered.first], false);
  deliver([7], false);
  deliver([8], false);
  deliver([9], false);
}

/// Place keys and successor links independently of the search's operands.
void _properties(List<String> lines, _HeapTrace m) {
  final body = propertySearch();
  verifyLir(body, {findProperty: 2});
  m.code[findProperty] = body;
  final cells = m.graph([2, 2, 2, 1, 1, 1]);
  for (final keys in [
    <int>[],
    [1],
    [0, 2],
    [2, 0, 1],
    [0, 1, 0],
    [3, 2, 1],
  ]) {
    final chain = <(int, int)>[];
    var head = 0;
    for (final (i, k) in keys.indexed) {
      final p = cells[4 + i];
      m.store(p + 8, cells[k]);
      m.store(p + 16, k == 0 ? 0 : cells[3]);
      m.store(p + 24, head);
      chain.insert(0, (p, cells[k]));
      head = p;
    }
    for (final key in cells.skip(1).take(3)) {
      final reads = <int>[];
      m.observeLoad = (_, address) => reads.add(address);
      final result = m.call(findProperty, [head, key]);
      void check(int found, List<int> loads, bool ok) => lines.add(
        'example : lifetime.search $chain $key $found $loads = $ok := by decide +kernel',
      );
      check(result, reads, true);
      if (keys.length == 3 && key == cells[1]) {
        check(result == 0 ? head : 0, reads, false);
        check(result, [...reads]..[0] += 8, false);
      }
    }
  }
}

int _lifetimes(List<String> lines) {
  final start = lines.length;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    _properties(lines, _HeapTrace(unit, linux, fixed: true));
    _conditionalTrace(lines, _HeapTrace(unit, linux, observers: true));
    _attachmentTrace(lines, _HeapTrace(unit, linux, observers: true));
  }
  return lines.length - start;
}
