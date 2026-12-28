import 'dart:io';

/// The command by which [dartc] builds. One from before there were commands
/// takes none.
List<String> buildCommandOf(String dartc) {
  final help = Process.runSync(dartc, ['build', '--help']).stdout as String;
  return [if (help.contains('Usage: dartc build ')) 'build'];
}
