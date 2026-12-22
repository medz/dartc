@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Apps call the libraries that dartc makes for mobile systems. The tools of
/// the system link them on every host that has the tools. The app also runs with
/// the command in `DARTC_IOS_SIMULATOR`, such as `xcrun simctl spawn booted`.
void main() {
  late final Directory work;
  setUpAll(() => work = Directory.systemTemp.createTempSync('dartc-mobile-'));
  tearDownAll(() => work.deleteSync(recursive: true));

  Future<String> tool(String name, List<String> arguments) async {
    final run = await Process.run(name, arguments);
    expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    return run.stdout as String;
  }

  Future<String> library(Target to, LibraryKind kind, String extension) async {
    final path = '${work.path}/${to.label}.$extension';
    final label = to.label.replaceAll('_', '-');
    final built = await command([
      'test/mobile/app.dart',
      ...['--kind', kind.name, '--target', label, '--parallel'],
      ...['--header', '${work.path}/app.h', '--report-backend', '-o', path],
    ]);
    expect(built, (code: 0, output: 'backend=ssa target=$label\n', errors: ''));
    return path;
  }

  group('iOS', () {
    for (final (to, sdk, triple, platform) in [
      (Target.iosArm64, 'iphoneos', 'ios16', 2),
      (Target.iosSimulatorArm64, 'iphonesimulator', 'ios16-simulator', 7),
    ]) {
      for (final (kind, extension) in [
        (LibraryKind.object, 'o'),
        (LibraryKind.static, 'a'),
      ]) {
        test('an app links the ${kind.name} library for ${to.label}', () async {
          final code = await library(to, kind, extension);
          expect(
            await tool('xcrun', ['otool', '-l', code]),
            contains(' platform $platform\n'),
          );
          final app = '${work.path}/app-${to.label}-$extension';
          await tool('xcrun', [
            ...['--sdk', sdk, 'clang', '-Wall', '-Werror'],
            ...['-target', 'arm64-apple-$triple', '-iquote', work.path],
            ...['test/mobile/app.c', code, '-o', app],
          ]);
          final run = Platform.environment['DARTC_IOS_SIMULATOR'];
          if (to != .iosSimulatorArm64 || run == null) return;
          expect(
            await tool(run.split(' ').first, [...run.split(' ').skip(1), app]),
            _output('ios ios_arm64 8 true false'),
          );
        });
      }
    }
  }, testOn: 'mac-os');

  test('an output that a mobile system has not is refused', () async {
    for (final (kind, told) in [
      ('exe', 'dartc makes no executable for ios_arm64.\n'),
      ('shared', 'dartc makes no shared library for ios_arm64.\n'),
    ]) {
      final refused = await command([
        'test/mobile/app.dart',
        ...['--kind', kind, '--target', 'ios-arm64'],
        ...['-o', '${work.path}/none'],
      ]);
      expect((refused.code, refused.errors), (64, told));
      expect(File('${work.path}/none').existsSync(), isFalse);
    }
  });
}

/// The calls that depend on each other start no thread, and the others do.
String _output(String system) => '$system false false\n903\n1000\n3 0 13 1\n';
