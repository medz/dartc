/// What dartc can be asked for.
enum Command(
  /// What follows its name.
  final String arguments,

  /// What it does, for the list of all.
  final String summary,

  /// What else its own help tells.
  final String description,
) {
  build(
    '[source.dart] [-o <output>] [options]',
    'Compile a program or a library to machine code.',
    'Without a source file, it is the program of the project. Without -o, it\n'
        'goes to build/. It needs no Dart SDK to run. Libraries that its\n'
        'packages bring go to lib/ beside it.',
  ),
  run(
    '[options] [program] [arguments]',
    'Compile a program and run it.',
    'The program is a source file, a package of the project or of pub.dev, as\n'
        'sass, sass@1.97.0 or coverage:format_coverage, or by default that of the\n'
        'project. Everything after it is passed to it, and dartc ends with its\n'
        'exit code. A project keeps the compiled program for the next time.',
  ),
  test(
    '[options] [files or directories]',
    'Compile the tests of a package and run them.',
    'The tests use package:test. Without a name, all files below test/ that end\n'
        'in _test.dart run, each in a process of its own. Assertions are checked.',
  ),
  check(
    '[source.dart] [options]',
    'Report the errors of a project, a program or a library.',
    'Without a source file, it is the whole project. Nothing is compiled. The\n'
        'packages that it uses are checked too.',
  ),
  format(
    '[--check] [files or directories]',
    'Format source files.',
    'Without a name, it is the whole project. The text is that of dart_style,\n'
        'which dartc gets and compiles once. It reads the page width from\n'
        'analysis_options.yaml.',
  ),
  symbolize(
    '<file>',
    'Put files and lines into a stack trace.',
    'It reads the trace from the standard input: dartc symbolize app.debug <\n'
        'trace.txt. The file is the one that dartc build -S wrote with the\n'
        'program. Any other text stays as it is.',
  ),
  init(
    '[directory]',
    'Start a project.',
    'It has a program, a library and a test. The name of the directory is that\n'
        'of the project. Without one, it is here. Files that are there stay as\n'
        'they are, and next to code it adds no example.',
  ),
  create(
    '[options] <template> [directory]',
    'Start a project from a template.',
    'A template is a project: user/repo on GitHub, with a directory in it or\n'
        'not, the address of another Git repository, or a directory, as ../near.\n'
        'Behind # stands a branch, tag or commit. The files are copied, with the\n'
        'name of the new project in place of the old one. None of them runs.\n\n'
        'A template is also a package, as jaspr or jaspr@0.23.5. Its program\n'
        'bin/create.dart runs with all that follows its name.',
  ),
  install(
    '[options]',
    'Install the packages that a project depends on.',
    'Versions stay as in pubspec.lock if they fit pubspec.yaml. Other commands\n'
        'do this too when it is needed.',
  ),
  add(
    '[options] <package> ...',
    'Add packages to a project.',
    'A package is a name, as http or http@^1.0.0, a directory, as ../near, or\n'
        'the address of a Git repository, with #<branch, tag or commit> or not.',
  ),
  remove(
    '<package> ...',
    'Remove packages from a project.',
    'Those that only they need go too.',
  ),
  update(
    '[options] [packages]',
    'Update all packages, or those that are named.',
    'They get the latest versions that pubspec.yaml allows.',
  );

  /// Whether it works on packages and compiles nothing.
  bool get isForPackages => index >= Command.init.index;
}

const _compiles = [Command.build, Command.run, Command.test, Command.check];
const _builds = [Command.build];
const _programs = [Command.build, Command.run, Command.test];

