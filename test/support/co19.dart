import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'co19_files.dart';
import 'co19_places.dart';
import 'compile.dart';

/// Runs co19, each test in a program of its own.
///
/// A run-time test passes by exiting normally, and one that says it is
/// asynchronous also by saying that it finished. A static error test passes
/// when every problem reported is on a line that its `[analyzer]` markers name.
/// Each test prints a `co19` line with its kind, and a run-time test also
/// whether it was built, for `tool/co19_report.dart`. One that is not supported
/// yet gives the reason.
void co19() {
  final tests = co19Files();
  // Spread the expensive library suites across workers.
  final [index, count] = (Platform.environment['CO19_SHARD'] ?? '0/1')
      .split('/')
      .map(int.parse)
      .toList();
  RangeError.checkValueInInterval(index, 0, count - 1, 'shard');
  for (var i = index; i < tests.length; i += count) {
    final name = tests[i];
    final path = '$co19Root/$name';
    final skip = _contrary[name] ?? _outOfScope(File(path).readAsStringSync());
    test(name, () async {
      final lines = _errors(path, co19Places[name]);
      _report({'kind': lines == null ? 'runtime' : 'static'});
      final build = name.startsWith(_ownPackages)
          ? buildCo19(path, packages: _packagesOf('$co19Root/$_ownPackages'))
          : buildCo19(path);
      if (lines != null) return _refused(build, lines);
      final executable = await unlessUnsupported(
        build,
        onRefused: (problem) => _report({'refused': _reason(problem)}),
      );
      if (executable == null) return;
      _report({'built': true});
      if (_needsDartLauncher.contains(name) || _readsChildArgument(path)) {
        markTestSkipped(
          'needs the Dart CLI as Platform.resolvedExecutable because '
          'a standalone executable would start itself recursively',
        );
        return;
      }
      _placeResources(path, executable);
      await _expectPasses(executable);
    }, skip: skip);
  }
}

const _unquotedPart = 'names a part without quotes';

/// A package with tests that import others inside of it.
const _nullAware =
    'LanguageFeatures/Control-flow-collections/Null-aware-elements/';
const _promotesThis = 'expects a test to promote `this`';
const _boundIsNever =
    'expects Never as the lower bound of Object and a type parameter';

const _ownPackages = 'LanguageFeatures/Unquoted-imports/';

/// A file that tells where the packages in [directory] are, and it itself.
String _packagesOf(String directory) {
  final own = Directory.systemTemp.createTempSync('dartc-test-');
  addTearDown(() => own.deleteSync(recursive: true));
  final file = File('${own.path}/package_config.json');
  file.writeAsStringSync(
    jsonEncode({
      'configVersion': 2,
      'packages': [
        for (final found in [
          Directory(directory),
          ...Directory(directory).listSync().whereType<Directory>(),
        ])
          if (File('${found.path}/pubspec.yaml') case final pubspec
              when pubspec.existsSync())
            {
              'name': _packageName.firstMatch(pubspec.readAsStringSync())![1],
              'rootUri': '${found.absolute.uri}',
              'packageUri': 'lib/',
              'languageVersion': '3.6',
            },
      ],
    }),
  );
  return file.path;
}

final _packageName = RegExp(r'^name: (\S+)', multiLine: true);

/// These entries need a launcher to load a missing script, handle --version,
/// or remove the script URI before passing the arguments to main. Otherwise
/// the child follows the parent's branch and starts the same program again.
const _needsDartLauncher = {
  'Language/Libraries_and_Scripts/Scripts/top_level_main_t01.dart',
  'Language/Libraries_and_Scripts/Scripts/top_level_main_t06.dart',
  'LibTest/io/Process/run_A01_t03.dart',
  'LibTest/io/Process/exitCode_A01_t01.dart',
  'LibTest/io/Process/kill_A01_t02.dart',
  'LibTest/io/Process/pid_A01_t01.dart',
  'LibTest/io/ProcessResult/ProcessResult_A01_t02.dart',
  'LibTest/io/ProcessResult/ProcessResult_A01_t03.dart',
  'LibTest/io/ProcessResult/exitCode_A01_t01.dart',
  'LibTest/io/ProcessResult/exitCode_A01_t02.dart',
  'LibTest/io/ProcessResult/pid_A01_t01.dart',
  'LibTest/io/ProcessResult/stderr_A01_t01.dart',
  'LibTest/io/ProcessResult/stderr_A01_t02.dart',
  'LibTest/io/ProcessResult/stdout_A01_t01.dart',
  'LibTest/io/ProcessResult/stdout_A01_t02.dart',
  'LibTest/io/Stdout/Stdout_A01_t01.dart',
  'LibTest/io/Stdout/nonBlocking_A01_t01.dart',
  'LibTest/io/stderr/stderr_A01_t01.dart',
};

