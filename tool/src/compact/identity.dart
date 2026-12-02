import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartc_compiler/lir.dart';

import 'profile.dart';

/// Stable code identities combine the source member and its typed SSA graph.
/// Local linker ordinals, source paths and source-offset numbering do not enter
/// the key. A changed instruction, operand, signature, or control edge does.
final class ProfileLayout(LirModule module, Map<String, String> members) {
  late final List<ProfileFunction> functions;
  late final int blocks;
  this {
    var start = 0;
    functions = [];
    for (final f in module.functions) {
      final shape = _Shape(f, members), stable = _Shape(f, members);
      stable.name(members[f.name] ?? f.name);
      stable.sig(f.signature);
      final member = stable.hash();
      final keys = [
        for (final b in f.blocks) _Shape(f, members, local: true).blockKey(b),
      ];
      functions.add(ProfileFunction(shape.digest(), member, start, keys));
      start += f.blocks.length;
    }
    blocks = start;
  }
}

final class ProfileFunction(
  final String exact,
  final String member,
  final int start,
  final List<String> blocks,
);

final class _Shape(
  final LirFunction f,
  final Map<String, String> members, {
  final bool local = false,
}) {
  final out = BytesBuilder(copy: false);
  late final blocks = {for (final (i, b) in f.blocks.indexed) b: i};
  final slots = <LirValue, int>{}, labels = <String, int>{};
  void number(int n) {
    while ((n & ~127) != 0) {
      out.addByte(128 | (n & 127));
      n = n >>> 7;
    }
    out.addByte(n);
  }

  void signed(int n) => number((n << 1) ^ (n >> 63));
  void name(String text) {
    final b = utf8.encode(text);
    number(b.length);
    out.add(b);
  }

  void sig(LirSignature s) {
    out.addByte(s.result?.index ?? 4);
    number(s.parameters.length);
    for (final t in s.parameters) {
      out.addByte(t.index);
    }
  }

  void symbol(String target, {bool callable = false}) {
    final logical = members[target];
    if (logical != null || callable) {
      out.addByte(1);
      name(logical ?? target);
    } else {
      out.addByte(0);
      number(labels.putIfAbsent(target, () => labels.length));
    }
  }

  final literals = <int, int>{};
  void immediate(int n) {
    if (!local) {
      signed(n);
      return;
    }
    number(
      n == 0
          ? 0
          : n == 1
          ? 1
          : n == -1
          ? 2
          : 3 + literals.putIfAbsent(n, () => literals.length),
    );
  }

  void operand(LirValue value) {
    if (local) {
      out.addByte(value.type!.index);
      number(slots.putIfAbsent(value, () => slots.length));
    } else {
      number(slots[value]!);
    }
  }

  String hash() => String.fromCharCodes(sha256.convert(out.takeBytes()).bytes);

  /// Counts can transfer to a block only within its declaring member and ABI.
  /// First-use numbers retain SSA aliases, types, relocated constants and data
  /// bindings independently of object-layout and global instruction numbering.
  String blockKey(LirBlock b) {
    number(b.parameters.length);
    for (final v in b.parameters) {
      operand(v);
    }
    number(b.instructions.length);
    for (final i in b.instructions) {
      instruction(i);
      if (i.type != null) operand(i);
    }
    final t = b.terminator!;
    out.addByte(switch (t) {
      Jump() => 96,
      Branch() => 97,
      Return(:final value) => value == null ? 98 : 99,
      Throw() => 100,
      Invoke() => 101,
      Unreachable() => 102,
    });
    for (final v in t.inputs) {
      operand(v);
    }
    if (t case Invoke(:final call)) instruction(call);
    for (final e in t.edges) {
      number(e.target.parameters.length);
      number(e.arguments.length);
      for (final v in e.arguments) {
        operand(v);
      }
    }
    return hash();
  }

  void instruction(LirInstruction i) {
    final op = switch (i) {
      ConstInt() => 0,
      ConstFloat() => 1,
      ConstNull() => 2,
      SymbolAddress() => 3,
      StaticObject() => 4,
      FrameAddress() => 5,
      Resume() => 6,
      Packed() => 7,
      PtrAdd() => 8,
      Call() => 9,
      CallIndirect() => 10,
      Alloc() => 11,
      IntBinary(:final op) => 16 + op.index,
      FloatBinary(:final op) => 28 + op.index,
      FloatUnary(:final op) => 32 + op.index,
      Compare(:final relation) => 34 + relation.index,
      Convert(:final op) => 44 + op.index,
      Load(:final width, :final index) =>
        52 + width.index + (index == null ? 0 : 11),
      Store(:final width, :final index) =>
        74 + width.index + (index == null ? 0 : 11),
    };
    out.addByte(op);
    switch (i) {
      case ConstInt(:final value):
        immediate(value);
      case ConstFloat(:final value):
        out.add(
          (ByteData(
            8,
          )..setFloat64(0, value, Endian.little)).buffer.asUint8List(),
        );
      case SymbolAddress(:final symbol) || StaticObject(:final symbol):
        this.symbol(symbol);
      case Packed(:final op, :final offset):
        number(op.index);
        immediate(offset);
      case Call(:final symbol):
        this.symbol(symbol, callable: true);
        sig(i.signature);
      case CallIndirect():
        sig(i.signature);
      case Load(:final offset) || Store(:final offset):
        immediate(offset);
      default:
        break;
    }
    for (final v in i.inputs) {
      operand(v);
    }
  }

  String digest() {
    name(members[f.name] ?? f.name);
    sig(f.signature);
    out.addByte(
      (f.isEntered ? 1 : 0) |
          (f.takesIsolate ? 2 : 0) |
          (f.checksStack ? 4 : 0),
    );
    number(f.blocks.length);
    for (final b in f.blocks) {
      for (final v in [...b.parameters, ...b.instructions]) {
        if (v.type != null) slots[v] = slots.length;
      }
    }
    for (final b in f.blocks) {
      number(b.parameters.length);
      for (final v in b.parameters) {
        out.addByte(v.type.index);
      }
      number(b.instructions.length);
      for (final i in b.instructions) {
        instruction(i);
      }
      final t = b.terminator!;
      out.addByte(switch (t) {
        Jump() => 96,
        Branch() => 97,
        Return(:final value) => value == null ? 98 : 99,
        Throw() => 100,
        Invoke() => 101,
        Unreachable() => 102,
      });
      for (final v in t.inputs) {
        number(slots[v]!);
      }
      if (t case Invoke(:final call)) instruction(call);
      for (final e in t.edges) {
        number(blocks[e.target]!);
        number(e.arguments.length);
        for (final v in e.arguments) {
          number(slots[v]!);
        }
      }
    }
    return hash();
  }
}

