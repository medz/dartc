/// Who goes on after a wait, for a stack trace. A library of its own, since a
/// program that uses anything of the event loop runs that, and one that only
/// takes traces must not.
library;

/// What makes an `async` body go on after a wait, which knows who waits for it.
abstract interface class ResumedBody() {
  /// For each body that waits for this one, where that goes on and the line at
  /// which it stopped.
  List<int> callers();
}

/// Set while a body goes on like that, in a program that records traces.
ResumedBody? resumedBody;