/// Whether the test at [path] starts a child that reads its arguments, which
/// begin with the script where a standalone executable starts itself.
bool _readsChildArgument(String path) {
  final source = File(path).readAsStringSync();
  return RegExp(r'Platform\.script|\brun_main\b').hasMatch(source) &&
      RegExp(r'lock_check_\d_lib|\barg(?:ument)?s\[0\]|\bin args\b')
          .hasMatch(source);
}

/// Tests resolve the links of what they make in the temporary directory, whose
/// own path has a link on macOS, and expect the path that they made.
final _environment = {
  'TMPDIR': Directory.systemTemp.resolveSymbolicLinksSync(),
};

/// Runs [executable] and expects it to pass. A program exits normally when
/// nothing is left to wait for, also if a callback of the test never ran, so
/// `asyncStart` and `asyncEnd` of co19 print whether it did.
Future<void> _expectPasses(String executable) async {
  final result = await runTestProgram(executable, environment: _environment);
  if (result == null) return;
  final output = '${result.stdout}${result.stderr}';
  expect(result.exitCode, 0, reason: output);
  if (result.stdout.contains('unittest-suite-wait-for-done')) {
    expect(result.stdout, contains('unittest-suite-success'), reason: output);
  }
}

/// Copies the files that the test at [path] looks for beside its script.
void _placeResources(String path, String executable) {
  for (final line in RegExp(
    r'^// OtherResources=(.*)$',
    multiLine: true,
  ).allMatches(File(path).readAsStringSync())) {
    for (final name in line[1]!.trim().split(RegExp(r'\s+'))) {
      final target = File('${File(executable).parent.path}/$name');
      target.parent.createSync(recursive: true);
      File('${File(path).parent.path}/$name').copySync(target.path);
    }
  }
}

