part of 'formal.dart';

/// Derive the expected argument and field from the source. Read the actual
/// operand after lowering and the set used to filter live call roots.
Future<int> _referenceArguments(List<String> lines) async {
  final expected = {
    ('compare', 'Offset.apply'): (0, 2),
    ('torn', 'Square.area'): (0, 1),
    ('torn', 'Rect.area'): (0, 1),
    ('sum', 'sum'): (1, 1),
    ('kinds', 'sum'): (0, 2),
  };
  var checked = 0;
  String name(Declaration d) => d.name.split('<').first;
  for (final path in ['contexts', 'objects']) {
    final functions = await _userMir('test/collection/$path.dart');
    final placed = placeInstances(functions);
    for (final f in functions.values) {
      late final code = placed[f.declaration]!.lower();
      late final words = code.indexDefinitions();
      late final tracked = Allocation(code).references
          .map((v) => v.index)
          .toList();
      final source = f.indexDefinitions();
      for (final MapEntry(key: id, value: op) in source.entries) {
        if (op is! StaticCall) continue;
        final pair = (name(f.declaration), name(op.target));
        if (expected[pair] case (final field, final count)) {
          expected[pair] = (field, count - 1);
          final read = source[op.arguments.first] as ReadField;
          final call = words[id] as CallDirect;
          if (call.target != op.target) throw StateError('Changed call $pair');
          final value = call.arguments.first;
          final offset = switch (words[value]) {
            LoadReference(:final offset) => offset,
            _ => 0,
          };
          final input = '$field ${read.field} ${read.reference}';
          final ref = functions[op.target]!.signature.references.contains(0);
          final mir = op.signature.references.contains(0);
          final lir = call.signature.references.contains(0);
          void check(
            int at,
            bool supplied,
            List<int> roots,
            bool ok,
          ) => lines.add(
            'example : collection.referenceCall $input $at $ref $mir $supplied '
            '${value.index} $roots = $ok := by decide +kernel',
          );
          check(offset, lir, tracked, true);
          check(offset + 8, lir, tracked, false);
          check(offset, false, tracked, false);
          check(offset, lir, [...tracked]..remove(value.index), false);
          checked++;
        }
      }
    }
  }
  if (expected.values.any((v) => v.$2 != 0)) {
    throw StateError('Missing or extra field arguments: $expected');
  }
  return checked;
}

/// The holding block has a single return. Walk its uses backwards. The
/// scalar lookalike and the other argument of the earlier call are not roots.
List<int> _liveInputs(LirFunction fn) {
  final block = fn.blocks.singleWhere(
    (b) => b.definitions.any((d) => d.$2 is CallDirect),
  );
  final used = {(block.end as Return).value};
  late Set<ValueId> live;
  for (final (id, op) in block.definitions.reversed) {
    if (!used.remove(id) && (op is LoadWord || op is LoadReference)) continue;
    if (op case CallDirect(collects: true)) live = {...used};
    used.addAll(operandsOf(op));
  }
  if (fn.parameters.any(live.contains)) {
    throw StateError('Unexpected live parameter');
  }
  return [
    for (final (id, op) in block.definitions)
      if (op case LoadReference(:final offset) when live.contains(id)) offset,
  ];
}

/// Follow the actual memory instructions up to the call. No allocator
/// locations, spill indices or safepoints are inputs to this decoder.
/// Register numbers are physical. Stack distances are measured below FP.
final class _FrameImage {
  final registers = <int, int>{};
  final spills = <int, int>{};
  final saves = <int, int>{};
  late final int bytes;

  void store(int reg, int distance) {
    if (distance <= 0 || distance > bytes || distance % 8 != 0) {
      throw StateError('Store outside frame at -$distance');
    }
    if (registers[reg] case final source?) {
      spills[distance] = source;
    } else {
      saves[reg] = distance;
    }
  }

