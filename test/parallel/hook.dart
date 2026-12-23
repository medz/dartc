import 'dart:io';

import 'package:hooks/hooks.dart';

import 'loops.dart' show pair;

/// A build hook that computes between the tools that it runs and what it tells.
void main(List<String> arguments) => build(arguments, (input, output) async {
  final root = input.packageRoot;
  Future<void> run(String line) async {
    final arguments = ['-c', 'echo $line >> log'];
    await Process.run('sh', arguments, workingDirectory: root.toFilePath());
    output.dependencies.add(root.resolve(line));
  }

  final size = File.fromUri(root.resolve('size')).readAsStringSync();
  final n = int.parse(size);
  await run('first');
  output.metadata['sum'] = pair(n, n + 1);
  await run('second');
});
