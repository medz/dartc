@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Apps call the libraries that dartc makes for mobile systems. The tools of
/// the system link them on every host that has the tools. The app also runs with
/// the command in `DARTC_IOS_SIMULATOR`, such as `xcrun simctl spawn booted`,
/// and on the device or emulator whose serial number `DARTC_ANDROID` has.
void main() {
  late final Directory work;
  setUpAll(() => work = Directory.systemTemp.createTempSync('dartc-mobile-'));
  SecureServerSocket? listening;
  tearDownAll(() async {
    await listening?.close();
    work.deleteSync(recursive: true);
  });

  Future<String> tool(
    String name,
    List<String> arguments, [
    Map<String, String>? environment,
  ]) async {
    final run = await Process.run(name, arguments, environment: environment);
    expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    return run.stdout as String;
  }

  /// A server for the apps, whose certificate nobody signed.
  late final server = () async {
    await tool('openssl', [
      ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '9'],
      ...['-subj', '/CN=localhost', '-keyout', '${work.path}/key.pem'],
      ...['-out', '${work.path}/certificate.pem'],
    ]);
    final server = listening = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChain('${work.path}/certificate.pem')
        ..usePrivateKey('${work.path}/key.pem'),
    );
    // Whoever refuses the certificate ends the connection.
    server.listen(
      (socket) => (socket..write('secret')).close().ignore(),
      onError: (Object _) {},
    );
    return server.port;
  }();

  Future<String> library(
    Target to,
    LibraryKind kind,
    String extension, {
    String? name,
  }) async {
    final path = '${work.path}/${name ?? to.label}.$extension';
    final label = to.label.replaceAll('_', '-');
    final header = '${work.path}/app.h';
    await keptOutputs(
      // A shared library holds the name of its file.
      ['mobile', label, kind.name, File(path).uri.pathSegments.last],
      'test/mobile/app.dart',
      [path, header],
      () async {
        final built = await command([
          'test/mobile/app.dart',
          ...['--emit', kind.name, '--target', label],
          ...['--header', header, '-o', path],
        ]);
        expect(built, (code: 0, output: '', errors: ''));
      },
    );
    return path;
  }

  group(
    'iOS',
    () {
      for (final (to, sdk, triple, platform) in [
        (Target.iosArm64, 'iphoneos', 'ios16', 2),
        (Target.iosSimulatorArm64, 'iphonesimulator', 'ios16-simulator', 7),
      ]) {
        for (final (kind, extension) in [
          (LibraryKind.object, 'o'),
          (LibraryKind.static, 'a'),
        ]) {
          test(
            'an app links the ${kind.name} library for ${to.label}',
            () async {
              final code = await library(to, kind, extension);
              if (preparing) return;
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
                  [...arguments, app, '${await server}'],
                  {
                    'SIMCTL_CHILD_DYLD_INSERT_LIBRARIES': observer,
                    'SIMCTL_CHILD_TEST_CPUS': '2',
                  },
                ),
                _output('ios ios_arm64 8 true false'),
              );
            },
          );
        }
      }
    },
    testOn: preparing ? null : 'mac-os',
    skip: preparing && target.system != .macos,
  );

  final ndk = Platform.environment['ANDROID_NDK_ROOT'];
  final sdk = Platform.environment['ANDROID_HOME'];
  final device = Platform.environment['DARTC_ANDROID'];
  group('Android', () {
    Future<String> adb(List<String> arguments) =>
        tool('adb', ['-s', device!, ...arguments]);
    late final processorOfDevice = adb([
      'shell',
      'getprop',
      'ro.product.cpu.abi',
    ]);
    Future<bool> runs(String abi) async =>
        device != null && (await processorOfDevice).trim() == abi;
    late final tools = Directory('$ndk/toolchains/llvm/prebuilt')
        .listSync()
        .single
        .path;
    for (final (to, processor, abi) in [
      (Target.androidArm64, 'aarch64', 'arm64-v8a'),
      (Target.androidX64, 'x86_64', 'x86_64'),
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
          if (!await runs(abi)) return;
          final watcher = '${work.path}/watcher';
          await tool('$tools/bin/$compiler', [
            ...['test/parallel/linux.c', '-o', watcher],
          ]);
          const place = '/data/local/tmp';
          await adb(['push', watcher, app, code, place]);
          String name(String path) => path.split('/').last;
          final port = await server;
          await adb(['reverse', 'tcp:$port', 'tcp:$port']);
          final told = await adb([
            'shell',
            'cd $place && TEST_CPUS=4 LD_LIBRARY_PATH=. '
                './watcher ./${name(app)} $port 2>&1',
          ]);
          final joined = RegExp(r'^joined .*\n', multiLine: true);
          expect(joined.allMatches(told), hasLength(1));
          expect(
            told.replaceAll(joined, ''),
            _output('android ${to.label} 8 false true', counted: 0),
          );
        });
      }

      test('Java calls the library that an app holds for $abi', () async {
        const sources = 'test/mobile/android';
        final parts = '${work.path}/$abi';
        final libraries = '$parts/lib/$abi';
        final code = await library(
          to,
          .shared,
          'so',
          name: '$abi/lib/$abi/libapp',
        );
        await tool('$tools/bin/$compiler', [
          ...['-Wall', '-Werror', '-shared', '-fPIC', '-iquote', work.path],
          '-Wl,-z,max-page-size=16384',
          ...['$sources/bridge.c', code],
          ...['-o', '$libraries/libbridge.so'],
        ]);
        String newest(String place) => (Directory(
          '$sdk/$place',
        ).listSync().map((e) => e.path).toList()..sort()).last;
        final built = newest('build-tools');
        final android = '${newest('platforms')}/android.jar';
        await tool('javac', [
          ...['--release', '11', '-cp', android, '-d', parts],
          '$sources/Main.java',
        ]);
        await tool('$built/d8', [
          ...['--lib', android, '--min-api', '30', '--output', parts],
          '$parts/dev/dartc/app/Main.class',
        ]);
        await tool('$built/aapt2', [
          ...['link', '-I', android, '-o', '$parts/raw.apk'],
          ...['--manifest', '$sources/AndroidManifest.xml'],
        ]);
        final package = await Process.run('zip', [
          ...['-q', '-0', '-r', 'raw.apk', 'classes.dex', 'lib'],
        ], workingDirectory: parts);
        expect(package.exitCode, 0, reason: '${package.stderr}');
        final app = '$parts/app.apk';
        // The libraries are read in place, so each starts at a page.
        await tool('$built/zipalign', [
          ...['-P', '16', '4', '$parts/raw.apk', app],
        ]);
        const secret = 'android';
        await tool('keytool', [
          ...['-genkeypair', '-keystore', '$parts/key', '-storepass', secret],
          ...['-alias', 'app', '-dname', 'CN=app', '-keyalg', 'EC'],
        ]);
        await tool('$built/apksigner', [
          ...['sign', '--ks', '$parts/key', '--ks-pass', 'pass:$secret', app],
        ]);
        if (!await runs(abi)) return;
        await adb(['install', '-r', app]);
        expect(
          await adb([
            ...['shell', 'am', 'instrument', '-w', '-r'],
            'dev.dartc.app/.Main',
          ]),
          contains('told=android ${to.label} 8 false true false false 903\n'),
        );
        await adb(['uninstall', 'dev.dartc.app']);
      }, skip: sdk == null ? 'ANDROID_HOME is not set' : false);
    }
  }, skip: ndk == null ? 'ANDROID_NDK_ROOT is not set' : false);

  test('an output that a mobile system has not is refused', () async {
    for (final (kind, told) in [
      ('exe', 'dartc makes no executable for ios_arm64.\n'),
      ('shared', 'dartc makes no shared library for ios_arm64.\n'),
    ]) {
      final refused = await command([
        'test/mobile/app.dart',
        ...['--emit', kind, '--target', 'ios-arm64'],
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
    '$system false false\n903\n1000\n1 1\n1 1\n3 0 13 $counted\n';
