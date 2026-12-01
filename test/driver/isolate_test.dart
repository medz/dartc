@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(8)
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';
import 'isolate_control.dart';
import 'isolate_inbox.dart';
import 'isolate_ports.dart';
import 'isolate_spawning.dart';

/// Checks that the program [source] does what it does officially, also where
/// memory is collected always.
Future<void> _agrees(
  String source, {
  bool aot = false,
  bool checkUnoptimized = false,
  Duration? limit,
  String? expected,
}) async {
  final directory = writeSources({'main.dart': source});
  final path = '${directory.path}/main.dart';
  final local = Host.local!, dart = '$hostSdk/bin/dart';
  final snapshot = '${directory.path}/official';
  if (aot) {
    final build = await Process.run(dart, [
      'compile',
      'exe',
      path,
      '-o',
      snapshot,
    ]);
    expect(build.exitCode, 0, reason: '${build.stderr}');
  }
  final official = aot
      ? await local.run(snapshot, limit: limit)
      : await local.run(dart, arguments: ['run', path], limit: limit);
  expect(official.output, isNotEmpty, reason: official.errors);
  if (expected != null) expect((official.code, official.output), (0, expected));
  final program = '${directory.path}/program';
  for (final host in Host.all) {
    for (final collectsAlways in [false, true]) {
      writeProgram(
        await compileProgram(
          path,
          CompileOptions(
            target: host.target,
            collectsAlways: collectsAlways,
            optimizations: checkUnoptimized && !collectsAlways
                ? const {}
                : const CompileOptions().optimizations,
          ),
        ),
        program,
      );
      final compiled = await host.run(program, limit: limit);
      final reason =
          '${host.target}, collecting always: $collectsAlways\n'
          '${compiled.errors}';
      expect(compiled.output, official.output, reason: reason);
      expect(compiled.code, official.code, reason: reason);
      // The texts of stack traces differ.
      if (official.code == 0) {
        expect(compiled.errors, official.errors, reason: reason);
      }
    }
  }
}

void main() {
  group('dart:isolate', () {
    test('exited isolates release their inboxes', checkInboxMemory);
    test(
      'immediate kill interrupts running Dart',
      () => _agrees(
        interruptProgram,
        checkUnoptimized: true,
        limit: const Duration(seconds: 10),
        expected:
            'killed 0\nkilled 1\nkilled 2\nkilled 3\nkilled 4\nself\n6\n10\n',
      ),
    );
    test(
      'package URIs and spawning by URI in AOT',
      () => _agrees(packageUriProgram, aot: true),
    );
    ({...portPrograms, ...spawningPrograms, ...controlPrograms}).forEach((
      name,
      source,
    ) {
      test(name, () => _agrees(source));
    });
    // official: deserialization can invoke hashCode before the Expando works
    // on the receiver. See #133.
    test('map keys hash through copied Expandos', () async {
      final directory = writeSources({'main.dart': expandoHashedKeys});
      final path = '${directory.path}/main.dart',
          program = '${directory.path}/program';
      for (final host in Host.all) {
        for (final collectsAlways in [false, true]) {
          writeProgram(
            await compileProgram(
              path,
              CompileOptions(
                target: host.target,
                collectsAlways: collectsAlways,
              ),
            ),
            program,
          );
          final run = await host.run(program);
          expect(run.code, 0, reason: run.errors);
          expect(run.output, '20\n');
        }
      }
    });
    // official: sends constants, which `SendPort.send` does not except, such
    // as the root zone.
    test('what dartc does not send', () async {
      final directory = writeSources({'main.dart': _constants});
      final program = '${directory.path}/program';
      for (final host in Host.all) {
        writeProgram(
          await compileProgram(
            '${directory.path}/main.dart',
            CompileOptions(target: host.target),
          ),
          program,
        );
        expect((await host.run(program)).output, 'refused\nrefused\nrefused\n');
      }
    });

    test('an error that nothing listens for', () async {
      final directory = writeSources({'main.dart': uncaughtProgram});
      final path = '${directory.path}/main.dart';
      final program = '${directory.path}/program';
      for (final host in Host.all) {
        writeProgram(
          await compileProgram(path, CompileOptions(target: host.target)),
          program,
        );
        final run = await host.run(program);
        expect(run.output, 'failing\nnull\nmain goes on\n');
        expect(run.code, 0);
        // The trace follows, whose text differs.
        expect(
          run.errors,
          startsWith('Unhandled exception:\nBad state: boom\n#0 '),
        );
      }
    });

    // official: a periodic timer that throws comes no more, though it is
    // active, where errors do not end the isolate.
    test('a periodic timer that throws', () async {
      final directory = writeSources({'main.dart': _periodic});
      final program = '${directory.path}/program';
      for (final host in Host.all) {
        writeProgram(
          await compileProgram(
            '${directory.path}/main.dart',
            CompileOptions(target: host.target),
          ),
          program,
        );
        expect(
          (await host.run(program)).output,
          'Bad state: tick 1\nBad state: tick 2\ntick 3\nexit null\n',
        );
      }
    });
  }, skip: Host.missing);
}

const _constants = r'''
import 'dart:async';
import 'dart:isolate';

@pragma('vm:isolate-unsendable')
class Unsendable {
  const Unsendable();
}

void main() {
  final port = RawReceivePort();
  for (final value in [
    const Unsendable(),
    const [Unsendable()],
    Zone.root,
  ]) {
    try {
      port.sendPort.send(value);
      print('sent');
    } on ArgumentError {
      print('refused');
    }
  }
  port.close();
}
''';

const _periodic = r'''
import 'dart:async';
import 'dart:isolate';

void ticker(SendPort port) {
  // Ticks can be missed, which callbacks are not.
  var calls = 0;
  Timer.periodic(Duration(milliseconds: 10), (timer) {
    calls++;
    if (calls < 3) throw StateError('tick $calls');
    port.send('tick $calls');
    timer.cancel();
  });
}

void main() async {
  final port = ReceivePort();
  final messages = port.asBroadcastStream();
  await Isolate.spawn(
    ticker,
    port.sendPort,
    onError: port.sendPort,
    onExit: port.sendPort,
    errorsAreFatal: false,
  );
  for (var i = 0; i < 3; i++) {
    final message = await messages.first;
    print(message is List ? message[0] : message);
  }
  print('exit ${await messages.first}');
  port.close();
}
''';
