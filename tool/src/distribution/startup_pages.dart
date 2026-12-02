import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart' show writeOutput;
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import '../compact/archive.dart';
import 'page_command.dart';
import 'page_image.dart';
import 'page_pack.dart';
import 'page_records.dart';
import 'startup_runs.dart';

/// Collected logical addresses on the training host, tied to symbolic objects
/// and offsets rather than the addresses a particular host assigned them.
final class StartupPages(
  final Set<int> pages,
  final Set<Digest> objects,
  final Map<String, List<(int, int)>> ranges,
);

Future<StartupPages> trainStartupPages(
  EmittedCode code,
  Target target,
  SdkSources sdk,
  Directory work,
  PageImage image,
) async {
  final records = pageRecords(image);
  final list = [for (var i = 0; i < image.pages; i++) i];
  final data = recordPageGroup(list, records);
  final log = File.fromUri(work.uri.resolve('first-pages.bin'));
  final executable = File.fromUri(work.uri.resolve('first-pages'));
  final bytes = await linkPagedCommand(
    code,
    target,
    sdk,
    work,
    data,
    trace: (output: log, plain: image.bytes.length),
  );
  writeOutput(bytes, executable.path, isExecutable: true);
  final runs = await startupRuns(executable, log, work);
  // All complete command paths stop before reading an input. Compile a real
  // source as well to cover its common startup prefix.
  final shortest = runs
      .take(runs.length - 1)
      .map((v) => v.length)
      .reduce((a, b) => a < b ? a : b);
  return captureStartupPages(image, {
    for (final r in runs.take(runs.length - 1)) ...r,
    ...runs.last.take(shortest),
  });
}

StartupPages captureStartupPages(PageImage image, Set<int> observed) {
  final hot = {
        for (final i in observed)
          if (i < image.sealedPages) i,
      },
      objects = <Digest>{};
  final ranges = <String, List<(int, int)>>{};
  for (final s in image.symbols) {
    if (s.bytes == 0 || s.name == '.coldEngine') continue;
    final end = s.at + s.bytes;
    for (var i = s.at ~/ pageBytes; i <= (end - 1) ~/ pageBytes; i++) {
      if (!hot.contains(i)) continue;
      if (s.name.startsWith('.const.')) {
        objects.add(_literal(image.code.objects[s.name]!.bytes));
        break;
      }
      final lo = (i * pageBytes - s.at).clamp(0, s.bytes);
      final hi = ((i + 1) * pageBytes - s.at).clamp(0, s.bytes);
      (ranges[s.name] ??= []).add((lo, hi));
    }
  }
  return StartupPages(hot, objects, ranges);
}

Digest _literal(Uint8List raw) =>
    sha256.convert(Uint8List.sublistView(raw, raw.length >= 12 ? 8 : 0));

Set<int> projectStartupPages(
  PageImage image,
  HostCode methods,
  Iterable<int> called,
  StartupPages training,
) {
  final hot = <int>{};
  void add(int at, int len) {
    if (len <= 0) return;
    for (
      var i = at ~/ pageBytes;
      i <= (at + len - 1) ~/ pageBytes && i < image.sealedPages;
      i++
    ) {
      hot.add(i);
    }
  }

  for (final s in image.symbols) {
    if (s.name == '.coldEngine') {
      _methodPages(image, s, methods, called, add);
      continue;
    }
    if (s.name.startsWith('.const.')) {
      if (training.objects.contains(
        _literal(image.code.objects[s.name]!.bytes),
      )) {
        add(s.at, s.bytes);
      }
      continue;
    }
    final ranges = training.ranges[s.name];
    if (ranges == null) continue;
    // Indices in these tables name target-specific methods, classes and stack PCs.
    if ({
      '.dispatch',
      '.coldKinds',
      '.coldSymbols',
      '.classes',
      '.stackMaps',
    }.contains(s.name)) {
      add(s.at, s.bytes);
      continue;
    }
    for (final (lo, hi) in ranges) {
      if (lo < s.bytes) add(s.at + lo, hi.clamp(0, s.bytes) - lo);
    }
  }
  return hot;
}

void _methodPages(
  PageImage image,
  PageSymbol engine,
  HostCode methods,
  Iterable<int> called,
  void Function(int, int) section,
) {
  final data = ByteData.sublistView(
    image.bytes,
    engine.at,
    engine.at + engine.bytes,
  );
  int u(int at) => data.getUint32(at, Endian.little);
  void add(int at, int n) => section(engine.at + at, n);
  final n = u(4), sig = u(8), bind = u(12);
  final begins = {for (var i = 0; i < n; i++) u(16 + 4 * i)}.toList()..sort();
  final ends = {
    for (var i = 0; i < begins.length; i++)
      begins[i]: i + 1 < begins.length ? begins[i + 1] : engine.bytes,
  };
  final keys = methods.functions.values.toList();
  add(0, 16);
  for (final i in called) {
    add(16 + 4 * i, 4);
    add(16 + 4 * n + 4 * i, 4);
    add(bind + 4 * i, 4);
    final body = u(16 + 4 * i), sg = sig + 4 * u(body + 24);
    add(body, ends[body]! - body);
    add(sg, 4);
    final signature = u(sg);
    add(signature, 2 + data.getUint8(signature + 1));
    add(u(bind + 4 * i), 4 * methods.bindings.values[keys[i].$2].length);
  }
}