/// Tests that expect what a clause of the pinned specification or the comment
/// on a declaration denies or leaves open.
final _contrary = {
  // Of what `this` is, no test tells more: a variable alone is promoted.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L21302-L21325
  'Language/Expressions/Unary_Expressions/variable_decrement_t03.dart':
      _promotesThis,
  'Language/Expressions/Unary_Expressions/variable_increment_t03.dart':
      _promotesThis,
  '${_nullAware}runtime_A01_t01.dart': _promotesThis,
  '${_nullAware}runtime_A01_t02.dart': _promotesThis,
  '${_nullAware}syntax_A03_t01.dart': _promotesThis,
  '${_nullAware}syntax_additive_A01_t01.dart': _promotesThis,
  '${_nullAware}syntax_assignment_A01_t02.dart': _promotesThis,
  '${_nullAware}syntax_assignment_A01_t03.dart': _promotesThis,
  '${_nullAware}syntax_assignment_A01_t04.dart': _promotesThis,
  '${_nullAware}syntax_multiplicative_A01_t01.dart': _promotesThis,
  '${_nullAware}syntax_multiplicative_A01_t03.dart': _promotesThis,
  '${_nullAware}syntax_unary_postfix_A01_t01.dart': _promotesThis,
  '${_nullAware}syntax_unary_postfix_A01_t02.dart': _promotesThis,
  '${_nullAware}syntax_unary_prefix_A01_t01.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A01_t11.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A01_t12.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A01_t13.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A01_t14.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A02_t05.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A02_t06.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A02_t07.dart': _promotesThis,
  'LanguageFeatures/nnbd/null_promotion_A02_t08.dart': _promotesThis,
  // In the body of an async function, await is no identifier.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L17581-L17584
  'Language/Expressions/Symbols/syntax_t04.dart':
      'expects #await to be a symbol in an async function',
  // NonNull(X) is X & Object, which has no null, so it and not Never is the
  // lower bound of Object and a type parameter X.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/upper-lower-bounds.md#L265-L273
  'TypeSystem/upper-lower-bounds/down_A12_t04.dart': _boundIsNever,
  'TypeSystem/upper-lower-bounds/down_A13_t04.dart': _boundIsNever,
  // What says the name of a library in its `part of` is refused from the
  // version on that has the feature, which none has yet.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/future-releases/parts-with-imports/feature-specification.md#L528-L532
  'LanguageFeatures/Parts-with-imports/grammar_A03_t01.dart':
      'refuses a part of a named library, which every version allows',
  // The names of a part and of what it is a part of keep their quotes.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/future-releases/unquoted-imports/feature-specification.md#L398-L401
  '${_ownPackages}lib/part_A01_t01.dart': _unquotedPart,
  '${_ownPackages}lib/part_A01_t02.dart': _unquotedPart,
  '${_ownPackages}of.parts.test/lib/part_A02_t01.dart': _unquotedPart,
  '${_ownPackages}static_semantics_A03_t03.dart':
      'imports from a package test_package2.dart, which is not there',
  '${_ownPackages}static_semantics_A04_t02.dart':
      'imports what its description says it exports',
  // conservativeJoin: a variable that a loop assigns is not definitely
  // unassigned before its condition or body, nor so after the loop.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/flow-analysis.md
  'TypeSystem/flow-analysis/reachability_for_A02_t03.dart': _loopAssigns,
  'TypeSystem/flow-analysis/reachability_for_A03_t03.dart': _loopAssigns,
  'TypeSystem/flow-analysis/reachability_for_in_A03_t01.dart': _loopAssigns,
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2449-L2461
  'Language/Functions/Formal_Parameters/Optional_Formals/syntax_t08.dart':
      'refuses the colon before a default value, which means the same as =',
  // yield*: while the subscription of the generator is paused, the generator
  // waits before it listens to the stream, and once canceled it never does.
  // Then StreamController.close, by its comment, never completes.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19798-L19806
  'Language/Statements/Yield_and_Yield_Each/Yield_Each/'
          'execution_async_A03_t03.dart':
      'expects yield* to listen to a stream for a paused subscription',
  // promote: only a subtype of the current type promotes a variable.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/flow-analysis.md
  'LanguageFeatures/Extension-types/exhaustiveness_cast_A03_t01.dart':
      'expects a cast to an extension type to promote its representation type',
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L776-L778
  'TypeSystem/upper-lower-bounds/up_A10_t01.dart':
      'expects a variable without a type, set to a value of type Null, not to '
      'be dynamic',
  // equivalentToNull: the variable has the type Never?, so a comparison with
  // null promotes nothing.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/flow-analysis.md#L761-L763
  'TypeSystem/upper-lower-bounds/up_A10_t02.dart':
      'expects a comparison with null to promote a variable of the type Never?',
  // conservativeJoin and attachFinally: a variable that the block behind try
  // assigns is not definitely unassigned after the statement.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/flow-analysis.md#L499-L518
  'TypeSystem/flow-analysis/reachability_try_finally_A03_t02.dart':
      'expects a variable that a try block assigns to be definitely unassigned',
  // A value of the type dynamic is assignable to all types.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L927-L928
  'Language/Functions/syntax_t47.dart':
      'expects a value of the type dynamic not to be allowed as a Future',
  // Only a declaration in a library of version 3.0 or later has to be base,
  // final or sealed where one above it is.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L783-L786
  'LanguageFeatures/Class-modifiers/versioning_A02_t04.dart':
      'expects an older library to have to use modifiers that it has not',
  // Const type variable elimination: the inferred type arguments have none of
  // the type parameters around, as their least closure takes the place.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L894-L902
  'LanguageFeatures/Static-access-shorthand/constant_expression_A07_t01.dart':
      'expects an inferred type argument to keep a type parameter',
  // `?.` is a single token, also in front of a name.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.10/dot-shorthands/feature-specification.md#L122-L126
  'LanguageFeatures/Static-access-shorthand/non_ambiguity_A02_t02.dart':
      'expects ?. to be read as two tokens',
  // A shorthand stands behind a fresh name of the declaration, whatever names
  // the library has.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.10/dot-shorthands/feature-specification.md#L152-L155
  for (var i = 1; i <= 8; i++)
    'LanguageFeatures/Static-access-shorthand/type_inference_A09_t0$i.dart':
        'expects a shorthand to need a name for the class that it is of',
  // The types of a getter and a setter with one name have nothing to do with
  // each other.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L44-L47
  'LanguageFeatures/Enhanced-Enum/implementing_enum_A04_t04.dart': _setterType,
  'LanguageFeatures/Enhanced-Enum/implementing_enum_A04_t16.dart': _setterType,
  // A switch that does not match all values is an error, whatever is wrong in
  // the statements before it.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2523-L2525
  'LanguageFeatures/Patterns/Exhaustiveness/exhaustiveness_sealed_A02_t04.dart':
      _secondSwitch,
  'LanguageFeatures/Patterns/Exhaustiveness/exhaustiveness_sealed_A02_t05.dart':
      _secondSwitch,
  // Type.toString in dart:core's type.dart.
  'LanguageFeatures/Constructor-tear-offs/summary_A03_t04.dart': _typeText,
  'LanguageFeatures/Patterns/type_inference_A05_t01.dart': _typeText,
  // A dynamic value for a FutureOr<T>? makes T Object, which has no null.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L896-L903
  'LibTest/async/Future/Future.value_A01_t01.dart': _dynamicFuture,
  'LibTest/async/Stream/Stream.fromFutures_all_t01.dart': _dynamicFuture,
  'LibTest/async/Stream/Stream.fromIterable_all_t01.dart': _dynamicFuture,
  'LibTest/async/Stream/Stream.multi_all_t01.dart': _dynamicFuture,
  'LibTest/async/Stream/Stream.periodic_all_t01.dart': _dynamicFuture,
  'LibTest/async/StreamController/'
          'StreamController.broadcast_Stream_all_A01_t01.dart':
      _dynamicFuture,
  'LibTest/async/StreamController/'
          'StreamController.broadcast_Stream_all_A02_t01.dart':
      _dynamicFuture,
  'LibTest/async/StreamController/stream_all_A01_t01.dart': _dynamicFuture,
  'LibTest/async/StreamController/stream_all_A02_t01.dart': _dynamicFuture,
  // String.compareTo in dart:core's string.dart.
  'LibTest/core/String/compareTo_A01_t01.dart':
      'expects -1 and 1, where only the sign is guaranteed',
  // All constructors of Float32x4, Int32x4 and Float64x2 are factories, and a
  // factory gives what its body returns, which can be an object that was there
  // before. So two with the same bits can be one object, which by Object.== in
  // dart:core's object.dart equals itself. What withX and its like call new has
  // the lanes asked for, and nothing says that it is no other one with them.
  // https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12448-L12456
  for (final lane in ['W', 'X', 'Y', 'Z']) ...{
    '${_typedData}Float32x4/with${lane}_A01_t01.dart': _sameLanes,
    '${_typedData}Int32x4/with${lane}_A01_t01.dart': _sameLanes,
    '${_typedData}Int32x4/withFlag${lane}_A01_t01.dart': _sameLanes,
  },
  '${_typedData}Float32x4/operator_equality_A01_t01.dart': _sameLanes,
  '${_typedData}Float64x2/operator_equality_A01_t01.dart': _sameLanes,
  for (final list in ['Float32x4List', 'Float64x2List', 'Int32x4List'])
    for (final member in ['contains', 'indexOf', 'lastIndexOf', 'toSet'])
      '$_typedData$list/${member}_A01_t01.dart': _sameLanes,
  '${_typedData}Float32x4List/indexOf_A02_t01.dart': _sameLanes,
  '${_typedData}Float32x4List/lastIndexOf_A02_t01.dart': _sameLanes,
  // The others are declared in dart:io and dart:_http. Directory.delete:
  // a link that resolves to a directory counts as one, and goes.
  'LibTest/io/Directory/delete_A02_t05.dart': _linkedDirectory,
  'LibTest/io/Directory/deleteSync_A02_t06.dart': _linkedDirectory,
  'LibTest/io/Directory/exists_A02_t02.dart': _linkedDirectory,
  'LibTest/io/Directory/existsSync_A02_t02.dart': _linkedDirectory,
  // GZipCodec.windowBits: the logarithm of the size of the history, which for 8
  // holds what the data repeats after 256 bytes.
  'LibTest/io/GZipCodec/windowBits_A01_t01.dart':
      'expects a history of 256 bytes not to reach 256 bytes back',
  // HttpResponse.bufferOutput: nothing tells how long the output is kept.
  'LibTest/io/HttpClient/idleTimeout_A02_t01.dart':
      'expects two writes, two seconds apart, to come as one event',
  // InternetAddress.address: the hexadecimal representation.
  'LibTest/io/InternetAddress/InternetAddress_A01_t02.dart': _leadingZeros,
  'LibTest/io/InternetAddress/address_A02_t01.dart': _leadingZeros,
  // Process.start: the parent's variables, with those given taking precedence.
  'LibTest/io/Process/start_A03_t01.dart':
      'expects variables of the environment in an order that nothing tells',
  // RawDatagramSocket.bind: all listeners at an address have to reuse it.
  'LibTest/io/RawDatagramSocket/bind_A03_t08.dart':
      'expects a socket that does not reuse an address to share it',
  // RawDatagramSocket.receive: null if there are no datagrams.
  'LibTest/io/RawDatagramSocket/receive_A01_t02.dart':
      'expects null for a datagram without bytes, which is one',
  // Stdin.echoMode and lineMode: modes of the local terminal.
  'LibTest/io/Stdin/echoMode_A01_t01.dart': _terminal,
  'LibTest/io/Stdin/lineMode_A01_t01.dart': _terminal,
  // WebSocket.addError: sends no error event to the remote peer.
  'LibTest/io/WebSocket/connect_A01_t02.dart':
      'expects an error that one side adds to reach the other',
};

