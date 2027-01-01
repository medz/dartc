/// The code and data of a program in sections, with symbols and relocations.
library;

import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';

import 'bytes.dart';
import 'macho_symbols.dart';

export 'bytes.dart' show ByteImage;

part 'src/frames.dart';
part 'src/input_writer.dart';
part 'src/inputs.dart';
part 'src/macho.dart';
part 'src/native.dart';
part 'src/pack.dart';
part 'src/packed_code.dart';
part 'src/placement.dart';

/// A `b` or `bl` at an offset in a fragment, awaiting the address of a function.
extension type const CallSite._(({int offset, String symbol}) _site) {
  const new(int offset, String symbol)
    : this._((offset: offset, symbol: symbol));

  int get offset => _site.offset;
  String get symbol => _site.symbol;
}

/// An ADRP that takes the page of a symbol, and the instructions that add
/// its low twelve bits: the ADD after it, or the loads and stores through the
/// page, which add them to their offsets.
extension type const AddressSite._(
  ({int offset, String symbol, List<int> lows}) _site,
) {
  new(int offset, String symbol, [List<int>? lows])
    : this._((offset: offset, symbol: symbol, lows: lows ?? [offset + 4]));

  int get offset => _site.offset;
  String get symbol => _site.symbol;
  List<int> get lows => _site.lows;
}

/// A call that returns to `offset` and what a stack trace tells of it, which
/// only the one that writes its table reads. If that is noted for a file, equal
/// code is shared and has the lines of each, first those of what it is from.
typedef CallLine = ({int offset, Object line, bool isNoted});

/// Fragments that [Fragment.packAll] put together, and each line of their calls.
typedef PackedCode = ({Uint8List bytes, List<Object> lines});

/// A line as something that others have too, and a number.
typedef PackedLine = (Object shared, int number);

