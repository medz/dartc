import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';

final mac = Platform.isMacOS;
final host = switch (Abi.current()) {
  Abi.macosArm64 => 'macos-arm64',
  Abi.linuxArm64 => 'linux-arm64',
  Abi.linuxX64 => 'linux-x64',
  final other => throw UnsupportedError('$other'),
};
final results = Directory('build/results').absolute;
String hash(String path) =>
    sha256.convert(File(path).readAsBytesSync()).toString();

void check(bool valid, Object detail) {
  if (!valid) throw StateError('$detail');
}

typedef Observation = ({
  int code,
  String out,
  String err,
  Map<String, int> cost,
});

/// Use the repository's wait4 clock unchanged for single-process observations.
Observation observe(
  List<String> args, {
  Map<String, String>? env,
  String timer = 'build/clock',
}) {
  final r = Process.runSync(timer, args, environment: env);
  final message = r.stderr as String;
  final i = message.lastIndexOf('\ndartc-time ');
  check(i >= 0, [args, r.exitCode, message]);
  final stamps = message.substring(i).trim().split(' ').skip(1).map(int.parse);
  return (
    code: r.exitCode,
    out: r.stdout as String,
    err: message.substring(0, i),
    cost: Map.fromIterables([
      'ns',
      'rss',
      'user_us',
      'system_us',
      'minor_faults',
    ], stamps),
  );
}

String tool(List<String> args) {
  final r = Process.runSync(args.first, args.sublist(1));
  check(r.exitCode == 0, [args, r.stderr]);
  return r.stdout as String;
}

Map<String, Object> image(String path) {
  final info = tool(['file', '-b', path]);
  String? member;
  String? members;
  String? format;
  if (path.endsWith('.a')) {
    members = tool(['ar', 't', path]);
    member = members.split('\n').singleWhere((s) => s.endsWith('.o'));
    final r = Process.runSync('ar', ['p', path, member], stdoutEncoding: null);
    check(r.exitCode == 0, r.stderr);
    final obj = File('${File(path).parent.path}/member.o')
      ..writeAsBytesSync(r.stdout as List<int>);
    format = tool(['file', '-b', obj.path]);
  }
  final header = format ?? info;
  check(header.contains(mac ? 'Mach-O' : 'ELF'), header);
  check(
    header.contains(
      mac
          ? 'arm64'
          : host == 'linux-x64'
          ? 'x86-64'
          : 'aarch64',
    ),
    header,
  );
  final sections = tool(['size', mac ? '-m' : '-A', path]);
  final pattern = RegExp(
    mac ? r'Section (?:\(__TEXT, )?__text\)?: (\d+)' : r'^\.text\s+(\d+)',
    multiLine: true,
  );
  final text = pattern
      .allMatches(sections)
      .map((m) => int.parse(m[1]!))
      .fold(0, (int a, int b) => a + b);
  check(text > 0, sections);
  return {
    'file': path,
    'size': File(path).lengthSync(),
    'text': text,
    'sha256': hash(path),
    'format': info,
    'sections': sections,
    if (member != null) ...{
      'members': members!,
      'member': member,
      'memberFormat': format!,
    },
  };
}