const _typedData = 'LibTest/typed_data/';
const _sameLanes = 'expects two values with the same lanes to be two objects';
const _typeText =
    'expects a format of Type.toString, which has no guaranteed one';
const _linkedDirectory =
    'expects a directory not to be found or deleted through a link to it';
const _dynamicFuture =
    'expects a Future that is made of a dynamic value to be one of dynamic';
const _leadingZeros = 'expects an address to keep the zeros it was given with';
const _terminal = 'reads a mode of a terminal, which the input is not';
const _secondSwitch = 'expects an error behind another one not to be told';
const _setterType = 'expects a setter to have to fit the getter of its name';
const _loopAssigns =
    'expects a variable that a loop assigns to be definitely unassigned';

/// The libraries a test may import. The others are for the web or mirrors.
const _libraries = {
  'async',
  'collection',
  'convert',
  'core',
  'developer',
  'ffi',
  'io',
  'isolate',
  'math',
  'typed_data',
};

/// What tests ask for that no version of the language has: static extensions and
/// variance are drafts, the others wait for a version to come. A test that asks
/// for anything else runs, whatever a tool calls an experiment.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/README.md#L72-L75)
const _drafts = {
  'augmentations',
  'remove-old-function-syntax',
  'single-combinators',
  'static-extensions',
  'variance',
};