/// The machine code of one function, with calls of others by their symbols.
final class Fragment._(
  final String symbol,
  final Uint8List code,
  final List<Relocation> relocations,
  Iterable<Safepoint> safepoints, {
  final List<CodeSpan> loops = const [],
  final FrameExit? exit,
  final List<CodeFrame> frames = const [],
  final List<CallLine> lines = const [],
  final bool _continues = false,
}) {
  new(
    String symbol,
    Uint8List code,
    Iterable<CallSite> calls, {
    Iterable<AddressSite> addresses = const [],
    Iterable<Safepoint> safepoints = const [],
    FrameExit? exit,
    List<CodeFrame> frames = const [],
    List<CallLine> lines = const [],
  }) : this._(
         symbol,
         code.asUnmodifiableView(),
         .unmodifiableOf(_arm64(code, calls, addresses)),
         safepoints,
         exit: exit,
         frames: frames,
         lines: lines,
       );

  /// A single function with its references already expressed as relocations.
  /// Each of [loops] runs faster while it stays within one [codeLine].
  new assembled(
    String symbol,
    TextSection text, {
    List<CodeSpan> loops = const [],
    FrameExit? exit,
    List<CodeFrame> frames = const [],
    List<CallLine> lines = const [],
  }) : this._(
         symbol,
         text.bytes,
         text.relocations,
         text.safepoints,
         loops: loops,
         exit: exit,
         frames: frames,
         lines: lines,
       );

  final List<Safepoint> safepoints = .unmodifiableOf(safepoints);

  /// Place this fragment immediately before [next] in a final image. A
  /// tail branch then has no work to do. Calls that set a return address
  /// must stay, even when their displacement would also be zero.
  Fragment before(String next) {
    final end = code.length - 4;
    for (final r in relocations) {
      if (r.offset != end || r.symbol != next || r.addend != 0) continue;
      final size = switch (r.kind) {
        .call32 when end > 0 && code[end - 1] == 0xe9 => end - 1,
        .call26 when code[end + 3] & 0xfc == 0x14 => end,
        _ => 0,
      };
      if (size == 0) break;
      return Fragment._(
        symbol,
        Uint8List.sublistView(code, 0, size).asUnmodifiableView(),
        .unmodifiableOf(relocations.where((other) => other != r)),
        safepoints,
        loops: loops,
        exit: exit,
        frames: [
          for (final f in frames) CodeFrame(f.start, min(f.end, size), f.steps),
        ],
        lines: lines,
        continues: true,
      );
    }
    return this;
  }

  /// This function where each symbol that [names] has is the one there.
  Fragment renamed(Map<String, String> names) {
    String named(String symbol) => names[symbol] ?? symbol;
    if (relocations.every((r) => named(r.symbol) == r.symbol)) return this;
    return Fragment._(
      symbol,
      code,
      .unmodifiableOf([
        for (final r in relocations)
          Relocation(r.offset, r.kind, named(r.symbol), r.addend),
      ]),
      safepoints,
      loops: loops,
      exit: exit,
      frames: frames,
      lines: lines,
      continues: _continues,
    );
  }

  /// The function whose [packed] bytes these are. [named] gives the symbol for
  /// each that these name.
  factory unpack(
    Uint8List bytes, [
    String Function(String symbol) named = _asNamed,
  ]) => _CodeReader(bytes).fragment(named);

  static String _asNamed(String symbol) => symbol;

  /// All of this in few bytes, to keep and read again on its own.
  Uint8List get packed => (_CodeWriter()..fragment(this)).bytes;

  /// All [fragments] with the lines of their calls, as few objects.
  /// [pack] and [open] tell how to write a line, which has nothing else.
  static PackedCode packAll(
    List<Fragment> fragments, {
    required PackedLine Function(Object line) pack,
  }) {
    final writer = _CodeWriter(), lines = writer.fragments(fragments, pack);
    return (bytes: writer.bytes, lines: lines);
  }

  static List<Fragment> unpackAll(
    PackedCode code, {
    required Object Function(PackedLine line) open,
  }) => _CodeReader(code.bytes).fragments(code.lines, open);

  Fragment _withLines(List<CallLine> lines) => lines.isEmpty
      ? this
      : Fragment._(
          symbol,
          code,
          relocations,
          safepoints,
          loops: loops,
          exit: exit,
          frames: frames,
          lines: lines,
        );

  /// This function with [rest] behind it, to which its end leads. Constants
  /// behind its code keep the branch.
  Fragment followedBy(Fragment rest) {
    final first = before(rest.symbol), at = first.code.length;
    final code = Uint8List.fromList([...first.code, ...rest.code]);
    final words = ByteData.sublistView(code);
    final (branches, others) = (<Relocation>[], <Relocation>[]);
    for (final r in first.relocations) {
      (r.symbol == rest.symbol ? branches : others).add(r);
    }
    for (final Relocation(:offset) in branches) {
      words.setUint32(offset, 0x14000000 | (at - offset) >> 2, .little);
    }
    return Fragment._(
      symbol,
      code.asUnmodifiableView(),
      .unmodifiableOf([
        ...others,
        for (final r in rest.relocations)
          Relocation(at + r.offset, r.kind, r.symbol, r.addend),
      ]),
      [
        ...first.safepoints,
        for (final p in rest.safepoints) p.at(at + p.offset),
      ],
      loops: [
        ...first.loops,
        for (final (start, end) in rest.loops) (at + start, at + end),
      ],
      exit: rest.exit,
      frames: [...first.frames, for (final f in rest.frames) f.at(at)],
      lines: rest.lines.isEmpty
          ? first.lines
          : [...first.lines, ..._movedLines(rest.lines, at)],
    );
  }

  static Iterable<Relocation> _arm64(
    Uint8List code,
    Iterable<CallSite> calls,
    Iterable<AddressSite> addresses,
  ) sync* {
    for (final site in calls) {
      yield Relocation(site.offset, .call26, site.symbol);
    }
    final words = ByteData.sublistView(code);
    for (final site in addresses) {
      yield Relocation(site.offset, .page21, site.symbol);
      for (final low in site.lows) {
        final word = words.getUint32(low, .little);
        final scale = arm64LoadScale(word);
        final addend = scale == null ? 0 : ((word >> 10) & 0xfff) << scale;
        yield Relocation(low, .pageOffset12, site.symbol, addend);
      }
    }
  }
}

/// At [offset] a caller keeps its live references in [slots] below its
/// frame record and in [registers]. Both [slots] and values of [saved] are
/// byte distances. Register indices follow the ABI's preserved word bank.
/// The caller's own saves restore the bank for the next frame out.
final class const Safepoint(
  final int offset,
  final List<int> slots, {
  final List<int> registers = const [],
  final Map<int, int> saved = const {},
}) {
  Safepoint at(int pc) =>
      Safepoint(pc, slots, registers: registers, saved: saved);
}

