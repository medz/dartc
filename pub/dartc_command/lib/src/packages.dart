import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'options.dart';

/// Does what a command about packages asks for, and tells [output] what changed.
Future<void> changePackages(Arguments given, StringSink output) async {
  final Arguments(:command, sources: names) = given;
  if (command == .install && names.isNotEmpty) {
    throw given.error('To add a package, run "dartc add ${names.first}".');
  }
  if (names.isEmpty && (command == .add || command == .remove)) {
    throw given.error('Name a package, such as http.');
  }
  final goesBeyond = given.has(.latest);
  final outcome = await getPackages(
    Directory.current.path,
    language: StandardLibraries.language,
    needsLock: given.has(.locked),
    change: switch (command) {
      .add => Change(added: names, isDev: given.has(.dev)),
      .remove => Change(removed: names),
      .update => Change(updated: names, goesBeyond: goesBeyond),
      _ => const Change(),
    },
  );
  final Outcome(:lines, :newer) = outcome;
  if (command == .install) return _tell(outcome, output);
  if (lines.isEmpty && command == .update) {
    lines.add('Nothing newer fits${goesBeyond ? '' : ' pubspec.yaml'}.');
  }
  lines.forEach(output.writeln);
  newer.forEach(output.writeln);
  if (newer.isNotEmpty && !goesBeyond) {
    output.writeln('To go beyond pubspec.yaml: dartc update --latest');
  }
}

/// The directory of the package around the current one, if there is one.
String? get projectHere => Workspace.packageAround(Directory.current.path);

/// Installs the packages that the program at [source] needs, unless they are
/// there, and tells [output]. Machines that check a project do not change its
/// lock file.
Future<void> installFor(String source, StringSink output) async {
  // It is compiled as what a link leads to. Tests have no program yet.
  final file = File(source);
  final directory = File(
    file.existsSync() ? file.resolveSymbolicLinksSync() : file.absolute.path,
  ).parent.path;
  if (isConfigured(directory)) return;
  final outcome = await getPackages(
    directory,
    language: StandardLibraries.language,
    keepsLock: Platform.environment.containsKey('CI'),
  );
  final isNews = outcome.isFirst && outcome.count > 0;
  if (isNews || outcome.lines.isNotEmpty) _tell(outcome, output);
}

void _tell(Outcome outcome, StringSink output) {
  if (!outcome.isFirst) outcome.lines.forEach(output.writeln);
  output.writeln(outcome.total);
}
