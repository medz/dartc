import 'dart:collection';
import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'body.dart';
import 'bytes.dart';

/// Deterministically interns values in their first-use order.
final class Numbers<T>() {
  final Map<T, int> indices = {};
  int number(T value) => indices.putIfAbsent(value, () => indices.length);
  Iterable<T> get values => indices.keys;
}

/// Sequence numbers used for implementation bodies and symbol bindings.
final class SequencePool<T extends List<int>>() {
  final List<T> values = [];
  late final indices = HashMap<T, int>(
    equals: (a, b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    },
    hashCode: Object.hashAll,
  );
  int number(T value) => indices.putIfAbsent(value, () {
    values.add(value);
    return values.length - 1;
  });
}

typedef CompactSite = (int function, int uri, int line, int caller);

/// Host-specific symbols and the shared body at each compact entry.
final class HostCode() {
  final symbols = Numbers<String>();
  final bindings = SequencePool<List<int>>();
  final Map<String, (int body, int bindings, int sourceBase)> functions = {};
}

final class CompactArchive() {
  final signatures = Numbers<LirSignature>();
  final strings = Numbers<String>();
  final sites = Numbers<CompactSite>();
  final bodies = SequencePool<Uint8List>();

  int place(LirPlace? site) {
    if (site == null) return 0;
    final outer = place(site.outer);
    return 1 +
        sites.number((
          strings.number(site.function),
          strings.number(site.uri),
          site.line,
          outer,
        ));
  }

  /// Native calls and compact calls share a source frame namespace.
  HostCode add(LirModule module, Set<String> compact) {
    for (final f in module.functions) {
      signatures.number(f.signature);
    }
    for (final e in module.externals) {
      signatures.number(e.signature);
    }
    for (final f in module.functions) {
      for (final b in f.blocks) {
        for (final i in [
          ...b.instructions,
          if (b.terminator case Invoke(:final call)) call,
        ]) {
          if (i is! LirCall) continue;
          if (i is! Alloc) signatures.number(i.signature);
          place(i.place);
        }
      }
    }
    final host = HostCode();
    for (final f in module.functions) {
      if (!compact.contains(f.name)) continue;
      final local = Numbers<int>();
      final encoder = BodyEncoder(
        f,
        (n) => local.number(host.symbols.number(n)),
        signatures.number,
        place,
      );
      host.functions[f.name] = (
        bodies.number(encoder.encode()),
        host.bindings.number(local.values.toList()),
        encoder.sourceBase,
      );
    }
    return host;
  }

  /// Restores the source locations in shared ordinal order for the native maps.
  List<LirPlace> frames() {
    final names = strings.values.toList(), frames = <LirPlace>[];
    for (final (fn, uri, line, outer) in sites.values) {
      frames.add(
        LirPlace(
          names[fn],
          names[uri],
          line,
          outer == 0 ? null : frames[outer - 1],
        ),
      );
    }
    return frames;
  }

  ({Uint8List bytes, List<int> offsets}) bodyPool() {
    final b = BytesBuilder(copy: false), offsets = <int>[];
    for (final body in bodies.values) {
      offsets.add(b.length);
      b.add(body);
      b.add(Uint8List((-b.length) & 3));
    }
    return (bytes: b.takeBytes(), offsets: offsets);
  }

  Uint8List header(HostCode host, List<int> bodyOffsets) {
    final entries = host.functions.values.toList();
    final sources = 16 + 4 * entries.length,
        sigBase = sources + 4 * entries.length;
    final sink = BytesBuilder(copy: false);
    final initial = ByteData(sigBase + signatures.indices.length * 4);
    sink.add(initial.buffer.asUint8List());
    for (final (i, s) in signatures.values.indexed) {
      initial.setUint32(sigBase + i * 4, sink.length, Endian.little);
      sink.add([
        s.result?.index ?? 4,
        s.parameters.length,
        ...s.parameters.map((t) => t.index),
      ]);
    }
    sink.add(Uint8List((-sink.length) & 3));
    final bindBase = sink.length, bindingIds = ByteData(4 * entries.length);
    sink.add(bindingIds.buffer.asUint8List());
    final offsets = <int>[];
    for (final group in host.bindings.values) {
      offsets.add(sink.length);
      sink.add(words(group));
    }
    sink.add(Uint8List((-sink.length) & 15));
    initial.setUint32(0, 0x524c4443, Endian.little);
    initial.setUint32(4, entries.length, Endian.little);
    initial.setUint32(8, sigBase, Endian.little);
    initial.setUint32(12, bindBase, Endian.little);
    for (final (i, (body, table, sourceBase)) in entries.indexed) {
      initial.setUint32(sources + i * 4, sourceBase, Endian.little);
      initial.setUint32(
        16 + i * 4,
        sink.length + bodyOffsets[body],
        Endian.little,
      );
      bindingIds.setUint32(i * 4, offsets[table], Endian.little);
    }
    return sink.takeBytes();
  }
}
