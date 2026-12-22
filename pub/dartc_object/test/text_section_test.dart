import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

void main() {
  test('a loop stays within one line of code', _loops);
  test('frame maps count from an anchor that keeps its place', _anchored);

  test(
    'an ELF exit hook survives the addition of process entry code',
    _exitHook,
  );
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

void _exitHook() {
  Fragment body(String name) => Fragment(name, Uint8List(4), []);
  final text = TextSection.assemble([body('stop')], finalizer: 'stop');
  final image = TextSection.assemble([body('start')], prefix: text);
  expect(NativeObject(image).forEntry('start').finalizer, 'stop');
  expect(
    () => NativeObject(image, finalizer: 'start'),
    throwsA(isA<ImageError>()),
  );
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

Fragment _body(String name, int bytes, [List<CodeSpan> loops = const []]) =>
    Fragment.assembled(
      name,
      TextSection(Uint8List(bytes), const {}, const []),
      loops: loops,
    );

const _loop = [(start: 0, end: 40)];

void _anchored() {
  // An entry without a map can come first, or lie in the prefix.
  final at = <int>[];
  final mapped = Fragment.assembled(
    'mapped',
    TextSection(Uint8List(20), const {}, const [], const [Safepoint(4, [])]),
  );
  final entry = _body('entry', 30), anchor = _body('anchor', 40, _loop);
  final behind = TextSection(entry.code, const {'entry': 0}, const []);
  for (final (functions, prefix) in [
    ([entry, anchor, mapped], null),
    ([anchor, mapped], behind),
  ]) {
    final framed = TextSection.assemble(
      functions,
      prefix: prefix,
      frames: (anchor: 'anchor', add: (pc, _, _, _) => at.add(pc)),
    );
    expect(framed.symbols, {'entry': 0, 'anchor': 30, 'mapped': 70});
  }
  expect(at, [44, 44]);
}

void _loops() {
  // The loop fits at 0 to 24 past a line. After 30 bytes it waits for the
  // two functions that reach the next line, at 64.
  final moved = TextSection.assemble([
    _body('first', 30),
    _body('loop', 40, _loop),
    _body('a', 20),
    _body('b', 14),
    _body('last', 1),
  ]);
  expect(moved.symbols, {
    'first': 0,
    'a': 30,
    'b': 50,
    'loop': 64,
    'last': 104,
  });
  expect(moved.alignment, 64);

  // A function keeps its place directly before the one it runs on into.
  Fragment before(String name, String next) => Fragment.assembled(
    name,
    TextSection(
      Uint8List.fromList([...Uint8List(40), 0xe9, 0, 0, 0, 0]),
      const {},
      [Relocation(41, .call32, next)],
    ),
    loops: _loop,
  ).before(next);
  final jump = before('loop', 'next');
  final chained = [
    _body('first', 30),
    jump,
    _body('next', 1),
    _body('last', 34),
  ];
  expect(TextSection.assemble(chained).symbols, {
    'first': 0,
    'last': 30,
    'loop': 64,
    'next': 104,
  });

  // An equal body placed meanwhile does not stand in for the next one.
  final shared = TextSection.assemble(
    [_body('first', 30), jump, _body('next', 1), _body('copy', 1)],
    privateFunctions: const {'next', 'copy'},
  );
  expect(shared.symbols, {'first': 0, 'copy': 30, 'loop': 64, 'next': 104});

  // Nor do two equal bodies that run on into different ones.
  final heads = TextSection.assemble(
    [jump, _body('next', 24), before('other', 'end'), _body('end', 1)],
    privateFunctions: const {'loop', 'other'},
  );
  expect(heads.symbols, {'loop': 0, 'next': 40, 'other': 64, 'end': 104});

  // A function without loops waits to fill a gap instead of opening one.
  final held = TextSection.assemble([
    _body('first', 10),
    _body('filler', 30),
    _body('loop', 40, _loop),
  ]);
  expect(held.symbols, {'first': 0, 'loop': 10, 'filler': 50});

  // With nothing left to fill the gap, padding does.
  final padded = TextSection.assemble([
    _body('first', 30),
    _body('loop', 40, _loop),
  ]);
  expect(padded.symbols, {'first': 0, 'loop': 64});
  expect(padded.bytes.sublist(30, 64), everyElement(0xcc));

  // No place keeps all three loops whole, so they stay.
  final apart = TextSection.assemble([
    _body('first', 30),
    _body('loops', 120, [
      ..._loop,
      (start: 40, end: 80),
      (start: 80, end: 120),
    ]),
  ]);
  expect(apart.symbols, {'first': 0, 'loops': 30});
}
