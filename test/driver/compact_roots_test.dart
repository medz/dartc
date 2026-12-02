import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../../tool/src/compact/archive.dart';
import '../../tool/src/compact/compiler.dart';
import '../../tool/src/compact/sdk.dart';
import '../support/compiler.dart';

void main() {
  test('compact calls preserve live references and source frames', () async {
    final directory = writeSources({'main.dart': _source});
    final source = '${directory.path}/main.dart';
    final target = hostTarget!;
    final options = CompileOptions(
      target: target,
      collectsAlways: true,
      optimizations: {},
    );
    final sdk = compactSdk(
      await packagedSdk(target),
      Directory('src/sdk/compact'),
    );
    final compiler = await lowerCompiler(
      source,
      sdk,
      options,
      standalone: true,
    );
    const names = {'#forward', '#consume', '#discard', '#first', '#second'};
    final cold = {
      for (final entry in compiler.members.entries)
        if (names.contains(entry.value)) entry.key,
    };
    expect(cold, hasLength(names.length));
    final archive = CompactArchive();
    final host = archive.add(compiler.module, cold);
    final twins = [
      for (final name in ['#first', '#second'])
        host.functions[compiler.members.entries
            .singleWhere((e) => e.value == name)
            .key]!,
    ];
    expect(twins.first.$1, twins.last.$1);
    expect(twins.first.$3, isNot(twins.last.$3));
    final code = compiler.emit(archive, host, archive.bodyPool(), sdk, target);
    final program = '${directory.path}/program';
    writeProgram(linkProgram(code, source, options), program);
    final result = Process.runSync(program, []);
    expect((result.exitCode, result.stderr), (0, ''));
    final lines = (result.stdout as String).trim().split('\n');
    expect(lines.take(3), ['114', '94', '104']);
    for (final (i, name) in ['first', 'second'].indexed) {
      final line =
          _source
              .split('\n')
              .indexWhere((s) => s.startsWith('StackTrace $name(')) +
          1;
      expect(
        lines[3 + i],
        matches(RegExp('^#0\\s+$name \\(file:.*:$line\\)\$')),
      );
    }
  }, skip: hostTarget == null);
}

const _source = '''
final class Item(final int n);
final class Failure(final int n);
WeakReference<Item>? witness;
Object? sink;

Item born(int n) {
  final item = Item(n);
  witness = WeakReference(item);
  return item;
}

void churn(int n) {
  for (var i = 0; i < 16; i++) {
    sink = Item(n + i);
  }
  if (n < 0) throw Failure(n);
}

int consume(Item item, int n) {
  try {
    churn(n);
  } on Failure catch (e) {
    return identical(item, witness!.target) ? item.n + e.n : -1;
  }
  return identical(item, witness!.target) ? item.n + n : -1;
}

int forward(int n) => consume(born(100 + n), n);

int drop(Item item, int n) {
  final before = item.n;
  for (var i = 0; i < n; i++) {
    try {
      churn(n + i);
    } on Failure catch (e) {
      return e.n;
    }
  }
  return witness!.target == null ? before : -before;
}

int discard(int n) {
  try {
    return drop(born(100 + n), n);
  } on Failure catch (e) {
    return e.n;
  }
}

StackTrace first() => StackTrace.current;
StackTrace second() => StackTrace.current;

void main() {
  print(forward(7));
  print(forward(-3));
  print(discard(4));
  print(first().toString().split('\\n').first);
  print(second().toString().split('\\n').first);
}
''';
