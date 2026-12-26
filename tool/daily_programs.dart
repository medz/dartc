/// The programs that `tool/daily.dart` measures, and what they read.
library;

import 'dart:convert';
import 'dart:io';

/// One program that both compilers build.
final class DailyProgram(
  final String name,

  /// Its source.
  final String entry,

  /// What it is given when its run is measured, or null to only compile it.
  final List<String>? arguments, {

  /// The file that it reads as its input.
  final String? input,

  /// Where it runs.
  final String? directory,
});

/// Where the programs are that use packages of others, with the versions of
/// those packages in a lock file of their own.
const _home = 'bench/daily';

/// Those of them that have their source here.
const _own = [
  'archive',
  'csv',
  'http',
  'image',
  'mustache',
  'petitparser',
  'shelf',
  'xml',
];

/// Gets the packages, writes what the programs read to [scratch], which is in
/// [_home], and tells what to measure. [compiler] is the source of dartc.
List<DailyProgram> prepareDaily(Directory scratch, String compiler) {
  final dart = Platform.resolvedExecutable;
  final work = scratch.path;

  /// The path that [path] names from anywhere.
  String absolute(String path) => File(path).absolute.path;

  _run(dart, ['pub', 'get', '--enforce-lockfile'], _home);
  final roots = _packages();

  /// The command [script] of [package], where the packages are found.
  String command(String package, String script) =>
      File('${roots[package]!}/bin/$script.dart')
          .copySync('$work/$package.dart')
          .absolute
          .path;

  final style =
      Directory('${roots['dart_style']!}/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => file.path)
          .where((path) => path.endsWith('.dart'))
          .toList()
        ..sort();
  final sheet = '$work/sheet.scss', hits = '$work/hits.json';
  File(sheet).writeAsStringSync(_styleSheet());
  File(hits).writeAsStringSync(_hits());
  final request = '$work/request.bin';
  File(request).writeAsBytesSync(
    _run(dart, ['protoc_request.dart'], _home).stdout as List<int>,
  );
  // The package that is documented has its dependencies beside it.
  final documented = '$work/args';
  _run('cp', ['-r', '--no-preserve=mode', roots['args']!, documented]);
  _run(dart, ['pub', 'get'], documented);

  return [
    DailyProgram('dartc', absolute(compiler), null),
    for (final name in _own)
      DailyProgram(name, absolute('$_home/$name.dart'), const []),
    DailyProgram('coverage', command('coverage', 'format_coverage'), [
      '--lcov',
      '-i',
      absolute(hits),
      '--package=${absolute(_home)}',
    ]),
    DailyProgram('dart_style', command('dart_style', 'format'), [
      '--output=show',
      '--summary=none',
      ...style,
    ]),
    DailyProgram('dartdoc', command('dartdoc', 'dartdoc'), [
      '--sdk-dir=${File(dart).parent.parent.path}',
      '--output=${absolute('$work/docs')}',
    ], directory: documented),
    // Its work is mostly that of the tools of the SDK that it starts.
    DailyProgram('pana', command('pana', 'pana'), null),
    DailyProgram(
      'protoc_plugin',
      command('protoc_plugin', 'protoc_plugin'),
      const [],
      input: absolute(request),
    ),
    DailyProgram('sass', command('sass', 'sass'), [absolute(sheet)]),
  ];
}

/// Where each package is that the programs use.
Map<String, String> _packages() {
  final file = File('$_home/.dart_tool/package_config.json');
  final config = jsonDecode(file.readAsStringSync()) as Map;
  return {
    for (final package
        in (config['packages'] as List).cast<Map<String, Object?>>())
      package['name'] as String: file.absolute.uri
          .resolve(package['rootUri'] as String)
          .toFilePath(),
  };
}

/// A style sheet that uses most of what the language has.
String _styleSheet() {
  final sheet = StringBuffer(r'''
@use 'sass:math'; @use 'sass:color'; @use 'sass:map';
$breaks: (sm: 576px, md: 768px, lg: 992px);
@mixin up($n) { @media (min-width: map.get($breaks, $n)) { @content; } }
@function rem($px) { @return math.div($px, 16px) * 1rem; }
%card { border: 1px solid; &:hover { opacity: .5 } }
''');
  for (var i = 0; i < 1500; i++) {
    sheet.write('''
.box-$i {
  @extend %card;
  width: rem(${i}px);
  color: color.adjust(#336699, \$lightness: ${i % 40}%);
  &__title {
    font: { size: ${8 + i % 30}px; weight: bold; }
    margin: -${i}px auto;
    > a:not(.x) { color: rgba(red, .${1 + i % 9}); }
  }
  @include up(md) { padding: ${i}px + 3 * 2px; }
  @if $i % 3 == 0 { float: left; } @else { float: right; }
}
''');
  }
  sheet.write(r'''
@each $k, $v in $breaks {
  .m-#{$k} { @for $i from 1 through 20 { &-#{$i} { margin: $v * $i; } } }
}
''');
  return '$sheet';
}

/// How often each line of sixty files ran.
String _hits() => jsonEncode({
  'type': 'CodeCoverage',
  'coverage': [
    for (var file = 0; file < 60; file++)
      {
        'source': 'package:args/f$file.dart',
        'hits': [
          for (var line = 1; line < 1500; line++) ...[
            line,
            (line * 7 + file) % 5,
          ],
        ],
      },
  ],
});

ProcessResult _run(
  String command,
  List<String> arguments, [
  String? directory,
]) {
  final result = Process.runSync(
    command,
    arguments,
    workingDirectory: directory,
    stdoutEncoding: null,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      command,
      arguments,
      '${utf8.decode(result.stdout as List<int>)}${result.stderr}',
      result.exitCode,
    );
  }
  return result;
}
