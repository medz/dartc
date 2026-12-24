/// Tells what each byte of a file that dartc links holds.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart';
import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_sources/dartc_sources.dart';

const _usage = '''
Usage: dart --enable-asserts tool/map.dart [--target=<target>] [--shared] <source.dart> <output>

Builds <source.dart> with the compiler of this checkout, as dartc does without
other options, and writes <output> and <output>.map. The map is a tab-separated
table of the whole of <output>: for each run of bytes, its offset and length,
the part of the file, the library and the names of what it holds, and one thing
that refers to it. Its lengths add up to that of the file. Data belongs to the
library that first reaches it from a function, and code that was inlined to the
function that holds it. Prints what each package has of the file.''';

Future<void> main(List<String> arguments) async {
  var asserts = false;
  assert(asserts = true);
  final shared = arguments.contains('--shared');
  final names = arguments
      .where((a) => a.startsWith('--target='))
      .map((a) => a.substring('--target='.length).replaceAll('-', '_'))
      .toList();
  final paths = arguments.where((a) => !a.startsWith('--')).toList();
  final target = names.isEmpty
      ? hostTarget
      : Target.values.where((t) => t.label == names.last).firstOrNull;
  final kind = shared ? LibraryKind.shared : null;
  if (!asserts ||
      paths.length != 2 ||
      target == null ||
      !target.makes(kind) ||
      arguments.length != paths.length + names.length + (shared ? 1 : 0)) {
    stderr.writeln(_usage);
    exit(64);
  }
  final [source, output] = paths;
  final libraries = StandardLibraries.read(Directory.current.uri);
  final program = await Program.load(source, libraries);
  final plan = ObjectPlan(target: target);
  final Uint8List file;
  if (kind == null) {
    final entry = program.library.entryPoint!;
    await plan.readCommand(program.units, entry, standard: program.standard);
    final emit = plan.command(
      identifier: Uri.file(source).pathSegments.last,
      namesFunctions: false,
    );
    await program.close();
    file = (await emit()).bytes;
  } else {
    final (:entries, header: _) = readCInterface(program, target);
    await plan.readLibrary(program.units, entries, standard: program.standard);
    await program.close();
    file = writeNativeLibrary(
      await plan.library(),
      target,
      kind,
      name: output,
      namesFunctions: false,
    );
  }
  File(output).writeAsBytesSync(file);
  final (code, addresses) = lastLinked!;
  final rows = _ByteMap(file, code, addresses, plan.declarations).rows();
  File('$output.map').writeAsStringSync(_table(rows));
  stdout.write(_totals(rows));
}

/// What the places between tables are called.
const _empty = 'empty table places';

/// A part of a file that its headers name, and where it is loaded.
typedef _Part = ({String name, int address, int offset, int bytes});

/// A run of bytes. The name is that of the part where no symbol holds it.
typedef _Row = ({
  int offset,
  int bytes,
  String part,
  String library,
  String name,
  String referrer,
});

String _table(List<_Row> rows) => [
  'offset\tbytes\tpart\tlibrary\tname\treferrer',
  for (final r in rows)
    '${r.offset}\t${r.bytes}\t${r.part}\t${r.library}\t${r.name}\t'
        '${r.referrer}',
  '',
].join('\n');

/// What each package, library of the SDK and part of the file has of it, the
/// largest first.
String _totals(List<_Row> rows) {
  final totals = <String, int>{};
  for (final r in rows) {
    final owner = switch (r.library) {
      '' when r.name == r.part => 'file: ${r.part}',
      // A table of the whole program, such as the one of safepoints.
      '' when r.name == _empty || r.name.startsWith('dartc.') => r.name,
      '' => 'no library',
      final library when library.startsWith('package:') =>
        library.split('/').first,
      final library => library,
    };
    totals[owner] = (totals[owner] ?? 0) + r.bytes;
  }
  final sorted = totals.entries.toList()
    ..sort((a, b) => a.value != b.value ? b.value - a.value : 0);
  return [for (final MapEntry(:key, :value) in sorted) '$value\t$key\n'].join();
}

