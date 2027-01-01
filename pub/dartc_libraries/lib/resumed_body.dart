/// Who goes on after a wait, for a stack trace. A library of its own, since a
/// program that uses anything of the event loop runs that, and one that only
/// takes traces must not.
library;

/// Set while an `async` body goes on after a wait, in a program whose traces tell
/// lines. It gives for each body that waits for this one where that goes on and
/// the line at which it stopped.
List<int> Function()? waitingBodies;
