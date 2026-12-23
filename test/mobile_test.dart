@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Apps call the libraries that dartc makes for mobile systems. The tools of
/// the system link them on every host that has the tools. The app also runs with
/// the command in `DARTC_IOS_SIMULATOR`, such as `xcrun simctl spawn booted`,
/// and on the ARM64 device or emulator whose serial number `DARTC_ANDROID` has.
void main() {
  late final Directory work;
  setUpAll(() => work = Directory.systemTemp.createTempSync('dartc-mobile-'));
  tearDownAll(() => work.deleteSync(recursive: true));

  Future<String> tool(
    String name,
    List<String> arguments, [
    Map<String, String>? environment,
  ]) async {
    final run = await Process.run(name, arguments, environment: environment);
    expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    return run.stdout as String;
  }

  Future<String> library(Target to, LibraryKind kind, String extension) async {
    final path = '${work.path}/${to.label}.$extension';
    final label = to.label.replaceAll('_', '-');
    final built = await command([
      'test/mobile/app.dart',
      ...['--kind', kind.name, '--target', label, '--parallel'],
      ...['--header', '${work.path}/app.h', '-o', path],
    ]);
    expect(built, (code: 0, output: '', errors: ''));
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
          // The work of the host must not decide whether a thread starts.
          final observer = '${work.path}/observe.dylib';
          await tool('xcrun', [
            ...['--sdk', sdk, 'clang', '-target', 'arm64-apple-$triple'],
            ...['-dynamiclib', 'test/parallel/observe.c', '-o', observer],
          ]);
          final [name, ...arguments] = run.split(' ');
          expect(
            await tool(
              name,
              [...arguments, app],
              {
                'SIMCTL_CHILD_DYLD_INSERT_LIBRARIES': observer,
                'SIMCTL_CHILD_TEST_CPUS': '2',
              },
            ),
            _output('ios ios_arm64 8 true false'),
          );
        });
      }
    }
  }, testOn: 'mac-os');

  final ndk = Platform.environment['ANDROID_NDK_ROOT'];
  group('Android', () {
    late final tools = Directory('$ndk/toolchains/llvm/prebuilt')
        .listSync()
        .single
        .path;
    for (final (to, processor) in [
      (Target.androidArm64, 'aarch64'),
      (Target.androidX64, 'x86_64'),
    ]) {
      final compiler = '$processor-linux-android30-clang';
      for (final (kind, extension) in [
        (LibraryKind.object, 'o'),
        (LibraryKind.static, 'a'),
        (LibraryKind.shared, 'so'),
      ]) {
        test('an app links the ${kind.name} library for ${to.label}', () async {
          final code = await library(to, kind, extension);
          final app = '${work.path}/app-${to.label}-$extension';
          await tool('$tools/bin/$compiler', [
            ...['-Wall', '-Werror', '-iquote', work.path],
            ...['test/mobile/app.c', code, '-o', app],
          ]);
          if (kind == .shared) {
            final facts = await tool('$tools/bin/llvm-readelf', ['-dlW', code]);
            // Android 15 has pages of 16 KiB on some devices.
            final loads = RegExp(r'^  LOAD .* (0x\w+)$', multiLine: true);
            expect({for (final m in loads.allMatches(facts)) m[1]}, {'0x4000'});
            final needed = RegExp(r'\(NEEDED\).*\[(.*)\]');
            expect(
              {for (final m in needed.allMatches(facts)) m[1]},
              {'libc.so', 'libdl.so'},
            );
          }
          final device = Platform.environment['DARTC_ANDROID'];
          if (to != .androidArm64 || device == null) return;
          final watcher = '${work.path}/watcher';
          await tool('$tools/bin/$compiler', [
            ...['test/parallel/linux.c', '-o', watcher],
          ]);
          const place = '/data/local/tmp';
          Future<String> adb(List<String> arguments) =>
              tool('adb', ['-s', device, ...arguments]);
          await adb(['push', watcher, app, code, place]);
          String name(String path) => path.split('/').last;
          final told = await adb([
            'shell',
            'cd $place && TEST_CPUS=4 LD_LIBRARY_PATH=. '
                './watcher ./${name(app)} 2>&1',
          ]);
          final joined = RegExp(r'^joined .*\n', multiLine: true);
          expect(joined.allMatches(told), hasLength(1));
          expect(
            told.replaceAll(joined, ''),
            _output('android android_arm64 8 false true', counted: 0),
          );
        });
      }
    }
  }, skip: ndk == null ? 'ANDROID_NDK_ROOT is not set' : false);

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

/// The calls that depend on each other start no thread, and the others do. The
/// app has [counted] whether it saw one.
String _output(String system, {int counted = 1}) =>
    '$system false false\n903\n1000\n1 1\n3 0 13 $counted\n';
