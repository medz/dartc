part of '../dartc_runtime.dart';

/// Installs the signal stack and the handler of an exhausted stack for the
/// main thread of a command. A program calls it before Dart starts, and only
/// if its calls can nest without a limit.
const watchStack = (library: 'dartc:runtime', name: 'watchStack');
const stackExhausted = (library: 'dartc:runtime', name: 'stackExhausted');
const signalReturn = (library: 'linux', name: 'signalReturn');
const signalStack = 'dartc.signalStack';
const _exhaustedText = 'dartc.stackExhausted';

/// Enough for a kernel frame with every vector register on all targets.
const signalStackBytes = 64 * 1024;

/// The text the handler of [stackExhausted] writes.
final stackMessage = {
  _exhaustedText: textConstant('Unhandled exception: stack exhausted\n'),
};

const _alternateStack = (library: 'libc', name: 'sigaltstack');
const _errors = 2;

/// The layouts of siginfo_t, ucontext_t, stack_t and struct sigaction.
typedef SignalHost = ({
  bool linux,
  Declaration action,
  List<int> signals,
  int address,
  int stackPointer,
});

SignalHost signalHost({required bool linux, required bool arm64}) => linux
    ? (
        linux: true,
        action: const (library: 'libc', name: 'rt_sigaction'),
        signals: const [11],
        address: 16,
        stackPointer: arm64 ? 432 : 160,
      )
    : (
        linux: false,
        action: const (library: 'libc', name: 'sigaction'),
        // A page without access is a bus error on Darwin.
        signals: const [10, 11],
        address: 24,
        stackPointer: 264,
      );

/// Arities of the calls of [stackServices].
Map<Declaration, int> stackCalls(SignalHost host) => {
  _alternateStack: 2,
  host.action: host.linux ? 4 : 3,
  if (!host.linux) ...const {
    (library: 'libc', name: 'write'): 3,
    (library: 'libc', name: '_exit'): 1,
  },
};

List<LirFunction> stackServices(
  SignalHost host, {
  required String Function(Declaration) symbol,
}) => [_watchStack(host, symbol), _onFault(host)];

/// Answers signal [number] with [handler], which is zero for the default.
void _setAction(
  WordBlock b,
  SignalHost host,
  ValueId number,
  ValueId handler, {
  ValueId? restorer,
}) {
  final action = b.add(StackSpace(32)), zero = b.number(0);
  b.write(action, 0, handler);
  if (host.linux) {
    // SA_ONSTACK, SA_RESTORER and SA_SIGINFO, then an empty mask.
    b.write(action, 8, b.number(0x0c000004));
    b.write(action, 16, restorer ?? zero);
    b.write(action, 24, zero);
    b.call(host.action, [number, action, zero, b.number(8)]);
  } else {
    // An empty mask, then SA_ONSTACK and SA_SIGINFO.
    b.write(action, 8, b.number(0x41 << 32));
    b.call(host.action, [number, action, zero]);
  }
}

LirFunction _watchStack(SignalHost host, String Function(Declaration) symbol) {
  final f = WordBuilder(watchStack), b = f.block();
  final stack = b.add(StackSpace(24)), zero = b.number(0);
  final size = b.number(signalStackBytes);
  b.write(stack, 0, b.add(DataAddress(signalStack)));
  b.write(stack, 8, host.linux ? zero : size);
  b.write(stack, 16, host.linux ? size : zero);
  b.call(_alternateStack, [stack, zero]);
  final handler = b.add(DataAddress(symbol(stackExhausted)));
  final restorer = host.linux ? b.add(DataAddress(symbol(signalReturn))) : null;
  for (final signal in host.signals) {
    _setAction(b, host, b.number(signal), handler, restorer: restorer);
  }
  b.end = Return(zero);
  return f.finish();
}

/// Frames touch their pages in order, so an exhausted stack faults close to
/// the stack pointer. Any other fault returns to its instruction, which then
/// meets the default action.
LirFunction _onFault(SignalHost host) {
  final f = WordBuilder(stackExhausted), b = f.block(3);
  final report = f.block(), other = f.block();
  final [number, info, context] = b.parameters;
  const reach = 64 * 1024;
  final registers = host.linux ? context : b.read(context, 48);
  final distance = b.add(
    SubI64(b.read(info, host.address), b.read(registers, host.stackPointer)),
  );
  b.end = Branch(
    b.add(UnsignedLessI64(b.offset(distance, reach), b.number(2 * reach))),
    report.edge(),
    other.edge(),
  );
  final text = report.add(DataAddress(_exhaustedText));
  final data = report.offset(text, 8), length = report.read(text, 0);
  if (host.linux) {
    report.call(writeDiagnostic, [data, length]);
  } else {
    report.call(
      const (library: 'libc', name: 'write'),
      [report.number(_errors), data, length],
    );
  }
  final status = report.number(1);
  report.call(
    host.linux ? _exitGroup : const (library: 'libc', name: '_exit'),
    [status],
  );
  report.end = Return(status);
  final signal = other.add(ZeroExtendI32(number));
  _setAction(other, host, signal, other.number(0));
  other.end = Return(signal);
  return f.finish();
}