/// Why the test is not for dartc, if it is not.
String? _outOfScope(String source) {
  for (final option in RegExp(
    r'^// SharedOptions=.*--enable-experiment=(\S+)',
    multiLine: true,
  ).allMatches(source)) {
    for (final feature in option[1]!.split(',')) {
      if (_drafts.contains(feature)) {
        return 'needs $feature, which no version of the language has';
      }
    }
  }
  if (RegExp(r'//#').hasMatch(source)) return 'is a multitest';
  if (RegExp(r'triggerGc|TEST_\w+_LIB|Dart_Invoke').hasMatch(source)) {
    return 'calls C functions that only the Dart SDK builds';
  }
  if (source.contains('spawnUri(') && !source.contains('Expect.fail(')) {
    return 'runs a script that a compiled program does not hold';
  }
  if (source.contains('Isolate.immediate') &&
      source.contains(RegExp(r'while\s*\(true\)'))) {
    return 'interrupts an isolate, which a system may or may not have a way to';
  }
  for (final library in RegExp(
    r'''import\s+['"]dart:(\w+)''',
  ).allMatches(source)) {
    if (!_libraries.contains(library[1])) {
      return 'imports dart:${library[1]}, which dartc leaves out';
    }
  }
  if (source.contains('// [web]') &&
      source.contains('// [analyzer]') &&
      !source.contains('// [cfe]')) {
    return 'expects an error in JavaScript interop, which dartc leaves out';
  }
  if (source.contains(r'Unexpected event $event')) {
    return 'takes the closed event for an error, which RawSocketEvent declares '
        'for a RawSecureSocket too';
  }
  if (source.contains('// [cfe]') && !source.contains('// [analyzer]')) {
    return 'expects an error from the common front end only';
  }
  return null;
}

