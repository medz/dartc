import 'dart:math';

import 'package:dartc_compiler/heap.dart';
import 'package:test/test.dart';

import 'simulated.dart';

late SimulatedMachine _machine;

void main() {
  setUp(() => _machine = startHeap());

  test('young collections trace changed old objects and defer old garbage', () {
    final parent = _machine.create(1), discarded = _machine.create(0);
    _machine.frames.add([parent, discarded]);
    collect();
    _machine.frames.last[1] = 0;
    _machine.watchedAddress = parent + 8;
    collectYoung();
    expect(_machine.watchedReads, 0);
    final child = _machine.create(1), leaf = _machine.create(0);
    _machine.store64(child + 8, leaf);
    _machine.storeReference(parent, 8, child);
    collectYoung();
    expect(_machine.watchedReads, 1);
    expect(_machine.isAllocated(child), isTrue);
    expect(_machine.isAllocated(leaf), isTrue);
    for (final object in [parent, discarded]) {
      expect(_machine.isAllocated(object), isTrue);
    }
    expect(_machine.load64(_machine.load64(parent + 8) + 8), leaf);
    collect();
    expect(_machine.isAllocated(discarded), isFalse);
    expect(_machine.isAllocated(leaf), isTrue);
  });

  test('changed old ephemerons retain new values exactly for live keys', () {
    for (final keepKey in [false, true]) {
      final property = allocate(80), reference = allocate(32);
      _machine
        ..store32(property, classes.length + 1)
        ..store32(reference, classes.length)
        ..frames.add([property, reference]);
      collect();
      final key = _machine.create(0), value = _machine.create(0);
      _machine
        ..storeReference(property, 8, key)
        ..storeReference(property, 16, value)
        ..storeReference(reference, 8, value);
      if (keepKey) _machine.frames.add([key]);
      collectYoung();
      expect(_machine.load64(property + 8), keepKey ? key : 0);
      expect(_machine.load64(property + 16), keepKey ? value : 0);
      expect(_machine.load64(reference + 8), keepKey ? value : 0);
    }
  });

  test(
    'a full trace covers remembered stores when the worklist cannot grow',
    () {
      var chain = 0;
      final owners = <int>[];
      for (var i = 0; i <= 65536 ~/ 8; i++) {
        final node = _machine.create(2);
        _machine.store64(node + 8, chain);
        owners.add(chain = node);
      }
      _machine.frames.add([chain]);
      collect();
      final target = _machine.create(0);
      _machine.available = _machine.mapped;
      for (final owner in owners) {
        _machine.storeReference(owner, 16, owner == chain ? target : 0);
      }
      collectYoung();
      expect(_machine.isAllocated(target), isTrue);
      expect(_machine.isAllocated(owners.first), isTrue);
    },
  );

  test('young collections free only the cells that allocation took', () {
    // What is kept is a chain through the reference at 16, from the frame.
    final random = Random(5), frame = [0], kept = <int>[];
    _machine.frames.add(frame);
    void create() {
      final object = _machine.create(3);
      expect(kept, isNot(contains(object)));
      _machine.store64(object + 8, object);
      if (random.nextInt(3) != 0) return;
      _machine.store64(object + 16, frame[0]);
      frame[0] = object;
      kept.insert(0, object);
    }

    for (var i = 0; i < 20000; i++) {
      create();
    }
    for (var round = 0; round < 60; round++) {
      round % 15 == 0 ? collect() : collectYoung();
      for (final object in kept) {
        expect(_machine.load64(object + 8), object);
      }
      for (var i = random.nextInt(3000); i > 0; i--) {
        create();
      }
      for (var i = random.nextInt(200); i > 0 && kept.length > 1; i--) {
        final at = 1 + random.nextInt(kept.length - 1);
        final next = at + 1 < kept.length ? kept[at + 1] : 0;
        _machine.storeReference(kept[at - 1], 16, next);
        kept.removeAt(at);
      }
    }
  });

  for (final always in [false, true]) {
    test('random graphs, collecting always: $always', () {
      final random = Random(11);
      for (var round = 0; round < 6; round++) {
        _machine = startHeap(collectsAlways: always);
        _Graph().run(random, always ? 400 : 4000);
      }
    });
  }
}

typedef _Cell = ({int class_, Map<int, int> fields, int mark});

/// The reference graph expected after each generated mutation.
final class _Graph() {
  final model = <int, _Cell>{};

  List<int> roots() => [
    for (final frame in _machine.frames) ...frame,
    for (var i = 0; i < SimulatedMachine.globalCount; i++) _machine.global(i),
  ];

  Set<int> reachable() {
    final seen = <int>{}, pending = roots();
    while (pending.isNotEmpty) {
      final object = pending.removeLast();
      if (object == 0 || !seen.add(object)) continue;
      pending.addAll(model[object]!.fields.values);
    }
    return seen;
  }

  void check() {
    final alive = reachable();
    model.removeWhere((object, _) => !alive.contains(object));
    model.forEach((object, expected) {
      expect(_machine.load32(object), expected.class_);
      expect(_machine.isAllocated(object), isTrue);
      expected.fields.forEach((offset, target) {
        expect(_machine.load64(object + offset), target);
      });
      // Words that are not references keep numbers that look like anything.
      if (expected.class_ == 3) {
        expect(_machine.load64(object + 8), expected.mark);
      }
    });
  }

  void run(Random random, int steps) {
    var marks = 0;
    int any(List<int> from) => from[random.nextInt(from.length)];
    for (var step = 0; step < steps; step++) {
      final alive = [0, ...reachable()];
      final action = random.nextInt(8);
      switch (action) {
        case 0 when _machine.frames.length < 20:
          if (random.nextInt(4) == 0) {
            _machine.calledFromC.add(_machine.frames.length);
          }
          _machine.frames.add([
            for (var i = any(SimulatedMachine.frameSizes); i > 0; i--)
              any(alive),
          ]);
        case 1 when _machine.frames.isNotEmpty && random.nextInt(3) == 0:
          _machine.frames.removeLast();
          _machine.calledFromC.remove(_machine.frames.length);
        case 2:
          _machine.setGlobal(
            random.nextInt(SimulatedMachine.globalCount),
            any(alive),
          );
        case 3 || 4:
          final object = any(alive);
          final fields = model[object]?.fields;
          if (fields == null || fields.isEmpty) break;
          final offset = any(fields.keys.toList());
          if (action == 3) {
            fields[offset] = any(alive);
            _machine.storeReference(object, offset, fields[offset]!);
          } else {
            final source = any(fields.keys.toList());
            fields[offset] = fields[source]!;
            _machine.store64(object + offset, _machine.load64(object + source));
          }
        case 5 when step % 50 == 0:
          if ((step ~/ 50).isEven) {
            collectYoung();
          } else {
            collect();
          }
          check();
        default:
          // What the new object will refer to must be kept meanwhile.
          final class_ = random.nextInt(classes.length);
          final object = _machine.create(class_);
          check();
          expect(model.containsKey(object), isFalse);
          marks = object ^ step;
          model[object] = (
            class_: class_,
            fields: {for (final offset in classes[class_]) offset: 0},
            mark: marks,
          );
          if (class_ == 3) _machine.store64(object + 8, marks);
          _machine.setGlobal(
            random.nextInt(SimulatedMachine.globalCount),
            object,
          );
      }
    }
    collect();
    check();
  }
}
