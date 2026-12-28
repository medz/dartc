import 'package:dartc_packages/yaml.dart';
import 'package:test/test.dart';

/// What [text] gives for `hooks`, which it has below another key.
Object? _read(String text) =>
    valueInYaml('name: app\nhooks:$text\nversion: 1.0.0\n', 'hooks');

Matcher _tells(String message) => throwsA(
  isFormatException.having((error) => error.message, 'message', message),
);

void main() {
  _scalars();
  _collections();
  _documents();
}

void _scalars() {
  test('scalars have the types of the core schema', () {
    for (final (text, value) in [
      ('', null),
      ('~', null),
      ('null', null),
      ('true', true),
      ('FALSE', false),
      ('yes', 'yes'),
      ('12', 12),
      ('-7', -7),
      ('012', 12),
      ('0x1F', 31),
      ('0o17', 15),
      ('1.5', 1.5),
      ('.5e1', 5.0),
      ('1.2.3', '1.2.3'),
      ('assets/data.json', 'assets/data.json'),
      ('https://a.b/c#d', 'https://a.b/c#d'),
      ('-Wall -O2', '-Wall -O2'),
      ('a # A comment', 'a'),
      ("'12'", '12'),
      ("'it''s # here'", "it's # here"),
      (r'"a\tb\u0041\x42\"\\"', 'a\tbAB"\\'),
      (r'"C:\\dir"', r'C:\dir'),
    ]) {
      expect(_read(' $text'), value, reason: text);
    }
  });

  test('scalars of more than one line', () {
    for (final (text, value) in [
      (' a\n  b\n\n  c', 'a b\nc'),
      (' "a\n  b\\\n  c\n\n  d"', 'a bc\nd'),
      (' |\n  a\n   # b\n\n  c\n', 'a\n # b\n\nc\n'),
      (' |-\n  a: 1\n  b', 'a: 1\nb'),
      (' |+\n  a\n\n', 'a\n\n\n'),
      (' |2\n    a', '  a\n'),
      (' >\n  a\n  b\n\n  c\n   d\n  e', 'a b\nc\n d\ne\n'),
    ]) {
      expect(_read(text), value, reason: text);
    }
  });
}

void _collections() {
  test('lines that nest by their indentation', () {
    expect(
      _read('''

  # A comment.
  user_defines:
    first:
      debug: true
      "quoted key" : 1
      flags:
      - -O2
      -   - nested
          - list
      - name: a
        value: b

      -
        name: c
    second:
  other: end'''),
      {
        'user_defines': {
          'first': {
            'debug': true,
            'quoted key': 1,
            'flags': [
              '-O2',
              ['nested', 'list'],
              {'name': 'a', 'value': 'b'},
              {'name': 'c'},
            ],
          },
          'second': null,
        },
        'other': 'end',
      },
    );
  });

  test('brackets', () {
    expect(_read(' {a: [1, "b, c", {d: e f}, ], "g":h, i, j: }'), {
      'a': [
        1,
        'b, c',
        {'d': 'e f'},
      ],
      'g': 'h',
      'i': null,
      'j': null,
    });
    expect(_read(' [\n  a, # A comment.\n  b\n    c\n  ]'), ['a', 'b c']);
    expect(valueInYaml('{"name": "app", "hooks": {"a": 1}}', 'hooks'), {
      'a': 1,
    });
  });
}

void _documents() {
  test('other keys may have what is not supported below hooks', () {
    expect(
      valueInYaml(
        '''
---
# hooks: 1
name: &name app
description: >
  This tells of
  hooks: 2
"other": !!str 3
executables: {
  hooks: 4
}
list:
- hooks: 5
hooks: 6
last: *name
'''
            .substring('%YAML 1.2\n'.length),
        'hooks',
      ),
      6,
    );
    expect(valueInYaml('name: app\r\nhooks:\r\n  a: 1\r\n', 'hooks'), {'a': 1});
    expect(valueInYaml('name: app\n', 'hooks'), null);
    expect(valueInYaml('', 'hooks'), null);
    expect(valueInYaml('', 'hooks', 1), 1);
    expect(valueInYaml('name: app\n', 'hooks', 1), 1);
    expect(valueInYaml('hooks:\n', 'hooks', 1), null);
    expect(valueInYaml('{"hooks": null}', 'hooks', 1), null);
  });

  test('what is not supported is told, and where', () {
    for (final (text, message) in [
      (' &a b', 'Not supported yet: anchors and aliases'),
      (' *a', 'Not supported yet: anchors and aliases'),
      (' !!str 1', 'Not supported yet: tags'),
      ('\n  ? a\n  : b', 'Not supported yet: keys that a question mark starts'),
      (' {<<: *a}', 'Not supported yet: anchors and aliases'),
      (' [a: b]', 'Expected no key in a sequence in brackets'),
      (' .inf', 'Expected a finite number'),
      (' 99999999999999999999', 'Expected a smaller number'),
      (' a: b', 'Expected the end of the line'),
      ('\n  a: 1\n  a: 2', 'Expected the key "a" only once'),
      ('\n  a: 1\n   b: 2', 'Expected the end of the line'),
      ('\n  a:\n    b: 1\n   c: 2', 'Expected the same indentation as above'),
      ('\n\ta: 1', 'Expected spaces to indent a line, not a tab'),
      (' "a', 'Expected a closing quotation mark'),
      (r' "\q"', 'Expected an escape sequence'),
      (' [a, [b]\n  c]', 'Expected a comma or a closing bracket'),
      (' {a: b} c', 'Expected the end of the line'),
      ('\n  a: 1\nhooks: 2', 'Expected the key "hooks" only once'),
      (' 1\n---\nhooks: 2', 'Expected only one document'),
    ]) {
      expect(() => _read(text), _tells(message), reason: text);
    }
    try {
      _read('\n  a: *b');
    } on FormatException catch (error) {
      expect(error.offset, 'name: app\nhooks:\n  a: '.length);
    }
  });
}