/// Exact functions transfer directly. For a changed control-flow graph, only
/// the entry and typed, structurally matching blocks of its own member transfer.
final class PortableProfile._(final Map<String, _Sample> rows) {
  factory capture(ProfileLayout layout, BlockProfile profile) {
    if (profile.visits.length != layout.blocks) {
      throw StateError('Profile has a different block count.');
    }
    final rows = <String, _Sample>{};
    for (final f in layout.functions) {
      final n = f.blocks.length;
      if (profile.visits[f.start] == 0) continue;
      final row = rows.putIfAbsent(
        f.exact,
        () => _Sample(f.member, f.blocks, Uint64List(n)),
      );
      for (var i = 0; i < n; i++) {
        row.visits[i] += profile.visits[f.start + i];
      }
    }
    return PortableProfile._(rows);
  }

  /// Only exact training graphs can prove a region was unexecuted. A changed
  /// graph gets unknown coverage even when its matched blocks receive counts.
  bool knows(ProfileFunction f) => rows.containsKey(f.exact);
  bool hasDifferentLayout(ProfileFunction f) =>
      !knows(f) && members.contains(f.member);
  late final members = {for (final row in rows.values) row.member};

  ({BlockProfile profile, int matchedVisits, int unmatchedVisits}) project(
    ProfileLayout layout,
  ) {
    final exact = <String, List<ProfileFunction>>{},
        members = <String, List<ProfileFunction>>{};
    for (final f in layout.functions) {
      (exact[f.exact] ??= []).add(f);
      (members[f.member] ??= []).add(f);
    }
    final counts = Uint64List(layout.blocks);
    var matched = 0, unmatched = 0;
    for (final e in rows.entries) {
      final row = e.value;
      final same = exact[e.key];
      if (same != null) {
        for (var i = 0; i < row.visits.length; i++) {
          _spread(counts, [for (final f in same) f.start + i], row.visits[i]);
        }
      } else if (members[row.member] case final candidates?) {
        row.project(candidates, counts);
      } else {
        unmatched += row.visits.first;
        continue;
      }
      matched += row.visits.first;
    }
    return (
      profile: BlockProfile(counts),
      matchedVisits: matched,
      unmatchedVisits: unmatched,
    );
  }

