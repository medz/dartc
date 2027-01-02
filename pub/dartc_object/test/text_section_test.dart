import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';
import 'package:test/test.dart';

void main() {
  test('a loop stays within one line of code', _loops);
  test('a gap before a loop takes what fits, or padding', _gaps);
  test('frame maps count from an anchor that keeps its place', _anchored);

  test('an address that ARM64 code cannot reach is an error of the image', () {
    final words = ByteData(4)..setUint32(0, 0x94000000, .little);
    final isImageError = throwsA(isA<ImageError>());
    expect(() => bindArm64Branch(words, 0, 1 << 27, 'far'), isImageError);
    expect(() => arm64PageField(0, 1 << 32, 'far'), isImageError);
  });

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
        safepoints: const [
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

  test('functions that differ only in equal callees share a body', _callees);
}

Fragment _body(String name, int bytes, [List<CodeSpan> loops = const []]) =>
    Fragment.assembled(
      name,
      TextSection(Uint8List(bytes), const {}, const []),
      loops: loops,
    );

void _callees() {
  Fragment calling(String name, String callee, [int code = 0]) => Fragment(
    name,
    Uint8List.fromList([code, 0, 0, 0x94]),
    [CallSite(0, callee)],
  );
  // Each of the first two calls the other's caller, so neither comes first.
  final functions = [
    calling('even', 'odd'),
    calling('odd', 'even'),
    calling('a', 'even'),
    calling('b', 'other'),
    calling('other', 'outside'),
    calling('c', 'even', 1),
  ];
  final text = TextSection.assemble(
    functions,
    privateFunctions: {for (final f in functions) f.symbol},
  );
  expect(text.symbols, {
    'even': 0,
    'odd': 0,
    'a': 0,
    'b': 4,
    'other': 8,
    'c': 12,
  });
}

const _loop = [(0, 40)];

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

void _gaps() {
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

  // One that ends nearer to where the loop fits leaves less to pad.
  final nearer = TextSection.assemble([
    _body('first', 30),
    _body('far', 60),
    _body('near', 32),
    _body('loop', 40, _loop),
  ]);
  expect(nearer.symbols, {'first': 0, 'near': 30, 'loop': 64, 'far': 104});

  // Both loops fit at 64. The longer one goes there, so that both need less.
  final picked = TextSection.assemble([
    _body('first', 50),
    _body('short', 40, _loop),
    _body('long', 60, const [(0, 60)]),
    _body('filler', 14),
  ]);
  expect(picked.symbols, {'first': 0, 'filler': 50, 'long': 64, 'short': 128});

  // Functions that wait for the same offsets keep their order.
  final alike = TextSection.assemble([
    _body('first', 30),
    for (var i = 0; i < 4; i++) _body('loop$i', 64, _loop),
    _body('filler', 34),
  ]);
  expect(alike.symbols, {
    'first': 0,
    'filler': 30,
    for (var i = 0; i < 4; i++) 'loop$i': 64 + 64 * i,
  });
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

  // No place keeps all three loops whole, so they stay.
  final apart = TextSection.assemble([
    _body('first', 30),
    _body('loops', 120, [..._loop, (40, 80), (80, 120)]),
  ]);
  expect(apart.symbols, {'first': 0, 'loops': 30});
}
