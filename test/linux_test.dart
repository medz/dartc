@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  if (!Platform.isLinux) return;

  // Inspect the compiler's file before a surrounding C program supplies
  // its own libc, loader or thread library. The library suite also enters
  // these exports from C through the host linker and through dlopen.
  for (final kind in ['exe', 'object', 'static', 'shared']) {
    test('Linux $kind owns its runtime symbols', () async {
      final work = Directory.systemTemp.createTempSync('dartc-elf-');
      addTearDown(() => work.deleteSync(recursive: true));
      final executable = kind == 'exe';
      final file = '${work.path}/program';
      for (final strict in [false, true]) {
        final built = await command([
          if (executable)
            'test/parallel/shutdown.dart'
          else
            'test/library/steps.dart',
          '--kind',
          kind,
          if (executable) '--parallel=auto',
          if (strict) '--only-ssa',
          '--report-backend',
          '--symbols',
          '-o',
          file,
        ]);
        expect(built.code, 0, reason: built.errors);
        expect(built.output, startsWith('backend=ssa '));
        final elf = await Process.run(
          'readelf',
          ['-Wlds', file],
          environment: {'LC_ALL': 'C'},
        );
        expect(elf.exitCode, 0, reason: '${elf.stderr}');
        final headers = elf.stdout as String;
        expect(headers, contains('Symbol table'));
        expect(headers, isNot(contains('INTERP')));
        expect(headers, isNot(contains('(NEEDED)')));
        // The unnamed null entry is mandatory in every ELF symbol table.
        expect(headers, isNot(matches(RegExp(r'\bUND[ \t]+\S'))));
        if (executable) {
          expect(headers, matches(RegExp(r'GNU_STACK[^\n]+\bRW\b')));
          final result = (await runTestProgram(
            file,
            arguments: ['24000000', '24000001', '7'],
          ))!;
          expect(result, (exitCode: 0, stdout: '1954913424\n7\n', stderr: ''));
        }
      }
    });
  }
}