/// How a throw leaves a frame. The registers of the preserved bank that are
/// set in `saved` lie `distance` bytes below the frame record, in order of
/// the bank.
typedef FrameExit = (int saved, int distance);

/// Receives, in the order of the text, where each function with a frame
/// starts, from the start of `anchor`, and how a throw leaves it.
typedef UnwindOutput = ({
  String anchor,
  void Function(int start, FrameExit exit) enter,
});

/// A final link can consume the roots as soon as their PCs are known.
/// The anchor precedes the first caller and need not start the section.
typedef FrameOutput = ({
  String anchor,
  void Function(
    int pc,
    List<int> slots,
    List<int> registers,
    Map<int, int> saved,
  )
  add,
});

/// Symbol and relocation offsets are in bytes from the start of [bytes].
/// Each ADRP relocation precedes the relocations that use its page.
/// [TextSection.take] transfers ownership of the completed machine code.
final class TextSection.take(
  Uint8List bytes,
  Map<String, int> symbols,
  Iterable<Relocation> relocations, [
  Iterable<Safepoint> safepoints = const [],
  final int alignment = 1,
  Iterable<CodeFrame> frames = const [],
  Iterable<CallLine> lines = const [],
]) {
  new(
    Uint8List bytes,
    Map<String, int> symbols,
    Iterable<Relocation> relocations, [
    Iterable<Safepoint> safepoints = const [],
  ]) : this.take(Uint8List.fromList(bytes), symbols, relocations, safepoints);

  final Uint8List bytes = bytes.asUnmodifiableView();
  final Map<String, int> symbols = .unmodifiableOf(symbols);
  final List<Relocation> relocations = .unmodifiableOf(relocations);
  final List<Safepoint> safepoints = .unmodifiableOf(safepoints);

  /// In the order of their addresses.
  final List<CodeFrame> frames = .unmodifiableOf(frames);

  final List<CallLine> lines = .unmodifiableOf(lines);

  /// The ADRP feeding a low relocation can have its own addend. Fragments
  /// always name the symbol's page, even for loads beyond that page.
  int pageAddend(int offset) => _pages.addends[offset] ?? 0;

  late final _pages = () {
    final words = ByteData.sublistView(bytes);
    final bases = <(String, int), int>{};
    final addends = <int, int>{}, alignments = <String, int>{};
    String? unencodable;
    for (final Relocation(:offset, :kind, :symbol, :addend) in relocations) {
      if (kind == .page21) {
        if (addend == 0 && bases.isEmpty) continue;
        bases[(symbol, words.getUint32(offset, .little) & 31)] = addend;
      } else if (kind == .pageOffset12) {
        final word = words.getUint32(offset, .little);
        final page = bases.isEmpty ? 0 : bases[(symbol, word >> 5 & 31)] ?? 0;
        if (page != 0) addends[offset] = page;
        final scale = arm64LoadScale(word);
        if (page == addend && (scale == null || page != 0)) continue;
        // Host linkers write only the low twelve address bits. Keep all
        // uses of a shared page within one aligned block of local data.
        final width = 1 << (scale ?? 0);
        if (page < 0 ||
            page >= 4096 ||
            addend < 0 ||
            addend > 4096 - width ||
            addend % width != 0) {
          unencodable = symbol;
          continue;
        }
        final end = max(page + 1, addend + width);
        final alignment = 1 << (end - 1).bitLength;
        alignments[symbol] = max(alignments[symbol] ?? 1, alignment);
      }
    }
    return (addends: addends, alignments: alignments, unencodable: unencodable);
  }();

  /// Places functions after [prefix], keeping their references symbolic.
  /// A function whose loop would cross a [codeLine] can move behind others.
  /// Functions in [privateFunctions] are local to this image and have
  /// no users outside the supplied text. Only direct calls can share code.
  factory assemble(
    Iterable<Fragment> fragments, {
    TextSection? prefix,
    FrameOutput? frames,
    UnwindOutput? unwinding,
    Set<String> privateFunctions = const {},
    bool quickly = false,
  }) {
    final text = BytesBuilder(copy: false);
    if (prefix != null) text.add(prefix.bytes);
    final definitions = {...?prefix?.symbols};
    final refs = [...?prefix?.relocations];
    final maps = <Safepoint>[], entries = [...?prefix?.frames];
    final lines = <CallLine>[...?prefix?.lines];
    late final origin = definitions[frames!.anchor]!;
    void record(int pc, Safepoint p) {
      if (frames == null) {
        maps.add(pc == p.offset ? p : p.at(pc));
      } else {
        frames.add(pc - origin, p.slots, p.registers, p.saved);
      }
    }

    for (final p in prefix?.safepoints ?? const <Safepoint>[]) {
      record(p.offset, p);
    }
    final bodies = privateFunctions.isEmpty || fragments is List<Fragment>
        ? fragments
        : fragments.toList();
    final shared = privateFunctions.isEmpty || quickly
        ? const <String, int>{}
        : _shared(
            privateFunctions.difference(_distinct(prefix, bodies)),
            bodies,
          );
    final offsets = <int, int>{};
    void place(Fragment fragment) {
      if (definitions.containsKey(fragment.symbol)) {
        throw StateError('Duplicate text symbol ${fragment.symbol}.');
      }
      final at = switch (shared[fragment.symbol]) {
        final body? => offsets.putIfAbsent(body, () => text.length),
        null => text.length,
      };
      definitions[fragment.symbol] = at;
      if (fragment.lines.isNotEmpty) {
        lines.addAll(_movedLines(fragment.lines, at));
      }
      if (at < text.length) return;
      text.add(fragment.code);
      for (final r in fragment.relocations) {
        refs.add(Relocation(at + r.offset, r.kind, r.symbol, r.addend));
      }
      for (final point in fragment.safepoints) {
        record(at + point.offset, point);
      }
      entries.addAll(fragment.frames.map((f) => f.at(at)));
      if ((unwinding, fragment.exit) case (final output?, final exit?)) {
        output.enter(at - definitions[output.anchor]!, exit);
      }
    }

    final aligned = !quickly && bodies.any((f) => f.loops.isNotEmpty);
    if (aligned) {
      final anchor = frames?.anchor ?? unwinding?.anchor;
      final open = definitions.containsKey(anchor) ? null : anchor;
      int? shares(Fragment f) => shared[f.symbol];
      _placeLoops(bodies, text, place, anchor: open, shares: shares);
    } else {
      bodies.forEach(place);
    }
    // A throw reads the word after any call, also after the last.
    if (unwinding != null) text.add(Uint8List(8));
    final bytes = text.toBytes();
    _clearLows(ByteData.sublistView(bytes), refs);
    final alignment = max(prefix?.alignment ?? 1, aligned ? codeLine : 1);
    return .take(bytes, definitions, refs, maps, alignment, entries, lines);
  }
}