/// The files of the test at [path] that mark errors, by absolute path, or
/// null for a run-time test. A test can mark errors in the libraries and
/// parts it refers to.
Map<String, Set<int>>? _errors(String path, Set<int>? places) {
  final marked = <String, Set<int>>{};
  final pending = [File(path).absolute.path], seen = <String>{};
  while (pending.isNotEmpty) {
    final file = File(pending.removeLast());
    // A test may refer to a missing file to see it refused.
    if (!seen.add(file.path) || !file.existsSync()) continue;
    final source = file.readAsStringSync();
    if (_errorLines(source) case final lines?) marked[file.path] = lines;
    for (final reference in _reference.allMatches(source)) {
      if (!reference[1]!.contains(':')) {
        pending.add(file.parent.uri.resolve(reference[1]!).toFilePath());
      }
    }
  }
  // A part that says it is a library, too, is wrong. One compiler tells it
  // there, and the other one where the part is named.
  if (path.contains('/Parts-with-imports/grammar_A05')) {
    for (final file in seen.where((file) => file.endsWith('_lib.dart'))) {
      marked[file] = {};
    }
  }
  if (marked.isEmpty) return null;
  marked[File(path).absolute.path]?.addAll(places ?? const {});
  // A library whose `part of` names a reserved word is wrong itself, and not
  // only the test that imports it.
  if (path.contains('/Reserved_Words/')) {
    for (final file in seen.where((file) => file.endsWith('_lib.dart'))) {
      marked[file] ??= {10};
    }
  }
  return marked;
}

final _reference = RegExp(
  r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

/// The 1-based lines that [source] marks as errors, or null if it marks none.
/// An empty set accepts an error on any line. Two compilers can have a mark
/// each, and either place is right. A static warning is not an
/// error, so a program with one still runs. What the common front end does not
/// report anywhere in the file is a warning too.
/// [Errors and warnings](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L1321-L1326)
Set<int>? _errorLines(String source) {
  if (source.contains('@compile-error')) return {};
  final marked = <int>{}, others = <int>{};
  var marks = 0;
  for (final (i, line) in source.split('\n').indexed) {
    final text = line.replaceFirst(_indentation, '');
    if (!text.startsWith('//')) {
      marks = i + 1;
    } else if (_errorLine.firstMatch(text) case final match?) {
      marks = int.parse(match[1]!);
    } else if (text.startsWith('// [analyzer]') &&
        !text.contains('STATIC_WARNING')) {
      marked.add(marks);
    } else if (text.startsWith('// [cfe]')) {
      others.add(marks);
    }
  }
  return marked.isEmpty || others.isEmpty ? null : {...marked, ...others};
}

/// Not what else Unicode takes as white space: a test may name it as an error.
final _indentation = RegExp(r'^[ \t]+');

/// Markers after this comment are for the line it names, where no comment can
/// follow the line itself.
final _errorLine = RegExp(r'^// \[error line (\d+), column \d+');

Future<void> _refused(
  Future<Object> build,
  Map<String, Set<int>> marked,
) async {
  try {
    await build;
  } on CompileFailure catch (failure) {
    final found = [
      for (final problem in failure.problems)
        if (!isUnsupported(problem))
          if (marked[File(problem.path).absolute.path] case final lines?)
            (lines, problem.line),
    ];
    expect(found, isNotEmpty, reason: '$failure');
    final unmarked = [
      for (final (lines, line) in found)
        if (lines.isNotEmpty && !lines.contains(line)) line,
    ];
    expect(unmarked, isEmpty, reason: '$failure');
    return;
  }
  fail('Expected a compile-time error in ${marked.keys.join(', ')}.');
}

/// What [problem] says is not supported, without the program's own text.
String _reason(SourceProblem problem) => problem.message
    .substring(unsupported.length)
    .split(RegExp(r': `|\.$'))
    .first;

/// Prints what `tool/co19_report.dart` reads of the current test.
void _report(Map<String, Object> facts) => print('co19 ${jsonEncode(facts)}');
