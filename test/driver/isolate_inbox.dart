import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _stats = r'''
#ifdef __APPLE__
#include <malloc/malloc.h>
long long bytes(void) {
  malloc_statistics_t info;
  malloc_zone_statistics(NULL, &info);
  return info.size_in_use;
}
#else
#include <malloc.h>
long long bytes(void) { return mallinfo2().uordblks; }
#endif
''';

const _program = r'''
import 'dart:ffi';
import 'dart:isolate';

Future<void> batch(int count, SendPort expired) async {
  for (var i = 0; i < count; i++) {
    final answer = await Isolate.run(() {
      expired.send(i);
      return i;
    });
    if (answer != i) throw StateError('wrong destination');
  }
}

Future<void> main(List<String> args) async {
  final bytes = DynamicLibrary.open(args.single)
      .lookupFunction<Int64 Function(), int Function()>('bytes');
  final old = await Isolate.run(() => RawReceivePort().sendPort);
  await batch(512, old);
  final warm = bytes();
  await batch(1024, old);
  print(bytes() - warm);
}
''';

Future<void> checkInboxMemory() async {
  final directory = writeSources({'main.dart': _program}).path;
  for (final host in Host.all) {
    final library = '$directory/stats';
    await host.buildLibrary(_stats, library);
    final program = '$directory/program';
    writeProgram(
      await compileProgram(
        '$directory/main.dart',
        CompileOptions(target: host.target),
      ),
      program,
    );
    final result = await host.run(program, arguments: [library]);
    expect((result.code, result.errors), (0, ''), reason: '${host.target}');
    // A retained inbox per isolate grew by 128 KiB. Allow the allocator's
    // warmed thread caches and unrelated allocations up to half of that.
    expect(
      int.parse(result.output.trim()),
      lessThan(64 * 1024),
      reason: '${host.target}',
    );
  }
}
