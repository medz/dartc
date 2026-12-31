import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler.dart';
import 'package:dartc/src/digest.dart';
import 'package:dartc/src/program.dart';
import 'package:test/test.dart';

/// The dartc that the tests of the checkout start, which stands for a release.
final _dartc = Platform.environment['DARTC'];

late Directory _work;

/// Finds the dartc of a version, or downloads it once.
void main() {
  setUp(() => _work = Directory.systemTemp.createTempSync('dartc-program-'));
  tearDown(() => _work.deleteSync(recursive: true));

  test('a digest is the one of FIPS 180-4', () {
    for (final (bytes, sum) in [
      (
        <int>[],
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      ),
      (
        ascii.encode('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      ),
      (
        // The number of bits needs one more block.
        ascii.encode(
          'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
        ),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      ),
      (
        List.filled(1000000, 0x61),
        'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
      ),
    ]) {
      expect(sha256(Uint8List.fromList(bytes)), sum);
    }
  });

  group('without a dartc, the reason is told:', _missing);
  group(
    'with a dartc,',
    _present,
    skip: _dartc == null ? 'DARTC names no dartc.' : false,
  );
}

void _missing() {
  test('a checkout belongs to no release', () async {
    await expectLater(
      findDartc(environment: const {}),
      _fails('in the environment variable DARTC'),
    );
  });

  test('what DARTC names is none', () async {
    for (final path in ['${_work.path}/none', _work.path]) {
      await expectLater(
        findDartc(environment: {'DARTC': path}),
        _fails('DARTC names $path'),
      );
    }
  });

  test('no directory can hold it', () async {
    await expectLater(
      findDartc(version: '1.2.3', environment: const {'DARTC_CACHE': ''}),
      _fails('DARTC_CACHE'),
    );
  });

  test('the release has none for this machine', () async {
    await expectLater(
      findDartc(
        version: '1.2.3',
        checksums: const {},
        environment: {'DARTC_CACHE': _work.path},
      ),
      _fails('dartc 1.2.3 has none for ${hostTarget!.label}'),
    );
  });

  test('no server answers', () async {
    final server = await ServerSocket.bind('localhost', 0);
    final mirror = 'http://localhost:${server.port}';
    await server.close();
    await expectLater(
      _find(mirror: mirror, sum: ''),
      _fails('Cannot download $mirror/v1.2.3/dartc-'),
    );
    expect(_work.listSync(), isEmpty);
  });

  test('the server does not have it', () async {
    final (mirror, _) = await _serve(null);
    await expectLater(
      _find(mirror: mirror, sum: ''),
      _fails('The server answered 404.'),
    );
    expect(_work.listSync(), isEmpty);
  });

  test('the file is another one', () async {
    final (mirror, _) = await _serve([1, 2, 3]);
    await expectLater(
      _find(mirror: mirror, sum: '0' * 64),
      _fails(
        'has the SHA-256 '
        '${sha256(Uint8List.fromList([1, 2, 3]))} instead of ${'0' * 64}.',
      ),
    );
    expect(_work.listSync(), isEmpty);
  });
}

void _present() {
  test('five at once download what later ones take', () async {
    final packed = gzip.encode(File(_dartc!).readAsBytesSync());
    final (mirror, asked) = await _serve(packed);
    final sum = sha256(Uint8List.fromList(packed));
    final found = await [
      for (var i = 0; i < 5; i++) _find(mirror: mirror, sum: sum),
    ].wait;
    expect(found.toSet(), hasLength(1));
    final kept = File(found.first);
    expect(kept.parent.listSync(), hasLength(1));
    expect(await _runs(kept.path), isTrue);
    expect(asked.toSet(), {'/v1.2.3/dartc-${hostTarget!.label}.gz'});
    final before = asked.length;
    expect(await _find(mirror: mirror, sum: sum), kept.path);
    expect(asked, hasLength(before));
  });

  test('an installed one of the same version is taken', () async {
    final run = await Process.run(_dartc!, ['--version']);
    final version = '${run.stdout}'.trim().substring('dartc '.length);
    final name = Platform.isWindows ? 'dartc.exe' : 'dartc';
    final installed = '${_work.path}/bin/$name';
    Directory('${_work.path}/bin').createSync();
    await File(_dartc!).copy(installed);
    final variables = {'DARTC_INSTALL': _work.path, 'DARTC_CACHE': _work.path};
    expect(
      await findDartc(version: version, environment: variables),
      installed,
    );
    await expectLater(
      findDartc(version: '1.2.3', checksums: const {}, environment: variables),
      _fails('dartc 1.2.3 has none'),
    );
  });
}

/// Finds version 1.2.3 with nothing but [mirror] and the directory of the test.
Future<String> _find({required String mirror, required String sum}) =>
    findDartc(
      version: '1.2.3',
      checksums: {hostTarget!.label: sum},
      environment: {'DARTC_CACHE': _work.path, 'DARTC_MIRROR': mirror},
    );

/// A server that has only [file], and the paths that it is asked for.
Future<(String, List<String>)> _serve(List<int>? file) async {
  final server = await HttpServer.bind('localhost', 0);
  addTearDown(() => server.close(force: true));
  final asked = <String>[];
  server.listen((request) {
    asked.add(request.uri.path);
    if (file == null) {
      request.response.statusCode = HttpStatus.notFound;
    } else {
      request.response.add(file);
    }
    request.response.close();
  });
  return ('http://localhost:${server.port}', asked);
}

Future<bool> _runs(String path) async =>
    (await Process.run(path, ['--version'])).exitCode == 0;

Matcher _fails(String why) => throwsA(
  isA<ProcessException>().having((e) => e.message, 'message', contains(why)),
);