  Uint8List encode() {
    final out = BytesBuilder(copy: false)..add(const [68, 67, 80, 2]);
    void n(int v) {
      while (v >= 128) {
        out.addByte(128 | (v & 127));
        v >>= 7;
      }
      out.addByte(v);
    }

    for (final e in rows.entries) {
      final row = e.value;
      out.add(e.key.codeUnits);
      out.add(row.member.codeUnits);
      n(row.visits.length);
      for (final (i, v) in row.visits.indexed) {
        n(v);
        if (i != 0 && v != 0) out.add(row.blocks[i].codeUnits);
      }
    }
    return out.takeBytes();
  }

  factory decode(Uint8List bytes) {
    if (bytes.length < 4 ||
        ByteData.sublistView(bytes).getUint32(0) != 0x44435002) {
      throw const FormatException('Unknown block profile format.');
    }
    var i = 4;
    int read() {
      var v = 0, s = 0;
      while (true) {
        final b = bytes[i++];
        v |= (b & 127) << s;
        if (b < 128) return v;
        s += 7;
      }
    }

    String key() {
      final start = i;
      i += 32;
      return String.fromCharCodes(bytes, start, i);
    }

    final rows = <String, _Sample>{};
    while (i < bytes.length) {
      final exact = key(),
          member = key(),
          size = read(),
          visits = Uint64List(size),
          blocks = List.filled(size, '');
      for (var j = 0; j < size; j++) {
        visits[j] = read();
        if (j != 0 && visits[j] != 0) blocks[j] = key();
      }
      rows[exact] = _Sample(member, blocks, visits);
    }
    return PortableProfile._(rows);
  }
}

void _spread(Uint64List counts, List<int> sites, int visits) {
  if (sites.isEmpty || visits == 0) return;
  final each = visits ~/ sites.length, rest = visits % sites.length;
  for (final (i, slot) in sites.indexed) {
    counts[slot] += each + (i < rest ? 1 : 0);
  }
}

final class _Sample(
  final String member,
  final List<String> blocks,
  final Uint64List visits,
) {
  void project(List<ProfileFunction> candidates, Uint64List counts) {
    final work = <String, int>{};
    for (var i = 1; i < blocks.length; i++) {
      if (visits[i] != 0) {
        work.update(blocks[i], (n) => n + visits[i], ifAbsent: () => visits[i]);
      }
    }
    var best = -1;
    final selected = <ProfileFunction>[];
    for (final candidate in candidates) {
      final score = candidate.blocks
          .skip(1)
          .toSet()
          .fold(0, (s, k) => s + (work[k] ?? 0));
      if (score > best) {
        selected.clear();
        best = score;
      }
      if (score == best) selected.add(candidate);
    }
    _spread(counts, [for (final f in selected) f.start], visits.first);
    final sites = <String, List<int>>{};
    for (final f in selected) {
      for (var i = 1; i < f.blocks.length; i++) {
        final key = f.blocks[i];
        if (work.containsKey(key)) (sites[key] ??= []).add(f.start + i);
      }
    }
    for (final e in sites.entries) {
      _spread(counts, e.value, work[e.key]!);
    }
  }
}