  /// The saved pair with writeback establishes SP. The frame record and
  /// FP must agree on where the two incoming link words live.
  new arm(ByteData code, int start, int end, {required bool caller}) {
    int word(int pc) => code.getUint32(pc, .little);
    final pair = word(start), record = word(start + 4), fp = word(start + 8);
    bytes = (fp >> 10) & 4095;
    if (pair & 0xffc003e0 != 0xa98003e0 ||
        ((pair >> 15) & 127).toSigned(7) * 8 != -bytes - 16 ||
        record != 0xa9007bfd | (bytes ~/ 8 << 15) ||
        fp != 0x910003fd | (bytes << 10)) {
      throw StateError('Unknown ARM64 frame');
    }
    store(pair & 31, bytes);
    store((pair >> 10) & 31, bytes - 8);
    for (var pc = start + 12; pc < end; pc += 4) {
      final insn = word(pc);
      final op = insn & 0xffc00000, base = (insn >> 5) & 31;
      final r = insn & 31, s = (insn >> 10) & 31;
      final offset = ((insn >> 15) & 127).toSigned(7) * 8;
      final single = ((insn >> 10) & 4095) * 8;
      if (base == 31 && op == 0xa9000000) {
        store(r, bytes - offset);
        store(s, bytes - offset - 8);
      } else if (base == 31 && op == 0xf9000000) {
        store(r, bytes - single);
      } else if (!caller) {
        break;
      } else if (insn & ~31 == 0xb9400000) {
        registers[r] = 0;
      } else if (base == 0 && op == 0xa9400000 && offset > 0) {
        registers[r] = offset;
        registers[s] = offset + 8;
      } else if (base == 0 && op == 0xf9400000 && single > 0) {
        registers[r] = single;
      } else if (insn & 0xff00001f != 0xb4000000 && insn != 0xaa0103e0) {
        throw StateError('Unexpected ARM64 prefix at $pc');
      }
    }
  }

  /// System V uses rdi for the first argument. MOV's ModRM displacement
  /// can change width both on a load and on the following spill.
  new x64(ByteData code, int start, int end, {required bool caller}) {
    int byte(int pc) => code.getUint8(pc);
    int word(int pc) => code.getInt32(pc, .little);
    final prefix = _xFrame(code, start);
    bytes = prefix.size;
    for (final (i, reg) in prefix.pushes.indexed) {
      store(reg, 8 * (i + 1));
    }
    var pc = prefix.end;
    while (pc < end) {
      final rex = byte(pc), op = byte(pc + 1), mod = byte(pc + 2);
      if (rex == 0x48 && op == 0x85 && mod == 0xff) {
        pc += 3;
        if (byte(pc) == 0x74) {
          pc += 2;
        } else if (code.getUint16(pc, .little) == 0x840f) {
          pc += 6;
        } else {
          throw StateError('Expected JE');
        }
        continue;
      }
      if (rex == 0x48 && op == 0x89 && mod == 0xf7 && caller) {
        pc += 3;
        continue;
      }
      // Only the tag at [rdi] is a 32-bit load. Fields are full words.
      if (caller && (rex == 0x8b || rex == 0x44 && op == 0x8b)) {
        final high = rex == 0x44;
        final operand = high ? mod : op;
        if (operand & 0xc7 != 7) throw StateError('Expected a tag load');
        registers[((operand >> 3) & 7) + (high ? 8 : 0)] = 0;
        pc += high ? 3 : 2;
        continue;
      }
      if (!caller && (op != 0x89 || mod >> 6 == 3)) break;
      final reg = (rex & 4) * 2 + ((mod >> 3) & 7);
      final base = mod & 7;
      final (disp, size) = switch (mod >> 6) {
        0 => (0, 0),
        1 => (code.getInt8(pc + 3), 1),
        2 => (word(pc + 3), 4),
        _ => throw StateError('Expected a memory operand'),
      };
      if (rex != 0x48 && rex != 0x4c) throw StateError('Unexpected REX');
      if (op == 0x89 && base == 5) {
        store(reg, -disp);
      } else if (op == 0x8b && base == 7 && disp > 0 && caller) {
        registers[reg] = disp;
      } else {
        throw StateError('Unexpected x64 prefix at $pc');
      }
      pc += 3 + size;
    }
  }
}

