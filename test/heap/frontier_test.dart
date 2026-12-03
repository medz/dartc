import 'package:dartc_compiler/heap.dart';
import 'package:dartc_compiler/src/heap/collector.dart' show releaseHeap;
import 'package:test/test.dart';

import 'simulated.dart';

void main() {
  test('sweeping leaves virgin cells untouched and available', () {
    final host = startHeap();
    final anchor = host.create(1), virgin = anchor + 4096;
    host.setGlobal(0, anchor);
    final mappings = host.mappings;

    collect();
    final child = host.create(1);
    expect(host.load64(virgin + 8), 0);
    expect(host.mappings, mappings);

    host.storeReference(anchor, 8, child);
    collectYoung();
    expect(host.isAllocated(child), isTrue);
    collect();
    expect(host.isAllocated(child), isTrue);
    expect(host.load64(virgin + 8), 0);
  });

  test('marking past the worklist visits the current block cursor', () {
    final host = startHeap();
    host.setGlobal(0, host.create(1));
    collect();

    final spill = host.create(1), child = host.create(0);
    host.store64(spill + 8, child);
    const length = 65536 ~/ 8 + 1;
    final array = allocate(24 + length * 8);
    host.store32(array, arrayClass);
    host.store64(array + 16, length);
    host.setGlobal(1, array);
    for (var i = 0; i < length - 1; i++) {
      host.store64(array + 24 + i * 8, host.create(0));
    }
    host.store64(array + 24 + (length - 1) * 8, spill);

    host.available = host.mapped;
    collect();
    expect(host.isAllocated(child), isTrue);
  });

  test('isolate release unmaps both available and pending blocks', () {
    final host = startHeap(), before = host.mapped;
    host.setGlobal(0, host.create(1));
    host.setGlobal(1, host.create(2));
    host.setGlobal(2, allocate(65536));
    collect();
    host.create(1);
    releaseHeap();
    expect(host.mapped, before);
    expect(heap, 0);
  });
}
