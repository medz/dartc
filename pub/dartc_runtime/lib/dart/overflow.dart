part of 'runtime.dart';

/// What answers an exhausted stack on Linux and macOS, in a program whose calls
/// can nest without a limit. The text that it writes has its length before it.

external int setAlternateStack(int stack, int former);

/// As sigaction of the kernel of Linux and of the C library.
external int setKernelAction(int signal, int action, int former, int maskBytes);
external int setAction(int signal, int action, int former);
external int writeDiagnostic(int from, int bytes);

/// The addresses of the signal stack of a program without isolates, of the text,
/// and of what follows an exhausted stack.
external int signalStack();
external int exhaustedText();
external int exhaustedCode();
external int isolateExhaustedCode();

/// Installs the signal stack and the handler for the main thread of a command,
/// before Dart starts.
void watchStack() {
  if (_hasIsolates) {
    watchThread();
  } else {
    _useSignalStack(signalStack());
  }
  final handler = exhaustedCode();
  _answerSignal(11, handler, _isLinux ? signalReturn() : 0);
  // A page without access is a bus error on Darwin.
  if (isDarwin) _answerSignal(10, handler, 0);
}

/// Lets the handlers of the thread of an isolate run on the stack in its block.
void watchThread() {
  final cleared = loadInt64(isolateTemplate() + templateCleared);
  _useSignalStack(isolateState() + isolateStackBase + cleared);
}

void _useSignalStack(int place) {
  final stack = stackWords(3);
  store64(stack, place);
  store64(stack + (_isLinux ? 8 : 16), 0);
  store64(stack + (_isLinux ? 16 : 8), signalStackBytes);
  setAlternateStack(stack, 0);
}

/// Answers [signal] with [handler], which is zero for the default. On Linux that
/// ends at [restorer]. The system reads the low half of [signal].
void _answerSignal(int signal, int handler, int restorer) {
  final action = stackWords(4);
  store64(action, handler);
  if (isDarwin) {
    // An empty mask, then SA_ONSTACK and SA_SIGINFO.
    store64(action + 8, 0x41 << 32);
    setAction(signal, action, 0);
  } else {
    // SA_ONSTACK, SA_RESTORER and SA_SIGINFO, then an empty mask.
    store64(action + 8, 0x0c000004);
    store64(action + 16, restorer);
    store64(action + 24, 0);
    setKernelAction(signal, action, 0, 8);
  }
}

/// Frames touch their pages in order, so an exhausted stack faults close to the
/// stack pointer. Any other fault returns to its instruction, which then meets
/// the default action.
///
/// In a program with isolates only the first one takes the process with it. Any
/// other goes on at the start of its stack with the code that ends it.
int stackExhausted(int signal, int information, int context) {
  // The places in siginfo_t and ucontext_t, on Darwin after
  // __darwin_*_exception_state64.
  final address = isDarwin ? 24 : 16;
  final pointer = isDarwin ? (isArm64 ? 264 : 72) : (isArm64 ? 432 : 160);
  // Of these systems only Darwin on x64 has other registers in between.
  final counter = isDarwin && !isArm64 ? 144 : pointer + 8;
  final isolate = isDarwin ? (isArm64 ? 240 : 136) : (isArm64 ? 408 : 96);
  const reach = 64 * 1024;
  final registers = isDarwin ? loadInt64(context + 48) : context;
  final distance =
      loadInt64(information + address) - loadInt64(registers + pointer);
  if (distance < -reach || distance >= reach) {
    _answerSignal(signal, 0, 0);
    return 0;
  }
  final text = exhaustedText();
  if (isDarwin) {
    writeTo(2, text + 8, loadInt64(text));
  } else {
    writeDiagnostic(text + 8, loadInt64(text));
  }
  if (_hasIsolates) {
    // The signal stack is in the block, which starts at a multiple of its size.
    final last = loadInt64(isolateTemplate() + templateLast);
    final block = (stackWords(1) | last) - last;
    if (loadInt64(block + isolateMailbox) != 0) {
      // As after a call, for a stack that is aligned before each. A call of x64
      // leaves there where it returns.
      final top = loadInt64(block + isolateStackBase) + (isArm64 ? 0 : 8) - 80;
      store64(registers + pointer, top);
      store64(registers + isolate, block);
      store64(registers + counter, isolateExhaustedCode());
      return 0;
    }
  }
  if (isDarwin) exitProcess(1);
  exitGroup(1);
}

/// Runs at the start of the exhausted stack, all frames of which are gone. What
/// they were about to change can be in any state, so nothing of the heap is used
/// again.
Never isolateExhausted() {
  final block = isolateState();
  callWith(
    loadInt64(block + isolateAbandon),
    loadInt64(block + isolateMailbox),
  );
  if (isWindows) leaveIsolate();
  releaseIsolate();
}

/// Ends the thread, which answers no signal on the stack that goes.
Never releaseIsolate() {
  final stack = stackWords(3);
  store64(stack, 0);
  store64(stack + (_isLinux ? 8 : 16), _isLinux ? 2 : 4);
  store64(stack + (_isLinux ? 16 : 8), 0);
  setAlternateStack(stack, 0);
  leaveIsolate();
}
