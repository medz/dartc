import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../../tool/src/compact/archive.dart';
import '../../tool/src/compact/compiler.dart';
import '../../tool/src/compact/sdk.dart';
import '../support/compiler.dart';

void main() {
  test('compact calls transfer precise roots on return and throw', () async {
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
    const names = {'#forward', '#consume', '#discard'};
    final cold = {
      for (final entry in compiler.members.entries)
        if (names.contains(entry.value)) entry.key,
    };
    expect(cold, hasLength(names.length));
    final archive = CompactArchive();
    final host = archive.add(compiler.module, cold);
    final code = compiler.emit(archive, host, archive.bodyPool(), sdk, target);
    final program = '${directory.path}/program';
    writeProgram(linkProgram(code, source, options), program);
    final result = Process.runSync(program, []);
    expect(
      (result.exitCode, result.stderr, result.stdout),
      (0, '', '114\n94\n104\n'),
    );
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

void main() {
  print(forward(7));
  print(forward(-3));
  print(discard(4));
}
''';
