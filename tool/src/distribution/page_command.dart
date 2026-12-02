import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/lower.dart' show entrySymbol;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import 'boot/kernel.dart';
import 'boot/linux_pages.dart';
import 'boot/macos_pages.dart';
import 'boot/page_restore.dart';
import 'boot/page_trace.dart';
import 'decoder.dart';
import 'page_image.dart';

const _start = '.pages.main', _wire = '.pages.wire', _linux = '.pages.start';

/// The same link entry is used when collecting page accesses and when writing
/// the distribution. Only the former contains a recorder and its output path.
Future<Uint8List> linkPagedCommand(
  EmittedCode code,
  Target target,
  SdkSources sdk,
  Directory work,
  Uint8List wire, {
  ({File output, int plain})? trace,
}) async {
  final mac = target.system == OperatingSystem.macos;
  final os = trace != null
      ? pageTrace(target, trace.output.absolute.path, trace.plain, wire.length)
      : mac
      ? macosPageLoader(target)
      : linuxPageLoader(target);
  final common = trace == null
      ? pageRestoration(target, nativeLzma: mac)
      : LirModule();
  final functions = [...os.functions, ...common.functions, _entry()];
  final local = {for (final f in functions) f.name};
  final ext = {
    for (final e in [...os.externals, ...common.externals])
      if (!local.contains(e.name)) e.name: e,
  };
  final boot = emitCode(
    LirModule(
      functions: functions,
      externals: [...ext.values, LirExternal(entrySymbol, _arguments)],
      data: [
        ...os.data,
        LirData(_wire, wire),
        LirData(roStart, [0]),
        LirData(roEnd, [0]),
      ],
    ),
    target: target,
    entry: mac ? null : _start,
  );
  final assembled = _Program(code);
  assembled.add(boot, (symbol) => symbol == linuxEntrySymbol ? _linux : symbol);
  for (final (name, path) in [
    ('expand', 'tool/src/distribution/boot/page_stream.dart'),
    if (trace == null && !mac) ('lz4', 'tool/src/distribution/boot/lz4.dart'),
    if (trace == null && !mac) ('rawLzma', 'hook/src/lzma2.dart'),
  ]) {
    final module = await compileResourceDecoder(
      target,
      sdk,
      await File(path).readAsString(),
      work,
    );
    final root = module.functions
        .singleWhere((f) => f.name.endsWith('.lzDecode'))
        .name;
    assembled.add(
      emitCode(module, target: target),
      (s) => s == root ? '.page.$name' : '.page.$name.$s',
    );
  }
  final output = assembled.finish(boot, wire, mac && trace == null);
  return mac
      ? linkMacho(output, entry: _start, identifier: 'dartc')
      : linkElf(output, entry: _linux);
}

final _arguments = LirSignature([word, ptr], word);
LirFunction _entry() {
  final b = LirBlock(_arguments.parameters), run = LirBlock(), bad = LirBlock();
  final ok = b.add(
    Call(pageInstallName, pageInstallSignature, [
      for (final symbol in [roStart, roEnd, textSymbol, _wire])
        b.add(SymbolAddress(symbol)),
    ]),
  );
  b.choose(ok, run, bad);
  run.end(Return(run.add(Call(entrySymbol, _arguments, b.parameters))));
  bad.end(Return(bad.c(118)));
  return LirFunction(_start, _arguments, [b, run, bad]);
}

final class _Program(final EmittedCode program) {
  final text = BytesBuilder(copy: false);
  final functions = <String, int>{}, relocations = <Relocation>[];
  this {
    text.add(program.text);
    functions.addAll(program.functions);
    relocations.addAll(program.relocations);
  }
  void add(EmittedCode part, String Function(String) name) {
    text.add(Uint8List((-text.length) & 15));
    final base = text.length;
    text.add(part.text);
    for (final e in part.functions.entries) {
      if (e.key != textSymbol) functions[name(e.key)] = base + e.value;
    }
    for (final r in part.relocations) {
      relocations.add(
        Relocation(base + r.offset, r.kind, name(r.symbol), r.addend),
      );
    }
  }

  EmittedCode finish(EmittedCode boot, Uint8List wire, bool compression) {
    final used = boot.objects.values
        .where((o) => o.writable)
        .fold(0, (n, o) => n + pageAlign(o.bytes.length, 16));
    EmittedObject space(int n) =>
        EmittedObject(Uint8List(n), {}, writable: true);
    return EmittedCode(
      text.takeBytes(),
      functions,
      relocations,
      objects: {
        ...boot.objects,
        '.pages.align': space(guardBytes - used),
        roStart: space(0),
        for (final e in program.constants.entries)
          if (e.key != buildIdSymbol) e.key: space(e.value.length),
        for (final e in program.objects.entries)
          if (!e.value.writable) e.key: space(e.value.bytes.length),
        for (final e in program.tables.entries)
          e.key: space(4 * e.value.length),
        roEnd: space(guardBytes),
        for (final e in program.objects.entries)
          if (e.value.writable) e.key: space(e.value.bytes.length),
        '.pages.tail': space(guardBytes),
      },
      data: {
        for (final e in boot.constants.entries)
          if (e.key != roStart && e.key != roEnd) e.key: e.value,
        _wire: wire,
      },
      externals: {
        ...program.externals,
        ...boot.externals.where((n) => !functions.containsKey(n)),
      },
      libraries: {
        ...program.libraries,
        if (compression)
          'compression_decode_buffer': '/usr/lib/libcompression.dylib',
      },
      weakExternals: program.weakExternals,
      alignment: 16384,
      includesBuildId: program.includesBuildId,
      architecture: program.architecture,
    );
  }
}