typedef _StackEvidence = ({
  List<int> inputs,
  Map<int, int> locations,
  List<int> callee,
  List<int> caller,
});

_StackEvidence _machineRoots(int unit, TextSection section, LirFunction fn) {
  final code = ByteData.sublistView(section.bytes);
  final arm64 = unit == 4;
  int call(Declaration d) {
    final site = section.relocations.singleWhere(
      (r) => r.kind.isCall && r.symbol == d.name,
    );
    final pc = site.offset - (arm64 ? 0 : 1);
    if (arm64
        ? code.getUint32(pc, .little) >> 26 != 0x25
        : code.getUint8(pc) != 0xe8) {
      throw StateError('Expected a call to ${d.name}');
    }
    return pc;
  }

  final first = call(rememberStore), allocation = call(allocateObject);
  final collection = call(collectGarbage);
  final inner = section.symbols.values
      .where((pc) => pc <= collection)
      .reduce(max);
  final outer = section.symbols[fn.declaration.name]!;
  final decode = arm64 ? _FrameImage.arm : _FrameImage.x64;
  final saves = decode(code, inner, collection, caller: false);
  final holding = decode(code, outer, first, caller: true);
  // No live register can change between the two calls. Only their
  // argument registers are written on this path.
  final setup = section.bytes.sublist(first + (arm64 ? 4 : 5), allocation);
  final expected = arm64
      ? [0x20, 0, 0x80, 0xd2, 1, 4, 0x80, 0xd2]
      : [0xbf, 1, 0, 0, 0, 0xbe, 32, 0, 0, 0];
  if (setup.length != expected.length ||
      setup.indexed.any((e) => e.$2 != expected[e.$1])) {
    throw StateError('Unexpected allocation arguments');
  }
  final bank = arm64 ? [19, 20, 21, 22, 23, 24, 25, 26, 27] : [3, 12, 13, 14];
  List<int> saved(_FrameImage frame) => [
    for (final r in bank) frame.saves[r] ?? 0,
  ];
  return (
    inputs: _liveInputs(fn),
    locations: {
      for (final r in bank) ?holding.registers[r]: 4096 - saves.saves[r]!,
      for (final MapEntry(:key, :value) in holding.spills.entries)
        value: 8192 - key,
    },
    callee: saved(saves),
    caller: saved(holding),
  );
}

/// Decode the frame prefix from the machine bytes. Each push is a
/// store one word below the previous SP, including when locals are empty.
({int size, int end, List<int> pushes}) _xFrame(ByteData code, int start) {
  if (code.getUint32(start, .little) != 0xe5894855) {
    throw StateError('Expected push rbp and mov rbp,rsp');
  }
  final pushes = <int>[];
  var pc = start + 4;
  int byte(int i) => code.getUint8(pc + i);
  while (pc < code.lengthInBytes) {
    final high = byte(0) == 0x41 ? 1 : 0;
    final op = byte(high);
    if (op < 0x50 || op > 0x57) break;
    pushes.add((op & 7) + 8 * high);
    pc += high + 1;
  }
  var size = 8 * pushes.length;
  while (pc + 3 < code.lengthInBytes &&
      byte(0) == 0x48 &&
      (byte(1) == 0x83 || byte(1) == 0x81) &&
      byte(2) == 0xec) {
    final short = byte(1) == 0x83;
    final delta = short ? code.getInt8(pc + 3) : code.getInt32(pc + 3, .little);
    if (delta <= 0 || delta > 4096) {
      throw StateError('Invalid frame adjustment');
    }
    size += delta;
    pc += short ? 4 : 7;
    if (pc + 4 <= code.lengthInBytes &&
        code.getUint32(pc, .little) == 0x24048948) {
      pc += 4;
    }
  }
  if (size % 16 != 0) throw StateError('Misaligned frame');
  return (size: size, end: pc, pushes: pushes);
}
