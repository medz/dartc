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
            namesFunctions: false,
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
          final data = ByteData.sublistView(
            (result as SsaCommandImage).image.bytes,
          );
          final (lower, start, bytes, end) = target == Target.macosArm64
              ? _machStorage(data)
              : _elfStorage(data);
          final claim = 'runs.storage $always $empty $lower $start';
          void check(int length, int stop, bool expected) => lines.add(
            'example : $claim $length $stop $metadata = $expected := by decide +kernel',
          );
          check(bytes, end, true);
          check(bytes, start + bytes - 1, false);
          if (!empty && !always) check(96, end, false);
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
    final m = _HeapTrace(unit, linux, frames: frames);
    for (final n in [1, 16381, 16382]) {
      m.allocate(3, n);
      final limit = m._relative(youngLimit), prior = m._state(youngGrant);
      m.call(collectGarbage, []);
      final cursor = m._relative(youngCursor), fresh = m._relative(youngFresh);
      final stop = m._relative(youngLimit), grant = m._state(youngGrant);
      void check(List<int> roots, int next, bool expected) => lines.add(
        'example : collection.reissue $roots 0 $limit $prior $cursor $fresh $stop $next = $expected := by decide +kernel',
      );
      check([], grant, true);
      check([0], grant, false);
      check([], prior, false);
    }
  }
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

_Storage _machStorage(ByteData data) {
  int u32(int at) => data.getUint32(at, .little);
  int u64(int at) => data.getUint64(at, .little);
  final ranges = <_Storage>[];
  var p = 32;
  for (var i = 0; i < u32(16); i++) {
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
  return ranges.single;
}
