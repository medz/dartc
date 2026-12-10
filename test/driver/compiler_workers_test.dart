@TestOn('mac-os')
@Tags(['native', 'smoke'])
@Timeout.factor(6)
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _fixture = 'test/driver/workers';
const _inputs = [
  '3',
  '4',
  '-6',
  '2',
  '0',
  '0',
  '9223372036854775807',
  '1',
  '-9223372036854775808',
  '-1',
];
const _output = '10 11\n-10 2\n0 0\n-1 1\n-1 9223372036854775806\n';

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    test(
      'the same C host calls objects built by one and two workers',
      () async {
        final work = writeSources({});
        final object = File('${work.path}/workers.o');
        final header = File('${work.path}/workers.h');
        final sources = {
          for (final name in ['exports', 'choice', 'offset'])
            '$name.dart': File('$_fixture/$name.dart').readAsStringSync(),
        };
        final roots = [
          for (final _ in [1, 2]) writePackageSources(sources),
        ];
        Future<void> cc(List<String> args) async {
          final result = await host.compileC(args, work.path);
          expect(result.code, 0, reason: result.errors);
        }

        for (final optimized in [false, true]) {
          Digest? reference;
          for (final workers in [1, 2, if (optimized) null]) {
            final root = roots[workers == 2 ? 1 : 0];
            final required = {
              for (final (file, name) in [
                ('exports', 'shifted'),
                ('exports', 'chosen'),
                ('choice', 'choose'),
                ('offset', 'twicePlus'),
              ])
                (library: '${root.uri.resolve('$file.dart')}', name: name),
            };
            final seen = <String?>{};
            final made = await compileLibrary(
              '${root.path}/exports.dart',
              .object,
              name: object.path,
              options: CompileOptions(
                target: host.target,
                experimentalSsa: true,
                workers: workers,
                optimizations: optimized ? {...Optimization.values} : {},
              ),
              ssaContract: SsaObjectContract(
                requiredBodies: required,
                onBatch: (worker, fragments) {
                  if (fragments.isNotEmpty) seen.add(worker);
                },
              ),
            );
            expect(seen, {
              for (var i = 1; i <= (workers ?? 1); i++) 'dartc-worker-$i',
            });
            final hash = sha256.convert(made.bytes);
            reference ??= hash;
            expect(hash, reference);
            expect(made.bytes.length, optimized ? 448 : 456);
            if (!header.existsSync()) {
              header.writeAsStringSync(made.header);
              await cc([
                '-Wall',
                '-Werror',
                '-I.',
                '-c',
                File('$_fixture/caller.c').absolute.path,
                '-o',
                'host.o',
              ]);
            }
            expect(made.header, header.readAsStringSync());
            object.writeAsBytesSync(made.bytes);
            await cc(['host.o', 'workers.o', '-o', 'caller']);
            final run = await host.run(
              '${work.path}/caller',
              arguments: _inputs,
            );
            expect(run.code, 0, reason: run.errors);
            expect(run.output, _output);
          }
        }
      },
    );
  }
}