Iterable<CallLine> _movedLines(List<CallLine> lines, int by) => [
  for (final (:offset, :line, :isNoted) in lines)
    (offset: by + offset, line: line, isNoted: isNoted),
];

/// The functions of an image that cannot share an equal body: those with
/// other users than direct calls, and those that run on into another.
Set<String> _distinct(TextSection? prefix, Iterable<Fragment> bodies) => {
  ..._addressed([
    ...?prefix?.relocations,
    for (final f in bodies) ...f.relocations,
  ]),
  for (final chain in _chains(bodies))
    if (chain.functions.length > 1)
      for (final f in chain.functions) f.symbol,
};

/// Numbers the bodies of the [private] functions, with one number for equal
/// ones. All that differ only in the private functions they call start as
/// equal, and then those that call functions of different numbers part.
/// Recursion so keeps no two apart.
Map<String, int> _shared(Set<String> private, Iterable<Fragment> bodies) {
  final candidates = {
    for (final f in bodies)
      if (private.contains(f.symbol) && f.code.isNotEmpty) f.symbol: f,
  };
  final alike = <_PrivateBody, List<Fragment>>{};
  for (final f in candidates.values) {
    (alike[_PrivateBody(f, candidates)] ??= []).add(f);
  }
  final groups = alike.values.toList();
  final numbers = {
    for (final (i, group) in groups.indexed)
      for (final f in group) f.symbol: i,
  };
  for (var parted = true; parted;) {
    parted = false;
    for (var i = 0; i < groups.length; i++) {
      for (var r = 0; r < groups[i].first.relocations.length; r++) {
        if (groups[i].length == 1) break;
        final parts = <int?, List<Fragment>>{};
        for (final f in groups[i]) {
          (parts[numbers[f.relocations[r].symbol]] ??= []).add(f);
        }
        if (parts.length == 1) continue;
        parted = true;
        groups[i] = parts.values.first;
        for (final part in parts.values.skip(1)) {
          for (final f in part) {
            numbers[f.symbol] = groups.length;
          }
          groups.add(part);
        }
      }
    }
  }
  return numbers;
}

