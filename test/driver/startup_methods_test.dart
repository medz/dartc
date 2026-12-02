import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../../tool/src/compact/archive.dart';
import '../../tool/src/compact/compiler.dart';
import '../../tool/src/compact/sdk.dart';
import '../../tool/src/distribution/startup_methods.dart';
import '../support/compiler.dart';

void main() {
  test(
    'startup tracing preserves roots and projects reordered cold entries',
    () async {
      final work = writeSources({
        'main.dart': '''
class Item(final int value);
Item make(int value) => Item(value);
int next(int value) => Item(value + 1).value;
void main(List<String> arguments) {
  final first = make(arguments.length);
  final second = next(arguments.length);
  if (first.value + 1 != second || next(2) != 3) throw StateError('lost value');
}
''',
      });
      final target = hostTarget!;
      final sdk = compactSdk(
        await packagedSdk(target),
        Directory('src/sdk/compact'),
      );
      final compiler = await lowerCompiler(
        File.fromUri(work.uri.resolve('main.dart')).path,
        sdk,
        CompileOptions(target: target, collectsAlways: true, optimizations: {}),
        standalone: true,
      );
      final members = {
        for (final e in compiler.members.entries) e.value: e.key,
      };
      final archive = CompactArchive();
      final methods = archive.add(compiler.module, {
        members['#make']!,
        members['#next']!,
      });
      final code = compiler.emit(
        archive,
        methods,
        archive.bodyPool(),
        sdk,
        target,
      );
      final order = await trainStartupMethods(
        code,
        compiler,
        methods,
        target,
        work,
      );
      final original = methods.functions.keys.toList();
      expect(order.names, [members['#make'], members['#next']]);
      final reversed = HostCode()
        ..functions.addEntries(methods.functions.entries.toList().reversed);
      final projected = startupMethodsFor(compiler, reversed, order);
      for (final (i, run) in order.workloads.indexed) {
        expect(run.map((n) => original[n]), order.names);
        expect(
          projected[i].map((n) => reversed.functions.keys.elementAt(n)),
          order.names,
        );
      }
    },
    skip: hostTarget == null,
  );
}