/// Tells what holds the bytes of [file], which was linked from [code] with its
/// symbols at [addresses]. [declared] gives the library and name of the symbols
/// that the program declares.
final class _ByteMap(
  final Uint8List file,
  final NativeObject code,
  final Map<String, int> addresses,
  final Map<String, (String, String)> declared,
) {
  /// The bytes that symbols hold, by where they are loaded.
  final _spans = <(int, int, String)>[];

  /// The names of what is at each place, by the first of its symbols.
  final _names = <String, String>{};

  /// What each symbol refers to.
  final _targets = <String, List<String>>{};

  List<_Row> rows() {
    _claim(code.text.symbols, code.text.bytes.length, [
      for (final r in code.text.relocations) (r.offset, r.symbol),
    ]);
    final functions = [for (final (_, _, symbol) in _spans) symbol];
    _claimConstants();
    for (final section in [code.readOnly, code.data]) {
      _claim(section.offsets, section.bytes.length, [
        for (final MapEntry(:key, :value) in section.pointers.entries)
          (key, value),
      ]);
    }
    final (libraries, referrers) = _reach(functions);
    return _fill(libraries, referrers);
  }

  String _name(String symbol) => declared[symbol]?.$2 ?? symbol;

  /// Claims the bytes from each of [offsets] in a section to the next, up to
  /// [end], and notes what its [sites] refer to.
  void _claim(
    Map<String, int> offsets,
    int end,
    Iterable<(int, String)> sites, {
    int? tablesAt,
  }) {
    if (offsets.isEmpty) return;
    final base = addresses[offsets.keys.first]! - offsets.values.first;
    final byOffset = <int, List<String>>{};
    for (final MapEntry(key: symbol, value: at) in offsets.entries) {
      (byOffset[at] ??= []).add(symbol);
    }
    final starts = byOffset.keys.toList()..sort();
    for (final (i, at) in starts.indexed) {
      // Functions with the same code share it.
      final here = byOffset[at]!..sort();
      var next = i + 1 < starts.length ? starts[i + 1] : end;
      // Constants that were added later lie behind the tables.
      if (tablesAt != null && at < tablesAt && next > tablesAt) {
        next = tablesAt;
      }
      _names[here.first] = here.map(_name).join(',');
      if (at < next) _spans.add((base + at, base + next, here.first));
      for (final symbol in here.skip(1)) {
        _targets[symbol] = [here.first];
      }
    }
    for (final (at, target) in sites) {
      var low = 0, high = starts.length;
      while (high - low > 1) {
        final middle = (low + high) >> 1;
        starts[middle] <= at ? low = middle : high = middle;
      }
      (_targets[byOffset[starts[low]]!.first] ??= []).add(target);
    }
  }

  /// The places of tables lie between each other, after the other constants.
  void _claimConstants() {
    final constants = code.constants, differences = constants.differences;
    final tables = {for (final d in differences) d.base};
    final first = differences.fold(
      constants.bytes.length,
      (first, d) => d.offset < first ? d.offset : first,
    );
    _claim(
      {
        for (final MapEntry(:key, :value) in constants.offsets.entries)
          if (!tables.contains(key)) key: value,
      },
      constants.bytes.length,
      const [],
      tablesAt: differences.isEmpty ? null : first,
    );
    if (differences.isEmpty) return;
    final base = differences.first.base;
    final start = addresses[base]! - constants.offsets[base]!;
    var taken = first;
    for (final (:offset, :base, :target)
        in differences.toList()..sort((a, b) => a.offset - b.offset)) {
      // Tables lie where their places fit, which leaves some empty.
      if (offset > taken) {
        _spans.add((start + taken, start + offset, _empty));
      }
      taken = offset + 4;
      _names[base] = _name(base);
      _spans.add((start + offset, start + taken, base));
      (_targets[base] ??= []).add(target);
    }
    _names[_empty] = _empty;
  }

  /// The library of each symbol and one that refers to it, found from the
  /// [functions] on.
  (Map<String, String>, Map<String, String>) _reach(List<String> functions) {
    final libraries = <String, String>{
      for (final symbol in functions)
        if (declared[symbol] case (final library, _)) symbol: library,
    };
    final referrers = <String, String>{};
    final queue = [...functions], seen = {...functions};
    for (var i = 0; i < queue.length; i++) {
      final from = queue[i];
      for (final target in _targets[from] ?? const <String>[]) {
        if (target != from) referrers[target] ??= from;
        if (!seen.add(target)) continue;
        libraries[target] = declared[target]?.$1 ?? libraries[from] ?? '';
        queue.add(target);
      }
    }
    return (libraries, referrers);
  }

  /// The whole file: what symbols hold, and the parts of it around that.
  List<_Row> _fill(
    Map<String, String> libraries,
    Map<String, String> referrers,
  ) {
    final parts = _parts(file);
    final placed = <(int, int, String, String)>[];
    for (final (start, end, symbol) in _spans) {
      final part = parts
          .where((p) => p.address != 0 && start >= p.address)
          .where((p) => start < p.address + p.bytes)
          .firstOrNull;
      // What is zero from the start has no bytes in the file.
      if (part == null) continue;
      final at = start - part.address + part.offset;
      final most = part.address + part.bytes - start;
      final length = end - start < most ? end - start : most;
      placed.add((at, at + length, part.name, symbol));
    }
    placed.sort((a, b) => a.$1 - b.$1);
    final rows = <_Row>[];
    var cursor = 0;
    void row(int end, String part, String symbol, String name) {
      final referrer = referrers[symbol];
      rows.add((
        offset: cursor,
        bytes: end - cursor,
        part: part,
        library: libraries[symbol] ?? '',
        name: name,
        referrer: referrer == null ? '' : _names[referrer] ?? referrer,
      ));
      cursor = end;
    }

    /// Claims what no symbol holds up to [end].
    void rest(int end) {
      while (cursor < end) {
        final part = parts
            .where((p) => cursor >= p.offset && cursor < p.offset + p.bytes)
            .firstOrNull;
        var stop = part == null ? end : part.offset + part.bytes;
        for (final p in parts) {
          if (p.offset > cursor && p.offset < stop) stop = p.offset;
        }
        final name = part?.name ?? (cursor == 0 ? 'headers' : 'padding');
        row(stop < end ? stop : end, name, '', name);
      }
    }

    for (var i = 0; i < placed.length; i++) {
      var (start, end, part, symbol) = placed[i];
      // Places of one table that lie side by side are one run.
      while (i + 1 < placed.length &&
          placed[i + 1].$4 == symbol &&
          placed[i + 1].$1 == end) {
        end = placed[++i].$2;
      }
      rest(start);
      row(end, part, symbol, _names[symbol]!);
    }
    rest(file.length);
    return rows;
  }
}

