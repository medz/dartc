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
  8: HeapLayout(2, [0]),
  9: HeapLayout(5, [0, 1], weak: WeakFields.event(2, 3, 4)),
};

const _lifetimeEntries = {
  registerResource,
  settleResources,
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
  int balance() => m.load(_HeapTrace._symbols[heapState]! + 112);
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
/// Observe the first link, cleared links and a full chain. Give each
/// occupied slot a distinct value and arm every pre-existing receiver.
void _properties(List<String> lines, _HeapTrace m) {
  for (final write in [false, true]) {
    final body = propertyAccess(write: write);
    verifyLir(body, {readProperty: 2, updateProperty: 3, allocateObject: 2});
    m.code[body.declaration] = body;
  }
  final cells = m.graph([2, 2, 2, 1, 1, 1, 2, 2, 2, 2]);
  for (final keys in [
    [0],
    [1],
    [0, 2],
    [2, 0, 1],
    [0, 1, 0],
    [3, 2, 1],
  ]) {
    final chain = [
      for (final (i, k) in keys.indexed)
        (cells[i + 4], cells[k], k == 0 ? 0 : cells[i + 7]),
    ];
    final head = chain.first.$1;
    for (final key in cells.skip(1).take(3)) {
      for (final value in [0, cells.last]) {
        var next = 0;
        for (final (p, k, v) in chain.reversed) {
          m.store(p + 4, 1, 1);
          m.store(p + 8, k);
          m.store(p + 16, v);
          m.store(p + 24, next);
          next = p;
        }
        final fresh = m._state(youngCursor), base = m._state(48);
        final read = <int>[], update = <int>[], writes = <(int, int)>[];
        m.grants.clear();
        m.observeLoad = (id, at) {
          if (id == readProperty) read.add(at);
          if (id == updateProperty && at >= _HeapTrace.arena) update.add(at);
        };
        m.observeWrite = (at, n) {
          if (at >= _HeapTrace.arena && at < fresh + 32) writes.add((at, n));
        };
        final old = m.call(readProperty, [head, key]);
        m.call(updateProperty, [head, key, value]);
        m.observeLoad = null;
        m.observeWrite = null;
        final effects = [for (final (at, n) in writes) (at, n, m.load(at, n))];
        final pushes = [for (var p = base; p < m._state(48); p += 8) m.load(p)];
        void check(
          bool ok, {
          int? prior,
          List<int>? loads,
          bool omit = false,
          List<(int, int, int)>? writes,
        }) => lines.add(
          'example : lifetime.access $chain $key $value $fresh '
          '⟨${prior ?? old},${loads ?? read},$update,${writes ?? effects},${m.grants},'
          '${omit ? [] : pushes}⟩ = $ok := by decide +kernel',
        );
        check(true);
        if (m.grants.isNotEmpty) {
          // Publishing an uninitialized cell must fail even with identical final bytes.
          final early = [...effects];
          early.insert(1, early.removeAt(4));
          check(false, writes: early);
        }
        if (keys.length == 3 && key == cells[1] && value != 0) {
          check(false, prior: old == 0 ? head : 0);
          check(false, loads: [...read]..[0] += 8);
          check(false, omit: true);
        }
      }
    }
  }
}

// Make every attachment pending with a real collection. Detaching by
// identity must cut out adjacent matches and suppress their queued calls.
void _detachTrace(List<String> lines, _HeapTrace m, List<int> keys) {
  const action = 413;
  const command = (library: 'trace', name: 'eventLoop');
  final f = WordBuilder(command);
  final b = f.block();
  final end = deliverEvents(f, b);
  end.end = Return(end.number(0));
  for (final body in [eventRemoval(), f.finish()]) {
    verifyLir(body, {nextAttachment: 0});
    m.code[body.declaration] = body;
  }
  // The first two items have the same token. The keys stay live.
  final a = m.graph([8, 2, 2, 2, 2, 2, for (final _ in keys) 9]);
  final chain = [
    for (final (i, key) in keys.indexed) (7 + i, key, i < 2 ? 5 : 6),
  ];
  m.store(a[1] + 8, chain.isEmpty ? 0 : a[7]);
  m.store(a[1] + 16, action);
  for (final (id, key, token) in chain) {
    m.store(a[id] + 8, a.elementAtOrNull(id + 1) ?? 0);
    m.store(a[id] + 16, a[token]);
    m.store(a[id] + 24, a[4]);
    m.store(a[id] + 32, a[key]);
    m.store(a[id] + 40, a[1]);
  }
  m.collect(a, [1, 2, 3]);
  final start = m._state(48);
  final inspected = <int>[];
  m.observeLoad = (body, at) {
    if (body == detachEvents && m.objects.containsKey(at - 32)) {
      inspected.add(m.name(at - 32));
    }
  };
  m.call(detachEvents, [a[1], a[2]]);
  final cleared = [
    for (final (id, _, _) in chain)
      if ([8, 16, 24, 32, 40].every((off) => m.load(a[id] + off) == 0)) id,
  ];
  final retained = <(int, int, int)>[];
  final seen = <int>{};
  for (var p = m.load(a[1] + 8); p != 0; p = m.load(p + 8)) {
    if (!seen.add(p)) throw StateError('Repeated attachment');
    retained.add((m.name(p), m.name(m.load(p + 32)), m.name(m.load(p + 16))));
  }
  final recorded = [
    for (var p = start; p < m._state(48); p += 8) m.name(m.load(p)),
  ];
  final calls = <(int, int)>[];
  m.foreign = (address, token) {
    calls.add((address, m.name(token)));
    return 0;
  };
  m.call(command, []);
  m.call(command, []);
  void check(List<int> marks, List<(int, int)> actual, bool valid) {
    lines.add(
      'example : lifetime.detach 1 2 $action $chain ⟨$inspected,$retained,$cleared,$marks,$actual⟩ = $valid := by decide +kernel',
    );
  }

  check(recorded, calls, true);
  if (keys.contains(2)) {
    check([], calls, false);
    check(recorded, [...calls, (action, 5)], false);
  }
  if (calls.isNotEmpty) {
    check(recorded, calls.skip(1).toList(), false);
    check(recorded, [...calls]..[0] = (action + 1, calls.first.$2), false);
  }
}

/// Decode the three allocations in the source, including intervening
/// operations. The amount being retained comes from the actual record.
Future<int> _registrationTrace(List<String> lines) async {
  final bodies = await _userMir('test/collection/leases.dart');
  final exercise = bodies.values.singleWhere(
    (f) => f.declaration.name.startsWith('exercise<'),
  );
  final start = lines.length;
  for (final body in [exercise, exercise.optimize()]) {
    final literals = <ValueId, int>{}, amounts = <ValueId, int>{};
    final steps = <String>[];
    for (final (id, op) in body.blocks.single.definitions) {
      if (op case IntLiteral(:final value)) literals[id] = value;
      if (op case WriteField(:final receiver, field: 5, :final value)) {
        amounts[receiver] = literals[value]!;
      }
      steps.add(switch (op) {
        StaticCall(target: registerResource, arguments: [final record]) =>
          '.publish ${amounts[record]!}',
        StaticCall(target: accountExternal, arguments: [final amount]) =>
          '.account ${literals[amount]!}',
        _ => '.other',
      });
    }
    final call = steps.indexOf('.account 32');
    void check(List<String> trace, bool ok) {
      lines.add(
        'example : lifetime.charges [32,16,48] $trace = $ok := by decide +kernel',
      );
    }

    check(steps, true);
    check([...steps]..insert(call, '.other'), false);
    check([...steps]..removeAt(call), false);
    check([...steps]..[call] = '.account 16', false);
  }
  return lines.length - start;
}

typedef _Claim = (int, int, int, int);

void _cancel(
  List<String> lines,
  _HeapTrace m,
  List<int> a,
  int base,
  List<_Claim> claims,
  int owner,
  List<(int, int)> calls,
) {
  final inspected = <int>[], writes = <(int, int)>[];
  final stop = m._state(104);
  int prefix() => m.load(_HeapTrace._symbols[heapState]! + 124, 4);
  final prior = prefix();
  final actions = {for (final c in claims) a[c.$1] + 32: c.$1};
  m.observeLoad = (body, at) {
    // Reading a registration's action starts a visit. A second
    // vector load can also occur when displacing a keyed survivor.
    if (body == settleResources && actions[at] != null) {
      inspected.add(actions[at]!);
    }
  };
  m.observeStore = (at) {
    if (base <= at && at < stop) {
      writes.add(((at - base) ~/ 8, prior + inspected.length));
    }
  };
  m.call(settleResources, [a[owner], a[3], 0]);
  m.observeLoad = null;
  m.observeStore = null;
  final retained = <_Claim>[];
  for (var at = base; at < m._state(104); at += 8) {
    final p = m.load(at);
    retained.add((
      m.name(p),
      m.name(m.load(p + 24)),
      m.name(m.load(p + 16)),
      m.load(p + 48),
    ));
  }
  final cleared = [
    for (final (id, _, _, _) in claims)
      if ([8, 32, 48].every((offset) => m.load(a[id] + offset) == 0)) id,
  ];
  final charge = m._state(112);
  void check(
    bool ok, {
    int? limit,
    int? end,
    List<_Claim>? ids,
    List<int>? loads,
    List<(int, int)>? moves,
    int? bytes,
  }) {
    lines.add(
      'example : lifetime.cancel $owner 3 ${limit ?? prior} $claims '
      '⟨${end ?? prefix()},${loads ?? inspected},${moves ?? writes},'
      '${ids ?? retained},$cleared,${bytes ?? charge},$calls⟩ = $ok := by decide +kernel',
    );
  }

  check(true);
  check(false, end: prefix() + 1);
  check(false, limit: claims.length + 1);
  check(false, ids: retained.skip(1).toList());
  check(false, bytes: charge + 8);
  if (writes.isNotEmpty) check(false, moves: [...writes]..[0] = (0, 0));
  if (inspected.isNotEmpty) check(false, loads: inspected.skip(1).toList());
}

// The first pass exposes a prefix of null keys. Add more matches,
// collect part of the prefix, then detach using the other owner.
void _cancelTrace(List<String> lines, _HeapTrace m) {
  const first = [
    (6, 1, 0, 24),
    (7, 1, 3, 48),
    (8, 1, 0, 16),
    (9, 2, 3, 24),
    (10, 1, 4, 32),
    (11, 1, 3, 64),
  ];
  const more = [(12, 1, 3, 8), (13, 1, 3, 32), (14, 1, 0, 64)];
  final a = m.graph([
    2,
    2,
    2,
    2,
    2,
    for (final _ in [...first, ...more]) 6,
  ]);
  final base = m._state(104);
  final resources = <String>[];
  void append(List<_Claim> claims) {
    for (final (id, owner, key, bytes) in claims) {
      final target = id == 6 || id == 14 ? 4 : 5;
      resources.add('⟨$target, ${key != 3}, (71,$id), $bytes⟩');
      final words = [a[target], a[key], a[owner], 71, id, bytes];
      for (final (i, value) in words.indexed) {
        m.store(a[id] + 8 * (i + 1), value);
      }
      m.call(registerResource, [a[id]]);
      m.call(accountExternal, [bytes]);
    }
  }

  final calls = <(int, int)>[];
  var guarded = true;
  m.foreign = (address, token) {
    guarded &= m.call(runningFinalizer, []) == 1;
    calls.add((address, token));
    return 0;
  };
  append(first);
  _cancel(lines, m, a, base, first, 1, calls);
  append(more);
  _cancel(
    lines,
    m,
    a,
    base,
    [first[0], first[2], first[3], first[4], ...more],
    1,
    calls,
  );
  const roots = [1, 2, 3, 5];
  m.collect(a, roots);
  final now = calls.toList();
  calls.clear();
  const cleared = (10, 1, 0, 32);
  _cancel(lines, m, a, base, [first[2], cleared, first[3]], 2, calls);
  _cancel(lines, m, a, base, [first[2], cleared], 2, calls);
  final remaining = m._state(112);
  m.call(closeResourcesAtExit, []);
  final exit = calls.toList();
  calls.clear();
  m.call(closeResourcesAtExit, []);
  final closed = m._state(112);
  guarded &= m.call(runningFinalizer, []) == 0;
  lines.add(
    'example : lifetime.releases $resources $roots ⟨$now,$exit,$calls,$guarded,$remaining,$closed⟩ = true := by decide +kernel',
  );
  lines.add(
    'example : (${m._state(120)},${m._state(104) - base}) = (0,0) := by decide +kernel',
  );
}

int _lifetimes(List<String> lines) {
  final start = lines.length;
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    _properties(
      lines,
      _HeapTrace(
        unit,
        linux,
        shapes: {
          1: HeapLayout(3, [2], weak: WeakFields.property(0, 1)),
          2: HeapLayout(1, []),
        },
      ),
    );
    _conditionalTrace(lines, _HeapTrace(unit, linux, observers: true));
    _attachmentTrace(lines, _HeapTrace(unit, linux, observers: true));
    _cancelTrace(
      lines,
      _HeapTrace(unit, linux, fixed: true, nativeResources: true),
    );
    for (final keys in [
      <int>[],
      [2],
      [3, 3],
      [2, 3, 2, 2, 3, 2],
    ]) {
      _detachTrace(
        lines,
        _HeapTrace(unit, linux, fixed: true, observers: true),
        keys,
      );
    }
  }
  return lines.length - start;
}
