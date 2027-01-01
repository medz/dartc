part of '../dartc_runtime.dart';

/// Installs the handler of an exhausted stack for the main thread of a command.
/// A program calls it before Dart starts, and only if its calls can nest without
/// a limit. That for Windows is in the package of Windows.
const watchStack = Declaration(library: 'dartc:runtime', name: 'watchStack');
const _watchThread = Declaration(library: 'dartc:runtime', name: 'watchThread');
const stackExhausted = Declaration(
  library: 'dartc:runtime',
  name: 'stackExhausted',
);
const signalStack = 'dartc.signalStack';
const stackExhaustedText = 'dartc.stackExhausted';

/// The text the handler of [stackExhausted] writes.
final stackMessage = {
  stackExhaustedText: textConstant('Unhandled exception: stack exhausted\n'),
};

const errorOutput = 2;

/// Those that are written in Dart, where Windows has its own, and those of them
/// that only the threads of isolates need, of which Windows has the first.
const overflowFunctions = [watchStack, stackExhausted];
const exhaustedIsolateFunctions = [
  isolateExhausted,
  _releaseIsolate,
  _watchThread,
];

/// What those call by the names there, with how many arguments.
const overflowCalls = <String, (Declaration, int)>{
  'setAlternateStack': (Declaration(library: 'libc', name: 'sigaltstack'), 2),
  'setKernelAction': (Declaration(library: 'libc', name: 'rt_sigaction'), 4),
  'setAction': (Declaration(library: 'libc', name: 'sigaction'), 3),
  'writeDiagnostic': (writeDiagnostic, 2),
};
