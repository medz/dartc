import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/lower.dart' show entrySymbol;
import 'package:dartc_compiler/native.dart';
import 'package:test/test.dart';

import '../../tool/src/distribution/boot/page_format.dart';
import '../../tool/src/distribution/lz4_pack.dart';
import '../../tool/src/distribution/page_command.dart';
import '../../tool/src/distribution/page_image.dart';
import '../../tool/src/distribution/page_pack.dart';
import '../support/hosts.dart';

/// The data and function pointers cross from a writable object into the image.
EmittedCode _fixture(Target target) {
  final main = LirSignature([.i64, .ptr], .i64), read = LirSignature([], .i64);
  final b = LirBlock(main.parameters), f = LirBlock();
  final references = b.add(SymbolAddress('references'));
  final data = b.add(Load(.ptr, references));
  final function = b.add(Load(.ptr, references, offset: 8));
  LirValue sum = b.add(CallIndirect(function, read, []));
  for (final i in [0, 1, 3]) {
    final byte = b.add(Load(.u8, data, offset: i * packedPageBytes));
    sum = b.add(IntBinary(.add, sum, byte));
  }
  b.add(Store(.i8, references, sum, offset: 16));
  b.end(Return(b.add(Load(.u8, references, offset: 16))));
  f.end(Return(f.add(ConstInt(5))));
  final code = emitCode(
    LirModule(
      functions: [
        LirFunction(entrySymbol, main, [b]),
        LirFunction('five', read, [f]),
      ],
      data: [LirData('references', List.filled(24, 0), writable: true)],
    ),
    target: target,
  );
  return EmittedCode(
    code.text,
    code.functions,
    code.relocations,
    data: {
      '.coldEngine': Uint8List(16),
      'payload': Uint8List(4 * packedPageBytes)
        ..[0] = 3
        ..[packedPageBytes] = 7
        ..[3 * packedPageBytes] = 11,
    },
    objects: {
      'references': EmittedObject(Uint8List(24), {
        0: 'payload',
        8: 'five',
      }, writable: true),
    },
    architecture: target.architecture,
  );
}

void main() {
  for (final host in Host.all) {
    test(
      'the released page layout restores data on ${host.target.label}',
      () async {
        final work = await Directory('.dart_tool').createTemp('test-pages-');
        final output = await Directory.systemTemp.createTemp('dartc-pages-');
        addTearDown(() => work.delete(recursive: true));
        addTearDown(() => output.delete(recursive: true));
        final target = host.target, code = _fixture(target);
        final wire = await encodePages(
          makePageImage(code),
          {0, 2},
          fast: (bytes) async => packStartup(bytes),
          slow: (bytes) async {
            final file = File.fromUri(work.uri.resolve('data'));
            await file.writeAsBytes(bytes);
            final result = await Process.run('xz', [
              if (target.system != OperatingSystem.macos) '--format=raw',
              '--lzma2',
              '--stdout',
              file.path,
            ], stdoutEncoding: null);
            expect(result.exitCode, 0, reason: result.stderr.toString());
            return Uint8List.fromList(result.stdout as List<int>);
          },
        );
        final executable = File.fromUri(output.uri.resolve('program'));
        final bytes = await linkPagedCommand(
          code,
          target,
          await packagedSdk(target),
          work,
          wire,
        );
        writeOutput(bytes, executable.path, isExecutable: true);
        const expected = (code: 26, output: '', errors: '');
        expect(await host.run(executable.path), expected);
        if (host.isLinux) {
          host.buildLibrary('', '${output.path}/liblzma.so.5');
          final offline = await host.run(
            executable.path,
            environment: {'LD_LIBRARY_PATH': output.path},
          );
          expect(offline, expected);
        }
      },
    );
  }
}
