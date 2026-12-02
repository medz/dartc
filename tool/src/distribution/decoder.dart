import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';

/// Compiles the standalone raw decoder against the same SDK as the release.
/// The caller supplies a work directory inside the compiler's pub workspace.
Future<LirModule> compileResourceDecoder(
  Target target,
  SdkSources sdk,
  String source,
  Directory work,
) async {
  final directory = '${sdk.root}/lib/_heap';
  final files = {
    ...sdk.files,
    '${sdk.root}/lib/ffi/lzma2.dart':
        "export 'dart:_heap/lzma2.dart' show lzDecode;",
    '$directory/lzma2.dart': source,
    '$directory/memory.dart': """
export 'dart:_heap/machine.dart' show load8, load32, load64, store8, store32, store64;
export 'dart:_heap/objects.dart' show load16, store16;
""",
  };
  final folder = await work.createTemp('resource-decoder-');
  try {
    final entry = File.fromUri(folder.uri.resolve('entry.dart'));
    await entry.writeAsString(_entry);
    final program = await loadProgram(
      entry.path,
      sdk: SdkSources(
        files,
        sdk.names,
        assets: sdk.assets,
        declared: sdk.declared,
      ),
    );
    final module = translateLibrary(program, target: target).module;
    final optimized = optimizeProgram(
      module,
      enabled: CompileOptions(target: target).optimizations,
    );
    final machine = lowerProgram(
      optimized,
      system: target.system,
      foldsLir: true,
    );
    return _beforeIsolate(machine);
  } finally {
    await folder.delete(recursive: true);
  }
}

const _entry = '''
import 'dart:ffi';
import 'dart:ffi/lzma2.dart';
import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64, Int64, Int64, Int64)>(symbol: 'decode')
int entry(int src, int end, int dst, int limit, int scratch) =>
    lzDecode(src, end, dst, limit, scratch);
''';

/// Only acyclic calls and raw integer or pointer operations run before the
/// runtime has a stack limit, managed allocation, and exception handlers.
LirModule _beforeIsolate(LirModule module) {
  final bodies = {for (final f in module.functions) f.name: f};
  final output = <String, LirFunction>{};
  final active = <String>{};
  void walk(String name) {
    if (output.containsKey(name)) return;
    final f = bodies[name];
    if (f == null || !active.add(name)) {
      throw StateError(
        'Resource decoder calls an external or recursive function $name.',
      );
    }
    if (f.signature.parameters.any((p) => p != LirType.i64) ||
        f.signature.result == LirType.ref) {
      throw StateError('Managed resource decoder signature for $name.');
    }
    for (final block in f.blocks) {
      for (final value in block.instructions) {
        if (value is Call) {
          walk(value.symbol);
        } else if (value is LirCall ||
            value is SymbolAddress ||
            value.type == LirType.ref) {
          throw StateError(
            'Unsupported instruction in the resource decoder $name: $value.',
          );
        }
      }
      if (block.terminator is Invoke) {
        throw StateError('The resource decoder $name can throw.');
      }
    }
    active.remove(name);
    output[name] = LirFunction(name, f.signature, f.blocks);
  }

  walk(bodies.keys.singleWhere((name) => name.endsWith('.lzDecode')));
  return LirModule(functions: output.values);
}
