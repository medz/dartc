import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:test/test.dart';

import '../../tool/src/compact/archive.dart';
import '../../tool/src/compact/compiler.dart';
import '../../tool/src/compact/sdk.dart';
import '../../tool/src/distribution/startup_inlines.dart';
import '../../tool/src/distribution/startup_methods.dart';
import '../support/compiler.dart';

void main() {
  test('an inlined source call can have a separate target entry', _inlined);

  test(
    'startup tracing preserves roots and projects reordered cold entries',
    () async {
      final work = writeSources({
        'main.dart': '''
class Item(final int value);
Item make(int value) => Item(value);
int next(int value) => Item(increment(value)).value;
int increment(int value) => value + 1;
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
      final order = await trainStartupMethods(
        compiler,
        methods,
        archive,
        sdk,
        target,
        work,
      );
      final original = methods.functions.keys.toList();
      expect(order.names, [members['#make'], members['#next']]);
      final reversed = HostCode()
        ..functions.addEntries(methods.functions.entries.toList().reversed);
      final projected = startupMethodsFor(compiler, reversed, order);
      final other = HostCode()..functions[members['#increment']!] = (0, 0, 0);
      final nativeOnHost = startupMethodsFor(compiler, other, order);

      for (final (i, run) in order.workloads.indexed) {
        expect(run.map((n) => original[n]), order.names);
        expect(nativeOnHost[i], [0]);
        expect(
          projected[i].map((n) => reversed.functions.keys.elementAt(n)),
          order.names,
        );
      }
    },
    skip: hostTarget == null,
  );
}

void _inlined() {
  final sig = LirSignature([]);
  LirFunction caller(String symbol, List<(String, LirPlace)> calls) {
    final block = LirBlock();
    for (final (name, place) in calls) {
      block.add(Call(name, sig, [])..place = place);
    }
    block.end(Return());
    return LirFunction(symbol, sig, [block]);
  }

  final call = LirPlace('read', 'shared.dart', 12);
  final host = CompactCompiler(
    LirModule(
      functions: [
        caller('entry', [('systemCall', LirPlace('get', 'mac.dart', 8, call))]),
        caller('shared', []),
      ],
    ),
    {'shared': 'dart:io#common'},
    {},
    true,
  );
  final target = CompactCompiler(
    LirModule(
      functions: [
        caller('entry', [
          ('first', call),
          ('second', LirPlace('read', 'shared.dart', 13)),
          ('third', LirPlace('read', 'other.dart', 12)),
        ]),
        caller('first', [('os', call), ('shared2', call)]),
        caller('os', [('first', call)]),
        for (final symbol in ['second', 'third', 'shared2']) caller(symbol, []),
      ],
    ),
    {
      for (final n in ['first', 'second', 'third']) n: 'dart:io#get',
      'os': 'dart:io#targetOnly',
      'shared2': 'dart:io#common',
    },
    {},
    true,
  );
  final methods = HostCode()
    ..functions.addAll({for (final n in target.members.keys) n: (0, 0, 0)});
  final inlines = StartupInlines(host, [
    ['entry'],
    [],
  ]);
  expect(inlines.project(target, methods, [[], []]), [
    [0, 3],
    [],
  ]);
}
