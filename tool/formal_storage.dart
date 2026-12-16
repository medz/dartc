part of 'formal.dart';

/// In storage.dart the first array supplies the only live reference at the
/// second allocation. In renew.dart only the integer bound crosses the call.
/// Read the zero-fill extent from the image the OS loads.
Future<void> _arrayStorage(List<String> lines) async {
  for (final empty in [false, true]) {
    final source = empty ? 'renew' : 'storage';
    await _withEntry('test/collection/$source.dart', (units, entry) {
      for (final target in Target.values) {
        for (final always in [false, true]) {
          final plan = ObjectPlan(
            units,
            target: target,
            entry: entry,
            cExports: const [],
          );
          late String metadata;
          final result = plan.command(
            identifier: source,
            namesFunctions: true,
            collectsAlways: always,
            contract: SsaCodeContract(
              requiredBodies: {declarationOf(entry)},
              onHeap: (state, layouts, maps) =>
                  metadata = '$state $layouts $maps',
            ),
          );
          if (result case SsaCommandFallback(:final reason)) {
            throw StateError('$source $target always=$always: $reason');
          }
          final image = (result as SsaCommandImage).image.bytes;
          final data = ByteData.sublistView(image);
          // Read the linked service names, including the terminator.
          // A prefix match would confuse allocate with allocateBytes.
          final strings = latin1.decode(image);
          final arrays = strings.contains('dartc:runtime.allocateBytes\x00');
          final general = strings.contains('dartc:runtime.allocate\x00');
          void linked(bool seen, bool expected) => lines.add(
            'example : sole_array.linked $empty $always $arrays $seen = $expected := by decide +kernel',
          );
          linked(general, true);
          linked(!general, false);
          final (lower, start, bytes, end) = target == Target.macosArm64
              ? _machStorage(data, lines)
              : _elfStorage(data);
          final claim = 'runs.storage $always $empty $lower $start';
          void check(int length, int stop, bool expected) => lines.add(
            'example : $claim $length $stop $metadata = $expected := by decide +kernel',
          );
          check(bytes, end, true);
          check(bytes, start + bytes - 1, false);
          if (!always) check(88, end, false);
        }
      }
    });
  }
  _reissue(lines);
}

void _reissue(List<String> lines) {
  for (final (unit, linux) in [(4, false), (4, true), (1, true)]) {
    // Saving a callee register does not make it a root.
    final frames = FrameUses()..include([], [], {0: 32});
    _issued(lines, unit, linux, frames);
    final m = _HeapTrace(unit, linux, frames: frames);
    for (final n in [1, 16381, 16382]) {
      m.allocate(3, n);
      final limit = m._relative(youngLimit), prior = m._state(youngGrant);
      m.call(collectGarbage, []);
      final cursor = m._relative(youngCursor);
      final stop = m._relative(youngLimit), grant = m._state(youngGrant);
      void check(List<int> roots, int next, bool expected) => lines.add(
        'example : collection.reissue $roots 0 $limit $prior $cursor $stop $next = $expected := by decide +kernel',
      );
      check([], grant, true);
      check([0], grant, false);
      check([], prior, false);
    }
  }
}

List<(BigInt, bool)> _grantAddresses(_HeapTrace m, int size, int limit) {
  final positions = {
    -8,
    0,
    size - 8,
    limit - 16,
    limit - 8,
    limit - 7,
    limit,
    limit + 8,
  };
  return [
    for (final n in positions)
      (
        BigInt.from(n).toUnsigned(64),
        m.call(inArena, [_HeapTrace.arena + n]) != 0,
      ),
  ];
}