/// The sections of an ELF, Mach-O or PE file, and what else its headers place.
List<_Part> _parts(Uint8List file) =>
    switch (ByteData.sublistView(file).getUint32(0, .little)) {
      0x464c457f => _Headers(file)._elf(),
      0xfeedfacf => _Headers(file)._macho(),
      _ => _Headers(file)._portable(),
    };

/// Reads the numbers and names in the headers of a file.
final class _Headers(final Uint8List file) {
  late final data = ByteData.sublistView(file);
  int u16(int at) => data.getUint16(at, .little);
  int u32(int at) => data.getUint32(at, .little);
  int u64(int at) => data.getUint64(at, .little);
  String text(int at, int most) {
    var end = at;
    while (end < at + most && file[end] != 0) {
      end++;
    }
    return utf8.decode(Uint8List.sublistView(file, at, end));
  }

  List<_Part> _elf() {
    final parts = <_Part>[];
    final at = u64(0x28), count = u16(0x3c);
    final names = u64(at + 64 * u16(0x3e) + 24);
    for (var i = 1; i < count; i++) {
      final header = at + 64 * i;
      // A NOBITS section has no bytes.
      if (u32(header + 4) == 8) continue;
      parts.add((
        name: text(names + u32(header), 32),
        address: u64(header + 16),
        offset: u64(header + 24),
        bytes: u64(header + 32),
      ));
    }
    parts.add((
      name: 'section headers',
      address: 0,
      offset: at,
      bytes: 64 * count,
    ));
    return parts;
  }

  List<_Part> _macho() {
    final parts = <_Part>[];
    var at = 32, base = 0;
    final segments = <_Part>[];
    for (var i = 0; i < u32(16); i++) {
      if (u32(at) == 0x19) {
        // A linker counts addresses from where the headers are loaded.
        if (u64(at + 40) == 0 && u64(at + 48) != 0) base = u64(at + 24);
        segments.add((
          name: text(at + 8, 16),
          address: 0,
          offset: u64(at + 40),
          bytes: u64(at + 48),
        ));
        for (var j = 0; j < u32(at + 64); j++) {
          final section = at + 72 + 80 * j;
          if (u32(section + 48) == 0) continue;
          parts.add((
            name: text(section, 16),
            address: u64(section + 32) - base,
            offset: u32(section + 48),
            bytes: u64(section + 40),
          ));
        }
      }
      at += u32(at + 4);
    }
    // What a segment holds beside its sections, such as symbols.
    parts.addAll(segments.where((s) => s.name == '__LINKEDIT'));
    return parts;
  }

  List<_Part> _portable() {
    final parts = <_Part>[];
    final header = u32(0x3c) + 4;
    var at = header + 20 + u16(header + 16);
    for (var i = 0; i < u16(header + 2); i++, at += 40) {
      parts.add((
        name: text(at, 8),
        address: u32(at + 12),
        offset: u32(at + 20),
        bytes: u32(at + 16),
      ));
    }
    if (u32(header + 8) case final symbols when symbols != 0) {
      parts.add((
        name: 'symbols',
        address: 0,
        offset: symbols,
        bytes: file.length - symbols,
      ));
    }
    return parts;
  }
}