/// Functions used other than by a direct call need their own address.
Set<String> _addressed(List<Relocation> refs) => {
  for (final r in refs)
    if (!r.kind.isCall || r.addend != 0) r.symbol,
};

/// A symbolic address carries its full byte addend in the relocation.
void _clearLows(ByteData words, List<Relocation> refs) {
  for (final r in refs) {
    if (r.kind != .pageOffset12 || r.addend == 0) continue;
    final word = words.getUint32(r.offset, .little);
    words.setUint32(r.offset, word & ~(0xfff << 10), .little);
  }
}

/// Writes the signed word displacement of an AArch64 B or BL instruction.
void bindArm64Branch(ByteData words, int at, int target, String symbol) {
  if (!tryBindArm64Branch(words, at, target)) {
    throw RangeError(
      'Cannot encode an ARM64 branch to $symbol at byte displacement ${target - at}.',
    );
  }
}

/// Leaves a branch intact when only a later linker could reach the target.
bool tryBindArm64Branch(ByteData words, int at, int target) {
  final distance = target - at;
  if (distance & 3 != 0 || (distance >> 2).bitLength >= 26) return false;
  final opcode = words.getUint32(at, .little) & 0xfc000000;
  words.setUint32(at, opcode | (distance >> 2) & 0x3ffffff, .little);
  return true;
}

/// The split signed ADRP immediate between two addresses in the same image.
int arm64PageField(int at, int target, String symbol) {
  final pages = (target >> 12) - (at >> 12);
  if (pages.bitLength >= 21) {
    throw RangeError('ADRP to $symbol is out of range.');
  }
  final field = pages & 0x1fffff;
  return (field & 3) << 29 | (field >> 2) << 5;
}

/// The scale of the unsigned immediate in an ARM64 load or store.
int? arm64LoadScale(int instruction) {
  if (instruction & 0x3b000000 != 0x39000000) return null;
  // A SIMD load or store of 128 bits scales the field by sixteen.
  return instruction & 0x04800000 == 0x04800000 ? 4 : instruction >>> 30;
}

/// A missing symbol or an unencodable address in an object or image.
final class ImageError(final String message) implements Exception {
  @override
  String toString() => 'ImageError: $message';
}

/// Ignore the name of a private function and which other candidates it calls, never
/// the target of another reference or the roots at any call. The hash only
/// selects candidates.
final class _PrivateBody(
  final Fragment f,
  final Map<String, Fragment> _candidates,
) {
  @override
  late final int hashCode = Object.hash(
    Object.hashAll(f.code),
    Object.hashAll(f.relocations.map(_target)),
  );

  String? _target(Relocation r) =>
      _candidates.containsKey(r.symbol) ? null : r.symbol;

  static bool _words(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// A trace shows a line, which one of two functions would lose.
  static bool _sameLines(List<CallLine> a, List<CallLine> b) {
    if (a.followedBy(b).firstOrNull?.isNoted ?? false) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) {
    if (other is! _PrivateBody) return false;
    final g = other.f;
    if (f.relocations.length != g.relocations.length ||
        f.safepoints.length != g.safepoints.length ||
        f.exit != g.exit ||
        !_words(f.code, g.code) ||
        !_sameLines(f.lines, g.lines)) {
      return false;
    }
    for (var i = 0; i < f.relocations.length; i++) {
      final a = f.relocations[i], b = g.relocations[i];
      if (a.kind != b.kind ||
          _target(a) != _target(b) ||
          a.offset != b.offset ||
          a.addend != b.addend) {
        return false;
      }
    }
    for (var i = 0; i < f.safepoints.length; i++) {
      final a = f.safepoints[i], b = g.safepoints[i];
      if (a.offset != b.offset ||
          !_words(a.slots, b.slots) ||
          !_words(a.registers, b.registers) ||
          a.saved.length != b.saved.length) {
        return false;
      }
      for (final key in a.saved.keys) {
        if (a.saved[key] != b.saved[key]) return false;
      }
    }
    return true;
  }
}
