import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

void main() {
  test('a loop stays within one line of code', _loops);

  test(
    'distinct placed bodies survive assembly without counting guards',
    _placed,
  );

  test('only adjacent direct tail transfers can fall through', () {
    for (final arm in [true, false]) {
      Fragment body(bool link, [int delta = 0]) {
        final bytes = Uint8List.fromList(
          arm
              ? [31, 32, 3, 213, 0, 0, 0, link ? 0x94 : 0x14]
              : [0x90, link ? 0xe8 : 0xe9, 0, 0, 0, 0],
        );
        return Fragment.assembled(
          'start',
          TextSection(bytes, const {}, [
            Relocation(bytes.length - 4, arm ? .call26 : .call32, 'f', delta),
          ]),
        );
      }

      final tail = body(false).before('f');
      expect(tail.code.length, arm ? 4 : 1);
      expect(tail.relocations, isEmpty);
      for (final f in [body(true), body(false, 4)]) {
        expect(f.before('f'), same(f));
      }
      expect(body(false).before('g').relocations, hasLength(1));
    }
  });

  test('only private direct calls share a body after a prefix', () {
    final prefix = TextSection(
      Uint8List.fromList([0, 0, 0, 0x90, 0, 0, 0, 0x91]),
      const {'entry': 0},
      [
        Relocation(0, .page21, 'handle'),
        Relocation(4, .pageOffset12, 'handle'),
      ],
    );
    final code = Uint8List.fromList([0, 0, 0, 0x94, 0xc0, 3, 0x5f, 0xd6]);
    final functions = ['a', 'handle', 'public', 'b'].map(
      (name) => Fragment(
        name,
        code,
        const [CallSite(0, 'f')],
        const [],
        const [
          Safepoint(4, [16]),
        ],
      ),
    );
    final text = TextSection.assemble(
      functions,
      prefix: prefix,
      privateFunctions: const {'a', 'b', 'handle'},
    );
    expect(text.symbols, {
      'entry': 0,
      'a': 8,
      'handle': 16,
      'public': 24,
      'b': 8,
    });
    expect(text.bytes.length, 32);
    expect(text.relocations.map((r) => r.offset), [0, 4, 8, 16, 24]);
    expect(text.safepoints.map((p) => p.offset), [12, 20, 28]);
  });
}

void _placed() {
  final code = Uint8List.fromList([0x90, 0x90, 0x90, 0x90]);
  InlineSite site(int pc, {bool guard = false}) =>
      (pc: pc, bytes: code.sublist(pc, pc + 1), replacesCall: !guard);
  final prefix = TextSection.take(
    code,
    const {'a': 0, 'b': 2},
    [],
    [],
    {
      ('a', 'leaf'): site(0),
      ('a', 'reserve'): site(1, guard: true),
      ('b', 'leaf'): site(2),
      ('b', 'shared'): site(3),
    },
  );
  expect(prefix.inlineOnly, {'leaf', 'shared'});
  final text = TextSection.assemble([
    Fragment('shared', code, []),
  ], prefix: prefix);
  expect(text.inlineOnly, {'leaf'});
}

void _loops() {
  Fragment body(String name, int bytes, [List<CodeSpan> loops = const []]) =>
      Fragment.assembled(
        name,
        TextSection(Uint8List(bytes), const {}, const []),
        loops: loops,
      );
  const loop = [(start: 0, end: 40)];
  // The loop fits at 0 to 24 past a line. After 30 bytes it waits for the
  // two functions that reach the next line, at 64.
  final moved = TextSection.assemble([
    body('first', 30),
    body('loop', 40, loop),
    body('a', 20),
    body('b', 14),
    body('last', 1),
  ]);
  expect(moved.symbols, {
    'first': 0,
    'a': 30,
    'b': 50,
    'loop': 64,
    'last': 104,
  });
  expect(moved.alignment, 64);

  // With nothing left to fill the gap, padding does.
  final padded = TextSection.assemble([
    body('first', 30),
    body('loop', 40, loop),
  ]);
  expect(padded.symbols, {'first': 0, 'loop': 64});
  expect(padded.bytes.sublist(30, 64), everyElement(0xcc));

  // No place keeps all three loops whole, so they stay.
  final apart = TextSection.assemble([
    body('first', 30),
    body('loops', 120, [...loop, (start: 40, end: 80), (start: 80, end: 120)]),
  ]);
  expect(apart.symbols, {'first': 0, 'loops': 30});
}
