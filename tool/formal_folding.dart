part of 'formal.dart';

/// Keep each emitted function separate until the section assembler runs.
/// Its inputs, not the section's symbols, supply the bodies and call edges.
Future<int> _foldedBodies(List<String> lines) async {
  final lib = await _userMir('bench/programs/sieve.dart');
  final main = lib.keys.singleWhere((d) => d.name == 'main');
  if (!lib[main]!.callees.contains(consoleLine)) {
    throw StateError('Missing console output.');
  }
  final tags = <int>{};
  for (final body in lib.values) {
    for (final block in body.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is! NewByteList) continue;
        tags.add(op.classTag);
        _privateBytes(lines, body, id, op.classTag);
      }
    }
  }
  if (tags.length != 1) throw StateError('Private byte layouts differ.');
  final inline = LeafInliner(lib);
  final bodies = [
    for (final body in lib.values)
      inline.inline(body, maxValues: arm.maxValues ~/ 2).optimize(),
  ];
  final inputs = CallInputs(_byDeclaration(bodies), [main]);
  final functions = [
    for (final body in bodies)
      body.lower(inputs: inputs, needsClassTags: false, literal: (s) => s),
  ];
  for (final f in functions) {
    verifyLir(f, {
      for (final body in bodies) body.declaration: body.parameters.length,
      allocateBytes: 2,
      commandError: 1,
      consoleLine: 1,
      decimalText: 2,
    });
  }
  var checked = 0;
  for (final target in Target.values) {
    String symbol(Declaration d) => d.name;
    final fragments = [
      for (final f in functions)
        if (target == .linuxX64)
          compileFunction(f, f.declaration.name, symbol)
        else
          arm.compileFunction(
            f,
            f.declaration.name,
            symbol,
            pageStarts: target == .macosArm64 ? const {heapState} : const {},
          ),
    ];
    const names = {'listSieve', 'byteSieve'};
    final text = TextSection.assemble(fragments, privateFunctions: names);
    if (text.symbols['listSieve'] == null ||
        text.symbols['listSieve'] != text.symbols['byteSieve']) {
      throw StateError('Missing shared body for ${target.name}.');
    }
    _foldObservation(lines, fragments, names, text);
    _sharedCalls(lines, text, names);
    checked++;
  }
  _distinctBodies(lines);
  return checked;
}

void _sharedCalls(List<String> lines, TextSection text, Set<String> names) {
  final addresses = {...text.symbols};
  for (final r in text.relocations) {
    addresses.putIfAbsent(r.symbol, () => 0x4000 + 16 * addresses.length);
  }
  final bytes = _relocatedText(text, addresses);
  final words = ByteData.sublistView(bytes);
  final entry = addresses[names.first]!;
  for (final name in names) {
    final call = text.relocations.singleWhere((r) => r.symbol == name);
    final at = call.offset;
    final decoded = switch (call.kind) {
      .call26 => 'encoding.arm $at 0x94000000 ${words.getUint32(at, .little)}',
      .call32 => 'encoding.x86 ${at - 1} 0xe8 ${bytes.sublist(at - 1, at + 4)}',
      _ => throw StateError('Expected a direct call to $name.'),
    };
    lines.add(
      'example : encoding.branch ($decoded) $entry ${addresses[name]} = true := by decide +kernel',
    );
  }
}

void _privateBytes(List<String> lines, MirFunction f, ValueId id, int tag) {
  final blocks = _leanBlocks(f, (op) {
    final code = switch (op) {
      ReadByte() => 1,
      WriteByte() => 2,
      NewByteList(:final classTag) => classTag + 3,
      _ => 0,
    };
    return '(.other $code ${_values(mirInputs(op))})';
  });
  lines.add(
    'example : byteStorage.privateBase $blocks ${id.index} $tag = true := by decide +kernel',
  );
}

void _foldObservation(
  List<String> lines,
  List<Fragment> input,
  Set<String> names,
  TextSection output, {
  bool valid = true,
}) {
  String body(Uint8List bytes, List<Relocation> refs, List<Safepoint> maps) {
    final links = [
      for (final r in refs)
        '⟨${r.offset}, "${r.kind.name}", ${jsonEncode(r.symbol)}, ${r.addend}⟩',
    ];
    final points = [
      for (final p in maps)
        '⟨${p.offset}, ${p.slots}, ${p.registers}, [${[for (final k in p.saved.keys.toList()..sort()) '($k, ${p.saved[k]})'].join(', ')}]⟩',
    ];
    return '⟨$bytes, [${links.join(', ')}], [${points.join(', ')}]⟩';
  }

  final definitions = [
    for (final f in input)
      '⟨${jsonEncode(f.symbol)}, ${names.contains(f.symbol)}, '
          '${body(f.code, f.relocations, f.safepoints)}, ${output.symbols[f.symbol]!}⟩',
  ];
  final image = body(output.bytes, output.relocations, output.safepoints);
  lines.add(
    'example : folding.accepts [${definitions.join(', ')}] $image = $valid := by decide +kernel',
  );
}

/// Exact code equality alone would accept every pair except the last one.
/// Replay the incorrectly shared image against each new pair as well.
void _distinctBodies(List<String> lines) {
  Fragment sample(
    String name, {
    int word = 0,
    String callee = 'allocate',
    int site = 0,
    RelocationKind kind = .call26,
    int addend = 0,
    int pc = 4,
    int slot = 24,
    int reg = 1,
    int save = 16,
  }) => Fragment.assembled(
    name,
    TextSection.take(
      Uint8List.fromList([0, 0, 0, 148, word, 0, 0, 0]),
      {name: 0},
      [Relocation(site, kind, callee, addend)],
      [
        Safepoint(pc, [slot], registers: [reg], saved: {2: save}),
      ],
    ),
  );

  final a = sample('a'), b = sample('b');
  const names = {'a', 'b'};
  TextSection assemble(List<Fragment> pieces, Set<String> local) =>
      TextSection.assemble(pieces, privateFunctions: local);
  final shared = assemble([a, b], names);
  for (final next in [
    sample('b', callee: 'collect'),
    sample('b', site: 4),
    sample('b', kind: .call32),
    sample('b', addend: 4),
    sample('b', pc: 8),
    sample('b', slot: 32),
    sample('b', reg: 0),
    sample('b', save: 8),
    sample('b', word: 1),
  ]) {
    final input = [a, next];
    _foldObservation(lines, input, names, assemble(input, names));
    _foldObservation(lines, input, names, shared, valid: false);
  }
  for (final (local, caller) in [
    (const {'a'}, sample('use', callee: 'b')),
    (names, sample('use', callee: 'b', kind: .page21)),
    (names, sample('use', callee: 'a', kind: .relative32)),
    (names, sample('use', callee: 'a', addend: 4)),
  ]) {
    final input = [a, b, caller];
    _foldObservation(lines, input, local, assemble(input, local));
    final forced = TextSection.assemble([caller], prefix: shared);
    _foldObservation(lines, input, local, forced, valid: false);
  }
}