/// Start without a mapping. Observe the same allocator that the compiled
/// program calls, including growth and a later, smaller request.
void _issued(List<String> lines, int unit, bool linux, FrameUses frames) {
  _HeapTrace fresh() => _HeapTrace(unit, linux, frames: frames, open: false);
  final m = fresh();
  final state = _HeapTrace._symbols[heapState]!;
  final access = <int>[], maps = <int>[], failed = <int>[];
  void touch(int at, int length) {
    if (state <= at && at < state + heapStateBytes) {
      access.add(at - state + length);
    }
  }

  m.observeBytes = (_, at, length) => touch(at, length);
  m.observeWrite = touch;
  m.afterCall = (target, args, result) {
    if (target == _HeapTrace._map) maps.add(args[1]);
  };
  const capacity = 1 << 33;
  const requests = [24, 65536, 65544, 65552, 16, capacity, capacity + 8];
  var last = 0;
  for (final size in requests) {
    final prior = m._state(youngGrant);
    maps.clear();
    access.clear();
    try {
      const tag = 2;
      final result = m.call(allocateObject, [tag, size]);
      // Locate both ends independently of the runtime's limit word.
      final limit = max(max(last, 65536), size);
      final probes = _grantAddresses(m, size, limit);
      final data = [
        result - _HeapTrace.arena,
        m.load(result),
        m._relative(8),
        m._relative(youngCursor),
        m._relative(youngLimit),
        m._state(youngGrant),
        probes,
        access,
        maps,
      ];
      void check(List<Object> seen, bool ok) => lines.add(
        'example : collection.issued $tag $size $prior $last ⟨${seen.join(', ')}⟩ = $ok := by decide +kernel',
      );
      check(data, true);
      if (size == 65544) {
        check([...data]..[3] = size - 8, false);
        check([...data]..[7] = [...access, 48], false);
        final tail = BigInt.from(limit - 8);
        final bad = [
          for (final (p, inside) in probes) (p, p != tail && inside),
        ];
        check([...data]..[6] = bad, false);
      }
      last = limit;
    } catch (e) {
      if (e != _HeapTrace._abort) rethrow;
      failed.add(size);
    }
  }
  final missing = fresh();
  missing.system = (name, _) {
    if (name == _HeapTrace._map.name) return -1;
    if (name == _HeapTrace._abort.name) throw _HeapTrace._abort;
    throw StateError(name);
  };
  var aborted = false;
  try {
    missing.call(allocateObject, [2, 24]);
  } catch (e) {
    if (e != _HeapTrace._abort) rethrow;
    aborted = true;
  }
  lines.add(
    'example : collection.rejected $requests $failed $aborted = true := by decide +kernel',
  );
}

typedef _Storage = (int, int, int, int);

_Storage _elfStorage(ByteData data) {
  int u16(int at) => data.getUint16(at, .little);
  int u32(int at) => data.getUint32(at, .little);
  int u64(int at) => data.getUint64(at, .little);
  final bss = [for (var i = 0; i < u16(60); i++) u64(40) + i * u16(58)]
      .singleWhere((s) => u32(s + 4) == 8 && u64(s + 8) & 3 == 3);
  final address = u64(bss + 16);
  final load = [for (var i = 0; i < u16(56); i++) u64(32) + i * u16(54)]
      .singleWhere(
        (p) =>
            u32(p) == 1 &&
            u32(p + 4) & 2 != 0 &&
            u64(p + 16) <= address &&
            address < u64(p + 16) + u64(p + 40),
      );
  final base = u64(load + 16);
  return (base + u64(load + 32), address, u64(bss + 32), base + u64(load + 40));
}

_Storage _machStorage(ByteData data, List<String> lines) {
  int u32(int at) => data.getUint32(at, .little);
  int u64(int at) => data.getUint64(at, .little);
  final ranges = <_Storage>[];
  final versions = <List<int>>[];
  var p = 32;
  for (var i = 0; i < u32(16); i++) {
    if (u32(p) == 0x32) {
      versions.add([for (var j = 0; j < 24; j += 4) u32(p + j)]);
    }
    if (u32(p) == 0x19 && u32(p + 60) & 2 != 0) {
      final base = u64(p + 24);
      for (var j = 0; j < u32(p + 64); j++) {
        final s = p + 72 + j * 80;
        if (u32(s + 64) & 255 == 1) {
          ranges.add((
            base + u64(p + 48),
            u64(s + 32),
            u64(s + 40),
            base + u64(p + 32),
          ));
        }
      }
    }
    p += u32(p + 4);
  }
  // mach-o/loader.h defines six words for a build version without tools.
  lines.add(
    'example : ($versions : List (List Nat)) = '
    '[[0x32, 24, 1, 0x000b0000, 0x001b0300, 0]] := by decide +kernel',
  );
  return ranges.single;
}
