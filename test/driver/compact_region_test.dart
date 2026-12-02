import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:test/test.dart';

import '../../tool/src/compact/archive.dart';
import '../../tool/src/compact/compiler.dart';
import '../../tool/src/compact/identity.dart';
import '../../tool/src/compact/plan.dart';
import '../../tool/src/compact/profile.dart';
import '../../tool/src/compact/region_addresses.dart';
import '../../tool/src/compact/sdk.dart';
import '../support/compiler.dart';
import '../support/hosts.dart';

void main() {
  test('a raw address used after a cold region keeps its boundary native', () {
    final entry = LirBlock([.ref]), cold = LirBlock(), exit = LirBlock();
    final bits = entry.add(Convert(.refToInt, entry.parameters.single));
    entry.end(Jump(LirEdge(cold)));
    cold.end(Jump(LirEdge(exit)));
    exit.end(Return(exit.add(Convert(.intToRef, bits))));
    final f = LirFunction('roundTrip', LirSignature([.ref], .ref), [
      entry,
      cold,
      exit,
    ]);
    expect(RegionAddresses(f).canEnter(cold), isFalse);
  });

  for (final host in Host.all) {
    test(
      'an outlined handler keeps a live object on ${host.target.label}',
      () async {
        final directory = writeSources({'main.dart': _source});
        final entry = '${directory.path}/main.dart';
        final target = host.target;
        final options = CompileOptions(
          target: target,
          collectsAlways: true,
          optimizations: {},
        );
        final sdk = compactSdk(
          await packagedSdk(target),
          Directory('src/sdk/compact'),
        );
        final c = await lowerCompiler(entry, sdk, options, standalone: true);
        final name = c.members.entries
            .singleWhere((e) => e.value == '#choose')
            .key;
        final index = c.module.functions.indexWhere((f) => f.name == name);
        final choose = c.module.functions[index];
        final branch = choose.entry.terminator! as Branch;
        final start = c.layout.functions[index].start;
        // Train only the direct return. Both arms of the try are held out.
        final visits = Uint64List(c.layout.blocks);
        visits[start] = 1;
        visits[start + choose.blocks.indexOf(branch.ifTrue.target)] = 1;
        final profile = PortableProfile.capture(c.layout, BlockProfile(visits));
        final plan = placeCompiler(
          c,
          target,
          [profile],
          budget: 1 << 30,
          reserved: 0,
        );
        final helpers = plan.compiler.module.functions
            .where((f) => f.name.startsWith('$name::region.'))
            .toList();
        expect(helpers, hasLength(1));
        expect(
          helpers.single.blocks.any((b) => b.terminator is Invoke),
          isTrue,
        );
        final archive = CompactArchive();
        final methods = archive.add(plan.compiler.module, {
          helpers.single.name,
        });
        final code = plan.compiler.emit(
          archive,
          methods,
          archive.bodyPool(),
          sdk,
          target,
        );
        final path = '${directory.path}/program';
        writeProgram(linkProgram(code, entry, options), path);
        final run = await host.run(path);
        expect((run.code, run.errors, run.output), (0, '', '40\n41\n42\n'));
      },
    );
  }
}

const _source = '''
final class Item(final int value);
final class Failure();
WeakReference<Item>? witness;
Item? sink;

void churn(Object signal) {
  for (var i = 0; i < 12; i++) {
    sink = Item(i);
  }
  if (signal is Failure) throw signal;
}

int choose(Item item, Object? signal) {
  if (signal == null) return item.value;
  try {
    churn(signal);
  } on Failure {
    return identical(witness!.target, item) ? item.value + 1 : -1;
  }
  return identical(witness!.target, item) ? item.value + 2 : -1;
}

int run(Object? signal) {
  final item = Item(40);
  witness = WeakReference(item);
  return choose(item, signal);
}

void main() {
  print(run(null));
  print(run(Failure()));
  print(run(Object()));
}
''';
