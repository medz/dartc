part of 'formal.dart';

/// Execute the service LIR cooperatively. A mutex section is atomic.
/// Yield between computing a slice and committing it so that the owner
/// sometimes has to wait for the last worker to publish.
final class _Actor(final int handle) {
  int result = 0, waiting = 0;
  late final Iterator<void> steps;
  bool exited = false;
}

final class _ThreadTrace({
  required final bool linux,
  required final bool persistent,
  final int resident = 0,
  final int? maximum,
  final int cpus = 4,
  var int pressure = 0,
  final String failure = '',
}) {
  static const _plain = (library: 'formal', name: 'plain');
  static const _sum = (library: 'formal', name: 'sum');
  static const _whole = (library: 'formal', name: 'whole');
  static const _piece = (library: 'formal', name: 'piece');
  static const _pool = 512, _grain = 8;
  final _code = <Declaration, LirFunction>{};
  final _symbols = <String, int>{threadPool: _pool};
  final _addresses = <int, Declaration>{};
  final _actors = <int, _Actor>{};
  final _memory = <int, int>{
    for (var i = 0; i < threadPoolBytes; i += 8) _pool + i: 0,
  };
  final _nodes = <int, int>{};
  final _sync = <(int, bool)>{};
  int _failedJoin = 0, _published = 0;
  final _ranges = <(int, int)>[], _copies = <List<int>>[];
  final _claims = <int>[], _joins = <int>[];
  int _next = 10000, _lock = 0, _created = 0, _called = 0;
  int _close = 0, _waits = 0;
  int _second = 1, _samples = 0;
  List<int> _expected = const [];

  int _space(int bytes) {
    final at = _next;
    _next += (bytes + 7) & -8;
    return at;
  }

  int _address(Declaration id) => _symbols[_symbol(id)]!;
  String _symbol(Declaration id) => '${id.library}.${id.name}';

  late final _services = threadServices(
    linux: linux,
    symbol: _symbol,
    launchNanos: 100,
    persistent: persistent,
    resident: resident,
    maximum: maximum,
  );

  void _build(int arity) {
    MirFunction stub(Declaration id, int n) => MirFunction(id, [
      BasicBlock(
        BlockId(0),
        [for (var i = 0; i < n; i++) ValueId(i)],
        [(ValueId(n), IntLiteral(0))],
        Return(ValueId(n)),
      ),
    ]);
    final bodies = [
      ..._services,
      ...transferServices(_symbol, _grain),
      if (persistent) threadEntry(_symbol),
      workerEntry(_whole, stub(_plain, arity)),
      workerEntry(_piece, stub(_sum, arity == 0 ? 2 : 3), reduction: true),
    ];
    final signatures = {
      ...threadImports(linux: linux, adaptive: resident != maximum),
      onProcessExit: 3,
      threadBody: 2,
      moveBytes: 3,
      _plain: arity,
      _sum: arity == 0 ? 2 : 3,
      for (final body in bodies) body.declaration: body.parameters.length,
    };
    for (final body in bodies) {
      verifyLir(body, signatures);
      final addr = _space(8);
      _code[body.declaration] = body;
      _symbols[_symbol(body.declaration)] = addr;
      _addresses[addr] = body.declaration;
    }
    if (persistent && _execute(threadMain, [11, 13]) != 24) {
      throw StateError('Lost the process entry arguments.');
    }
  }

  /// Charge direct calls to their actual callee, including the deepest
  /// one. Indirect calls reach either adapter and can add six words.
  void frames(StringBuffer out) {
    final indirect =
        max(
          integerFrameBound(_code[_whole]!),
          integerFrameBound(_code[_piece]!),
        ) +
        sumRangeValues * 8;
    final bounds = callFrameBounds(_services, indirectBytes: indirect);
    _rewrote(bounds.length, 'native service frames');
    for (final broken in [false, true]) {
      String point(Declaration id) {
        final bound = bounds[id]! - (broken && id == runRanges ? 1 : 0);
        return '⟨$bound, ${_address(id)}⟩';
      }

      final arcs = <String>[];
      for (final body in _services) {
        final caller = point(body.declaration);
        final frame = integerFrameBound(body);
        arcs.add('.call $caller ⟨0, 0⟩ $frame');
        for (final block in body.blocks) {
          for (final (_, op) in block.definitions) {
            if (op is CallDirect && bounds.containsKey(op.target)) {
              arcs.add('.call $caller ${point(op.target)} $frame');
            } else if (op is CallAddress) {
              arcs.add('.call $caller ⟨0, 0⟩ ${frame + indirect}');
            }
          }
        }
      }
      out.writeln(
        'example : ([${arcs.join(', ')}] : List scalars.Arc).all scalars.valid '
        '= ${!broken} := by decide +kernel',
      );
    }
  }

  int _execute(Declaration id, List<int> args) {
    final owner = _Actor(0);
    owner.steps = _run(owner, _code[id]!, args).iterator;
    _actors[0] = owner;
    while (!owner.exited) {
      var progress = false;
      for (final actor in _actors.values.toList()) {
        if (actor.exited || actor.waiting != 0) continue;
        progress = true;
        if (!actor.steps.moveNext()) {
          actor.exited = true;
          if (owner.waiting == -actor.handle) owner.waiting = 0;
        }
        if (_lock != 0) throw StateError('Blocked with a mutex.');
      }
      if (!progress) throw StateError('No thread can make progress.');
    }
    return owner.result;
  }

  Iterable<void> _run(_Actor actor, LirFunction fn, List<int> args) sync* {
    final values = <ValueId, int>{};
    int read(ValueId value) => values[value]!;
    var block = fn.blocks.first;
    while (true) {
      for (final (i, p) in block.parameters.indexed) {
        values[p] = args[i];
      }
      for (final (id, op) in block.definitions) {
        final a = operandsOf(op).map(read).toList();
        if (op is CallDirect || op is CallAddress) {
          final target = op is CallDirect
              ? op.target
              : _addresses[a.removeAt(0)]!;
          if (_code[target] case final code?) {
            if (op is CallAddress) {
              if (_lock != 0) throw StateError('Computing under the lock.');
              // The owner reserves the first claim before any worker can run.
              if (persistent && _claims.isEmpty) {
                _published = _memory[_pool + 232]!;
              }
              _claims.add(actor.handle);
            }
            yield* _run(actor, code, a);
            if (op is CallAddress) yield null;
          } else {
            yield* _call(actor, target, a);
          }
          values[id] = actor.result;
          continue;
        }
        values[id] = switch (op) {
          ConstI64(:final bits) => bits,
          StackSpace(:final bytes) => _space(bytes),
          DataAddress(:final symbol) => _symbols[symbol]!,
          ZeroExtendI32() => a.single.toUnsigned(32),
          AddI64() => a.first + a.last,
          SubI64() => a.first - a.last,
          MulI64() => a.first * a.last,
          UnsignedDivideI64() => a.first ~/ a.last,
          EqualI64() => a.first == a.last ? 1 : 0,
          SignedLessI64() => a.first < a.last ? 1 : 0,
          SelectI64() => a.first != 0 ? a[1] : a[2],
          LoadWord(:final offset, :final width) =>
            _memory[a.single + offset]!.toUnsigned(width.bytes * 8),
          StoreWord(:final offset, :final width) =>
            _memory[a.first + offset] = a.last.toUnsigned(width.bytes * 8),
          _ => throw StateError('Unexpected thread operation $op'),
        };
      }
      final end = block.end;
      if (end is Return) {
        actor.result = read(end.value);
        return;
      }
      final edge = switch (end) {
        Jump(:final edge) => edge,
        Branch(:final condition, :final yes, :final no) =>
          read(condition) != 0 ? yes : no,
        Return() => throw StateError('unreachable'),
      };
      args = edge.arguments.map(read).toList();
      block = fn.blocks.singleWhere((b) => b.id == edge.block);
    }
  }

  Iterable<void> _call(_Actor actor, Declaration id, List<int> a) sync* {
    // A C int can leave arbitrary bits above bit 31.
    const upper = 1 << 32;
    actor.result = upper;
    switch (id) {
      case threadBody:
        actor.result = a.first + a.last;
      case _sum:
        if (_expected.isNotEmpty && _memory[a[2]] != 53) {
          throw StateError('Lost an invariant argument.');
        }
        _ranges.add((a[1], a.first));
        actor.result = _total(a.first) - _total(a[1]);
      case _plain:
        if (a.length != _expected.length ||
            a.indexed.any((p) => p.$2 != _expected[p.$1])) {
          throw StateError('Lost scalar arguments.');
        }
        _called++;
        actor.result = 709;
      case moveBytes:
        _copies.add(a);
        actor.result = a.first;
      case onProcessExit:
        if (a[1] != _pool || a.last != 0) {
          throw StateError('Wrong exit context.');
        }
        if (failure == 'register') {
          actor.result = upper + 1;
        } else {
          _close = a.first;
        }
      case (library: 'libc', name: final name) when name.startsWith('pthread_'):
        yield* _pthread(actor, name, a);
      case (library: 'libc', name: final name):
        actor.result = _system(name, a);
      default:
        throw StateError('Unexpected call $id');
    }
  }

  Iterable<void> _pthread(_Actor actor, String name, List<int> a) sync* {
    switch (name) {
      case 'pthread_mutex_lock':
        if (_lock != 0) throw StateError('Recursive lock.');
        _lock = a.single;
      case 'pthread_mutex_unlock':
        if (_lock != a.single) throw StateError('Lock not owned.');
        _lock = 0;
      case 'pthread_cond_wait':
        if (_lock != a.last) throw StateError('Unprotected wait.');
        if (actor.handle == 0) _waits++;
        _lock = 0;
        actor.waiting = a.first;
        yield null;
        _lock = a.last;
      case 'pthread_cond_signal' || 'pthread_cond_broadcast':
        if (_lock == 0) throw StateError('Unprotected notification.');
        for (final child in _actors.values) {
          if (child.waiting != a.single) continue;
          child.waiting = 0;
          if (name == 'pthread_cond_signal') break;
        }
      case 'pthread_create':
        if (failure == 'create' || failure == 'partial' && _created == 1) {
          actor.result += 11;
          return;
        }
        final child = _Actor(++_created);
        child.steps = _run(child, _code[_addresses[a[2]]]!, [a.last]).iterator;
        if (_nodes[a.last] != 0) throw StateError('Invalid worker node.');
        _nodes[a.last] = child.handle;
        _actors[child.handle] = child;
        _memory[a.first] = child.handle;
      case 'pthread_join':
        if (_lock != 0) throw StateError('Join under lock.');
        final child = _actors[a.first]!;
        if (failure == 'join' || failure == 'joinLast' && child.handle == 1) {
          _failedJoin = child.handle;
          actor.result += 22;
          return;
        }
        if (!child.exited) {
          actor.waiting = -child.handle;
          yield null;
        }
        if (!child.exited || child.result != 0) {
          throw StateError('Unfinished worker.');
        }
        _joins.add(child.handle);
      case 'pthread_mutex_init' || 'pthread_cond_init':
        if (failure == name || failure == 'done' && _sync.length == 2) {
          actor.result += 12;
        } else if (!_sync.add((a.first, name == 'pthread_mutex_init'))) {
          throw StateError('Duplicate synchronization object.');
        }
      case 'pthread_mutex_destroy' || 'pthread_cond_destroy':
        if (!_sync.remove((a.single, name == 'pthread_mutex_destroy'))) {
          throw StateError(
            'Destroyed an uninitialized synchronization object.',
          );
        }
        if (_lock != 0 || _joins.length != _created) {
          throw StateError('Destroyed a live synchronization object.');
        }
      default:
        throw StateError('Unexpected synchronization $name');
    }
  }

  int _system(String name, List<int> a) {
    const upper = 1 << 32;
    switch (name) {
      case 'malloc':
        if (failure == 'allocate') return 0;
        final node = _space(a.single);
        _nodes[node] = 0;
        return node;
      case 'free':
        final handle = _nodes.remove(a.single);
        if (handle != 0 && !_joins.contains(handle)) {
          throw StateError('Freed a worker without joining it.');
        }
      case 'sysconf':
        if (maximum == resident) {
          throw StateError('Fixed team sampled pressure.');
        }
        _samples++;
        return cpus;
      case 'sched_getaffinity':
        if (failure == 'affinity') return upper + 1;
      case '__sched_cpucount':
        return upper + cpus;
      case 'sysinfo':
        _memory[a.single + 8] = pressure << 16;
      case 'sysctl':
        _memory[a[2]] = pressure << 11;
        _memory[a[2] + 16] = 2048;
      case 'clock_gettime':
        _memory[a.last] = _second;
        _memory[a.last + 8] = failure == 'slow' && _created > 0 ? 1000 : 0;
      case 'abort':
        throw const _JoinFailure();
      default:
        throw StateError('Unexpected system call $name');
    }
    return upper;
  }

  // Alternate contributions near the word boundary and through zero.
  int _total(int n) => n * 0x7123456789abcdef;

  void _finish() {
    if (_close != 0) _execute(_addresses[_close]!, [_pool]);
    if (_sync.length != (persistent && _memory[_pool + 160] == 1 ? 3 : 0)) {
      throw StateError('Wrong synchronization lifetime.');
    }
    if (_nodes.isNotEmpty || _joins.length != _created) {
      throw StateError('Not every worker was released.');
    }
  }

  void batch(StringBuffer out, List<String> traces, int n, int arity) {
    _build(arity);
    final table = _space(16),
        range = _space(40),
        plain = _space(32 + 8 * arity);
    _memory[table] = range;
    _memory[range] = _address(_piece);
    _memory[range + 16] = n;
    _memory[range + 32] = 53;
    _memory[table + 8] = plain;
    _memory[plain] = _address(_whole);
    _memory[plain + 16] = 0;
    _expected = [for (var i = 0; i < arity; i++) 61 + 3 * i];
    for (final (i, bits) in _expected.indexed) {
      _memory[plain + 32 + 8 * i] = bits;
    }
    final demand = n ~/ _grain;
    try {
      _execute(runRanges, [table, 2, n < _grain ? 1 : 2, _grain]);
      if (_called != 1 ||
          _memory[plain + 8] != 709 ||
          _memory[range + 8] != _total(n)) {
        throw StateError('The owner read an incomplete result.');
      }
      _finish();
      if (failure.startsWith('join')) {
        throw StateError('Returned after a failed join.');
      }
    } on _JoinFailure {
      if (_failedJoin == 0 || !_nodes.containsValue(_failedJoin)) rethrow;
    }
    if (failure.isEmpty) {
      final available = pressure < cpus ? cpus : cpus * cpus ~/ (pressure + 1);
      final select =
          'allocation $demand $resident ${maximum ?? demand} $available';
      _example(out, '$select $_created');
      _example(out, '$select ${_created + 1}', false);
    } else {
      final expected = switch (failure) {
        'join' || 'joinLast' => min(demand, cpus),
        'partial' => 1,
        'slow' => max(1, resident),
        _ => 0,
      };
      if (_created != expected) {
        throw StateError('Wrong recovery for $failure.');
      }
    }
    final rs = _slices(_ranges);
    _example(out, 'covers $n $rs');
    _example(out, 'covers ${n + 1} $rs', false);
    if (_created <= 2 && _claims.length <= 7) {
      String seq(List<int> xs) => '<<${xs.join(', ')}>>';
      traces.add(
        '[workers |-> $_created, claims |-> ${seq(_claims)}, '
        'joins |-> ${seq(_joins)}, failed |-> $_failedJoin]',
      );
    }
  }

  void _example(StringBuffer out, String check, [bool expected = true]) =>
      out.writeln('example : $check = $expected := by decide +kernel');

  String _slices(Iterable<(int, int)> rs) =>
      '[${rs.map((p) => '⟨${p.$1},${p.$2}⟩').join(', ')}]';

  void reuse(StringBuffer out) {
    _build(0);
    for (final (grains, load, second) in [
      (5, 0, 1),
      (2, 0, 1),
      (4, 7, 2),
      (5, 0, 3),
    ]) {
      pressure = load;
      _second = second;
      final live = _nodes.length;
      final n = grains * _grain;
      _claims.clear();
      _copies.clear();
      _execute(moveMemory, [4000, 3000, n]);
      if (_samples != second) throw StateError('Wrong sampling interval.');
      final active = _claims.toSet().length - 1;
      final capacity = cpus * cpus ~/ max(cpus, load + 1);
      final policy =
          'reuse ${grains - 1} 0 $cpus $capacity $live ${_nodes.length}';
      _example(out, '$policy $_published $active');
      _example(out, '$policy $_published $grains', false);
      if (_nodes.length >= grains) {
        _example(out, '$policy ${_nodes.length} $active', false);
      }
      final slices = _slices(
        _copies.map((a) => (a[1] - 3000, a[1] - 3000 + a[2])),
      );
      _example(out, 'covers $n $slices');
    }
    _finish();
  }

  void copy(StringBuffer out, int n, int distance) {
    _build(0);
    const src = 3000;
    final to = src + distance;
    if (_execute(moveMemory, [to, src, n]) != to) {
      throw StateError('Lost the destination.');
    }
    _finish();
    if (_created == 0 && distance.abs() >= n && n >= 2 * _grain) {
      throw StateError('No transfer work reached a helper.');
    }
    final parts = _slices(_copies.map((a) => (a[1] - src, a[1] - src + a[2])));
    final copies = '[${_copies.map((a) => '⟨${a.join(', ')}⟩').join(', ')}]';
    _example(out, 'transfer $to $src $n $parts $copies');
    _example(out, 'transfer ${to + 1} $src $n $parts $copies', false);
  }
}

