import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

void main() {
  for (final optimize in [false, true]) {
    for (final kind in ['exe', 'object']) {
      for (final used in [true, false]) {
        test(
          '$kind closure access to a throwing initializer, used=$used, MIR=$optimize',
          () async {
            final expression = used ? 'read(() => value)' : '42';
            final imports = kind == 'object'
                ? "import 'dart:ffi';\nimport 'package:dartc/interop.dart';\n"
                : '';
            final entry = kind == 'object'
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
                '--experimental-ssa',
                if (kind == 'object') '--kind=object',
                if (!optimize) '--no-simplify-mir',
                '-o',
                '${work.path}/program',
              ],
              output: StringBuffer(),
              errors: errors,
              sdk: packagedSdkFor,
            );
            expect(status, used ? 1 : 0, reason: '$errors');
            if (used) {
              final line = kind == 'object' ? 3 : 1;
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