/// An option, and what the help of its [commands] says about it.
enum Option(
  final String name,
  final List<Command> commands,
  final String help, {

  /// What its value is, or null if it has none. The help puts it between `<`
  /// and `>`, so these stand around the `=` of a value with two parts.
  final String? value,

  /// Another way to write it.
  final String? short,
}) {
  output(
    '--output',
    _builds,
    'Write the program or the library to this file.',
    value: 'file',
    short: '-o',
  ),
  emit(
    '--emit',
    _builds,
    'What to make: exe (the default), object, static or shared.',
    value: 'kind',
  ),
  target(
    '--target',
    _builds,
    'The platform to build for, by default this machine:\n'
        'linux-x64, linux-arm64, macos-x64, macos-arm64,\n'
        'windows-x64 or windows-arm64. Also android-x64 or\n'
        'android-arm64 for a library, and ios-arm64 or\n'
        'ios-simulator-arm64 for an object or a static library.',
    value: 'target',
  ),
  header(
    '--header',
    _builds,
    'Write C declarations of the exported functions to this\n'
        'file.',
    value: 'file',
  ),
  isolatePerThread(
    '--isolate-per-thread',
    _builds,
    'Give each thread that calls a library its own isolate,\n'
        'so that they run at the same time and share no variables.',
  ),
  installName(
    '--install-name',
    _builds,
    'The name that programs use to load a macOS shared library.',
    value: 'name',
  ),
  define(
    '--define',
    _compiles,
    'Give String.fromEnvironment and the like this value.',
    value: 'name>=<value',
    short: '-D',
  ),
  enableAsserts('--enable-asserts', [.build, .run], 'Check assertions.'),
  noOptimize(
    '--no-optimize',
    _programs,
    'Compile in less time to a slower program.',
  ),
  watch(
    '--watch',
    [.run],
    'Run the program again each time that its source changes.\n'
        'Only what changed is compiled again, and to a slower\n'
        'program.',
  ),
  threads(
    '--threads',
    _programs,
    'The most threads that share independent work and garbage\n'
        'collections of the program. 1 leaves all to one thread.\n'
        'By default, the work and the free processors decide.',
    value: 'number',
  ),
  testName(
    '--name',
    [.test],
    'Run the tests whose names contain this regular expression.\n'
        'Of several, all have to match.',
    value: 'pattern',
    short: '-n',
  ),
  plainName(
    '--plain-name',
    [.test],
    'The same with a text in place of an expression.',
    value: 'text',
    short: '-N',
  ),
  tags(
    '--tags',
    [.test],
    'Run the tests with these tags, such as "slow && !web".',
    value: 'tags',
    short: '-t',
  ),
  excludeTags(
    '--exclude-tags',
    [.test],
    'Do not run the tests with these tags.',
    value: 'tags',
    short: '-x',
  ),
  preset(
    '--preset',
    [.test],
    'Use this preset of dart_test.yaml.',
    value: 'name',
    short: '-P',
  ),
  timeout(
    '--timeout',
    [.test],
    'How long a test may take, as 15s, 4x or none.',
    value: 'time',
  ),
  concurrency(
    '--concurrency',
    [.test],
    'The most files whose tests run at once, by default one for\n'
        'every two processors.',
    value: 'number',
    short: '-j',
  ),
  symbols(
    '--symbols',
    _programs,
    'Keep the names of functions for profilers and debuggers.',
  ),
  split(
    '--split',
    _builds,
    'Write what the program imports deferred to files in\n'
        '<output>.features. It loads them when they are needed.',
  ),
  saveDebuggingInfo(
    '--save-debugging-info',
    _builds,
    'Write the files and lines of calls to this file, and have\n'
        'stack traces tell where in the program each call is.',
    value: 'file',
    short: '-S',
  ),
  asset(
    '--asset',
    _programs,
    'Supply a code asset: a library file, which is placed in\n'
        'lib/ beside the program, system:<name> or process.',
    value: 'id>=<supply',
  ),
  noHooks(
    '--no-hooks',
    _programs,
    "Do not run the build hooks of the program's packages.",
  ),
  reportAssets(
    '--report-assets',
    _builds,
    'Print which build hooks ran and where the program finds\n'
        'each code asset.',
  ),
  noLibc(
    '--no-libc',
    _builds,
    'Fail if the result would need the C library of a Linux\n'
        'system, and tell what needs it. Other systems always\n'
        'have theirs.',
  ),
  diagnostics(
    '--diagnostics',
    _compiles,
    'How to print errors: text (the default), or json for one\n'
        'object on each line.',
    value: 'format',
  ),
  timings('--timings', _builds, 'Print how long each part of the build took.'),
  check('--check', [
    .format,
  ], 'Change no file, and end with 1 if one would change.'),
  yes('--yes', [.create], 'Run the program of a package without asking.'),
  locked('--locked', [
    .install,
  ], 'Fail if pubspec.lock does not fit, and leave it as it is.'),
  dev('--dev', [.add], 'Add what only the work on it needs.', short: '-d'),
  latest('--latest', [
    .update,
  ], 'Go beyond what pubspec.yaml allows, and change that.');

  /// How the help shows it.
  String get usage =>
      '${short == null ? '' : '$short, '}$name'
      '${value == null ? '' : ' <$value>'}';
}

/// The help for all of dartc.
String get usage {
  final text = StringBuffer(
    'Compile Dart to machine code.\n\n'
    'Usage: dartc <command> [arguments]\n'
    '       dartc <source.dart> [arguments]\n'
    '       dartc <package> [arguments]\n\n'
    'Commands:\n',
  );
  for (final command in Command.values) {
    _describe(text, command.name, command.summary);
  }
  text.write('\nOptions:\n');
  _describe(text, _help, 'Show this help, or that of a command.');
  _describe(text, '--version', 'Show the version of dartc.');
  text.write(
    '\nWithout a command, dartc runs a file or a package: dartc app.dart\n'
    'Run "dartc <command> --help" for the options of a command.',
  );
  return '$text';
}

/// The help for one [command].
String usageOf(Command command) {
  final Command(:name, :summary, :arguments, :description) = command;
  final text = StringBuffer(
    '$summary\n\nUsage: dartc $name $arguments\n\n$description\n\nOptions:\n',
  );
  for (final option in Option.values) {
    if (option.commands.contains(command)) {
      _describe(text, option.usage, option.help);
    }
  }
  _describe(text, _help, 'Show this help.');
  return '$text'.trimRight();
}

const _help = '-h, --help';

/// Writes [name] and beside it the lines of [help], in two columns.
void _describe(StringBuffer text, String name, String help) {
  const column = 26;
  var line = '  $name';
  if (line.length > column - 2) {
    text.writeln(line);
    line = '';
  }
  for (final part in help.split('\n')) {
    text.writeln('${line.padRight(column)}$part');
    line = '';
  }
}
