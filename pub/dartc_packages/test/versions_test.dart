import 'package:dartc_packages/src/versions.dart';
import 'package:test/test.dart';

void main() {
  bool allows(String versions, String version) =>
      Versions.parse(versions).contains(.parse(version));

  test('versions have the order of semantic versioning', () {
    const ordered = [
      '1.0.0-0',
      '1.0.0--1',
      '1.0.0-alpha',
      '1.0.0-alpha.1',
      '1.0.0-alpha.beta', //
      '1.0.0-beta.2', '1.0.0-beta.11', '1.0.0-rc.1', '1.0.0', '1.0.0+1', //
      '1.0.0+2', '1.0.0+a', '1.0.1-dev', '1.0.1', '1.2.0', '1.10.0', '2.0.0',
    ];
    final versions = ordered.map(Version.parse).toList();
    expect((versions.reversed.toList()..sort()).join(' '), ordered.join(' '));
    for (final text in ['1.0', '1.0.0.0', 'v1.0.0', '1.0.0-', '']) {
      expect(() => Version.parse(text), throwsFormatException, reason: text);
    }
  });

  test('constraints allow what the documentation says', () {
    expect(allows('^1.2.3', '1.2.3'), true);
    expect(allows('^1.2.3', '1.99.0'), true);
    expect(allows('^1.2.3', '1.2.2'), false);
    expect(allows('^1.2.3', '2.0.0'), false);
    expect(allows('^0.1.2', '0.2.0'), false);
    expect(allows('^0.0.1', '0.0.9'), true);
    expect(allows('>=1.0.0 <2.0.0', '1.5.0'), true);
    expect(allows('>1.0.0<=2.0.0', '1.0.0'), false);
    expect(allows('>1.0.0<=2.0.0', '2.0.0'), true);
    expect(allows('1.5.0', '1.5.0'), true);
    expect(allows('1.5.0', '1.5.1'), false);
    expect(allows('any', '0.0.1-dev'), true);
    expect(() => Versions.parse('~1.0.0'), throwsFormatException);
  });

  test('an end leaves out what comes to be that version', () {
    expect(allows('^1.0.0', '2.0.0-dev'), false);
    expect(allows('^1.0.0', '2.0.0--1'), false);
    expect(allows('<2.0.0', '2.0.0-dev'), false);
    expect(allows('>=2.0.0-dev.1 <2.0.0', '2.0.0-dev.3'), true);
  });

  test('sets join and exclude each other', () {
    final one = Versions.parse('^1.0.0'), two = Versions.parse('^2.0.0');
    final late = Versions.parse('>=1.5.0');
    expect('${one | two}', '>=1.0.0 <2.0.0 or >=2.0.0 <3.0.0');
    expect((one & two).isEmpty, true);
    expect('${one & late}', '>=1.5.0 <2.0.0');
    expect((one & late).told, '^1.5.0');
    expect('${late.others}', '<1.5.0');
    expect((late | late.others).isAny, true);
    expect('${one & late.others}', '>=1.0.0 <1.5.0');
  });
}
