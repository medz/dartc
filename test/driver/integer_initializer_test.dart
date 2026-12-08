import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

void main() {
  for (final optimize in [false, true]) {
    for (final kind in ['exe', 'object', 'static']) {
      for (final (used, ssa) in [(true, true), (false, true), (true, false)]) {
        test(
          '$kind closure access to a throwing initializer, used=$used, SSA=$ssa, MIR=$optimize',
          () async {
            final expression = used ? 'read(() => value)' : '42';
            final imports = kind != 'exe'
                ? "import 'dart:ffi';\nimport 'package:dartc/interop.dart';\n"
                : '';
            final entry = kind != 'exe'
                ? '@Export<Int64 Function()>()\nint inspect() => $expression;'
                : 'void main() => print($expression);';
            final work = writePackageSources({
              'app.dart':
                  '''${imports}int value = initialize();
int initialize() => throw StateError('unbound');
int read(int Function() f) => f();
$entry
''',
            });
            final path = '${work.path}/app.dart', errors = StringBuffer();
            final status = await runCommand(
              [
                path,
                '--target=macos-arm64',
                if (ssa) '--experimental-ssa',
                if (kind != 'exe') '--kind=$kind',
                if (!optimize) '--no-simplify-mir',
                '-o',
                '${work.path}/program',
              ],
              output: StringBuffer(),
              errors: errors,
              sdk: packagedSdkFor,
            );
            expect(status, used && ssa ? 1 : 0, reason: '$errors');
            if (used && ssa) {
              final line = kind != 'exe' ? 3 : 1;
              expect(
                '$errors',
                contains(
                  '$path:$line:13: Not supported yet: initializer of value',
                ),
              );
            }
          },
        );
      }
    }
  }
}