final class const _JoinFailure();

Future<void> _checkThreads(String lean, String bin) async {
  final out = StringBuffer(
    'import dartc.runtime.ranges\nimport dartc.optimize.scalars\nopen ranges\n',
  );
  final traces = <String>[];
  var waited = 0;
  for (final linux in [false, true]) {
    _ThreadTrace(linux: linux, persistent: true).reuse(out);
    for (final persistent in [false, true]) {
      for (final (cpus, load, floor, cap, n, arity) in [
        (1, 0, 0, null, 3, 0),
        (1, 0, 0, null, 9, 1),
        (1, 1, 0, null, 19, 2),
        (3, 0, 0, 2, 33, 6),
        (6, 10, 2, 4, 109, 8),
        (2, 8, 2, 2, 20, 2),
        (8, 15, 0, null, 1089, 3),
      ]) {
        final machine = _ThreadTrace(
          linux: linux,
          persistent: persistent,
          cpus: cpus,
          pressure: load,
          resident: floor,
          maximum: cap,
        );
        machine.batch(out, traces, n, arity);
        machine.frames(out);
        waited += machine._waits;
      }
      for (final failure in [
        'pthread_mutex_init',
        'pthread_cond_init',
        'done',
        'allocate',
        'create',
        'partial',
        'join',
        'joinLast',
        'slow',
        if (linux) 'affinity',
        if (persistent) 'register',
      ]) {
        _ThreadTrace(
          linux: linux,
          persistent: persistent,
          failure: failure,
          resident: failure == 'slow' ? 2 : 0,
        ).batch(out, traces, failure == 'slow' ? 35 : 19, 2);
      }
      for (final (n, delta) in [
        (7, 9),
        (16, 16),
        (19, -18),
        (67, -67),
        (40, 0),
      ]) {
        _ThreadTrace(linux: linux, persistent: persistent).copy(out, n, delta);
      }
    }
  }
  _rewrote(waited, 'waiting for native results');
  _rewrote(traces.length, 'native batches');
  final file = File('$lean/.lake/Ranges.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts the native frames, scheduling, reduction and transfer slices.',
  );
  await _checkInterleavings(lean, traces);
}

Future<void> _checkInterleavings(String lean, List<String> traces) async {
  final work = Directory('$lean/.lake/threads')..createSync(recursive: true);
  File('${work.path}/Traces.tla').writeAsStringSync(
    '---- MODULE Traces ----\n'
    'Runs == {\n${traces.toSet().join(',\n')}\n}\n====\n',
  );
  for (final name in ['Threads.tla', 'Threads.cfg']) {
    File('formal/$name').copySync('${work.path}/$name');
  }
  await _run([
    'java',
    '-XX:+UseParallelGC',
    '-cp',
    await setup.tlc(),
    'tlc2.TLC',
    '-cleanup',
    'Threads',
  ], work.path);
  stdout.writeln(
    'TLC accepts the interleavings of ${traces.length} native batches.',
  );
}
