// Throwing leaves the functions between the throw and the innermost call that
// has a handler. They need not do anything themselves.
import 'machine.dart';
import 'returns.dart';

/// Throws [exception] with [trace].
Never raise(Object exception, Object trace) =>
    raiseFrom(frameAddress(), exception, trace);

/// Throws [exception] with [trace] from the function with [frame], to those
/// that called it.
Never raiseFrom(int frame, Object exception, Object trace) {
  while (frame != 0) {
    // A frame starts with the caller's, then where it returns to.
    final target = findReturn(handlers(), load64(frame + 8) - codeStart());
    frame = load64(frame);
    if (target != 0) resume(frame, codeStart() + target, exception, trace);
  }
  trap();
}

/// Throws [exception] with [trace] to the function with [frame], skipping the
/// handlers of those it calls.
Never raiseTo(int frame, Object exception, Object trace) {
  var at = frameAddress();
  while (at != 0) {
    final target = findReturn(handlers(), load64(at + 8) - codeStart());
    at = load64(at);
    if (target != 0 && at == frame) {
      resume(at, codeStart() + target, exception, trace);
    }
  }
  trap();
}
