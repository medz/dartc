part of 'formal.dart';

/// Read the program the OS loads. Here the sole writable zero-fill
/// section belongs to the heap. No linker-side size is used as an oracle.
Future<void> _arrayStorage(
  List<String> lines,
) => _withEntry('test/collection/storage.dart', (units, entry) {
  ObjectPlan make(Target target) =>
      ObjectPlan(units, target: target, entry: entry, cExports: const []);
  for (final target in Target.values) {
    for (final always in [false, true]) {
      final result = make(target).command(
        identifier: 'arrays',
        namesFunctions: false,
        collectsAlways: always,
      );
      if (result case SsaCommandFallback(:final reason)) {
        throw StateError('$target always=$always: $reason');
      }
      final data = ByteData.sublistView(
        (result as SsaCommandImage).image.bytes,
      );
      final (lower, start, bytes, end) = target == Target.macosArm64
          ? _machStorage(data)
          : _elfStorage(data);
      void check(int length, int stop, bool expected) => lines.add(
        'example : runs.storage $always $lower $start $length $stop = $expected := by decide +kernel',
      );
      check(bytes, end, true);
      check(bytes, start + bytes - 1, false);
      if (!always) check(96, end, false);
    }
  }
});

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
