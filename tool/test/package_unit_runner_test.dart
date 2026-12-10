import 'dart:io';

import 'package:test/test.dart';

import '../test_package_units.dart'
    show selectPackageUnitSuites, verifyPackageUnitReceipt;

const _file = 'test/leaf_test.dart';
const _path = 'pub/leaf/$_file';
const _portable = {
  'leaf': {_file: 2},
};
const _minimum = {_path: 2};

void main() {
  _selectionTests();
  _receiptTests();
}

void _selectionTests() {
  group('suite selection', () {
    late Directory root, leaf;
    setUp(() {
      root = Directory.systemTemp.createTempSync('dartc-unit-routes-');
      addTearDown(() => root.deleteSync(recursive: true));
      leaf = Directory('${root.path}/pub/leaf')..createSync(recursive: true);
    });

    test('a registered suite file cannot disappear from its member', () {
      expect(
        () => selectPackageUnitSuites(root, {'leaf': leaf}, _portable),
        _stateError('missing test suites {$_file}'),
      );
    });

    test('a suite with its own configuration runs only in its package', () {
      File('${leaf.path}/$_file').createSync(recursive: true);
      File('${leaf.path}/dart_test.yaml').createSync();
      expect(
        () => selectPackageUnitSuites(root, {'leaf': leaf}, _portable),
        _stateError('give it a package-local test route'),
      );
      final plan = selectPackageUnitSuites(
        root,
        {'leaf': leaf},
        const {},
        packageLocal: {'leaf': 'own configuration'},
      );
      expect(plan.suites, isEmpty);
      expect(plan.localRoutes, {'pub/leaf': 'own configuration'});
    });
  });
}

void _receiptTests() {
  group('test receipt', () {
    test('counts legitimate additions without counting the hidden load', () {
      final lines = [
        ..._loaded,
        ..._passed(2),
        ..._passed(3),
        ..._passed(4),
        _end,
      ];
      expect(verifyPackageUnitReceipt(lines, _minimum), 3);
    });

    test('a partial skip fails even if other cases meet the floor', () {
      final lines = [
        ..._twoCases,
        _start(4),
        '{"type":"testDone","testID":4,"result":"success",'
            '"skipped":true,"hidden":false}',
        _end,
      ];
      expect(
        () => verifyPackageUnitReceipt(lines, _minimum),
        _stateError('case did not pass without skipping'),
      );
    });

    test('a required suite without a visible case fails the floor', () {
      expect(
        () => verifyPackageUnitReceipt([..._loaded, _end], _minimum),
        _stateError('expected at least 2 cases, ran 0'),
      );
    });

    test('a successful terminal event is mandatory and must be last', () {
      for (final tail in [
        const <String>[],
        ['{"type":"done"}'],
        ['{"type":"done","success":false}'],
        [_end, _end],
      ]) {
        expect(
          () => verifyPackageUnitReceipt([..._twoCases, ...tail], _minimum),
          throwsStateError,
          reason: 'terminal events: $tail',
        );
      }
    });

    test('unfinished cases invalidate an otherwise passing receipt', () {
      expect(
        () =>
            verifyPackageUnitReceipt([..._twoCases, _start(4), _end], _minimum),
        _stateError('Unfinished tests'),
      );
    });
  });
}

Matcher _stateError(String message) => throwsA(
  isA<StateError>().having(
    (error) => error.message,
    'message',
    contains(message),
  ),
);

const _end = '{"type":"done","success":true}';

String _start(int id) =>
    '{"type":"testStart","test":{"id":$id,"suiteID":0,"name":"case $id"}}';

List<String> _passed(int id) => [
  _start(id),
  '{"type":"testDone","testID":$id,"result":"success","skipped":false,"hidden":false}',
];

final _loaded = [
  '{"type":"suite","suite":{"id":0,"path":"$_path"}}',
  _start(1),
  '{"type":"testDone","testID":1,"result":"success","skipped":false,"hidden":true}',
];

final _twoCases = [..._loaded, ..._passed(2), ..._passed(3)];
