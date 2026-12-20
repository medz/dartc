# Native calls

Run `dart run bench/mixed_calls.dart <base-ref> <base-dartc> <dartc> <mode> [names...]` from
the checkout root. The two executable paths refer to compilers built by
the same seed. See [the measurement protocol](../README.md#native-references).
Use `apps` for both applications and all six programs from `bench/run.dart`,
`check` for selection, output and independent thread observations,
`small` for short inputs, `revisions` for paired measurements,
`whole` for process time, `hot` for the interval from the completed marker
write to the first result write, and `sdk` for the two SDK comparisons.
In hot mode the [Darwin probe](heap_calls/hot.c) reads the raw monotonic
clock in the writer and sends both timestamps over a separate pipe.
On Linux the [parent](heap_calls/linux_hot.h) traces its own child at
the two writes to stdout. This also observes a program entering the
kernel directly. A seccomp filter lets the child run without stops on
other system calls. The measured interval includes the cost of resuming
the writer after the first write and stopping it at the second. Use the
same probe for each arm and longer inputs for short intervals. The
runner checks the full output independently and rejects missing, partial
or nonpositive measurements. Whole-process measurements use neither probe.
Set `DARTC_BENCH_LOG` to retain each individual reading. To repeat a noisy
comparison with longer inputs, pass e.g. `hot state=64000000 collect=16000000`.
This changes the loop bound in all three sources and the independent answer.
A single-trip
loop around one body forces a mixed crossing. Only remove those two
lines to produce its strict control. Neither native reference sees an
extra iteration. The ordinary and strict commands both exercise the
no-crossing control and the [many](../../test/crossing/objects.dart) source.
The latter uses two million trips in the full runs and [heap controls](heap_calls/).
For each mixed executable the runner requires the SSA caller and its
imported callee by name in a second build with `--symbols`, then checks
that its text section matches the measured executable byte for byte.
For the other inputs the [caller](mixed_calls/caller.c) links against
[optimized C](mixed_calls/kernel.c) or the corresponding assembly kernel
([ARM64](mixed_calls/arm64.S), [x64](mixed_calls/x64.S)).

Use `crossover` to vary both trip counts from zero to 24 million, then
give the second call one eighth as many iterations as the first. Compare
the serial executable with `--parallel=auto` and `--parallel=1,none`,
including start, scheduling and join. The serial build must be byte
identical with or without `--parallel=0`. Thread observations run separately
from timings. A serial control must have no joins. For `1,none`, the probe
requires a join when the first call has at least 524,288 trips, including
on custom inputs. For example, `check workers=0` runs 11 and 12 trips
and allows both calls to stay on the caller. The probe reports the actual
choice for each input. Each `joined` line gives caller CPU, worker CPU and wall time
in nanoseconds. A CPU sum exceeding elapsed time demonstrates overlap.

```dart state.dart
int balance = 17;
int accrue(int old, int i) => (old * 31 + i) & 16777215;
int step(int i) {
  do {
    balance = accrue(balance, i);
  } while (false);
  return balance;
}
int run(int n) {
  var sum = 0;
  for (var i = 0; i < n; i++) {
    sum += step(i);
  }
  return sum;
}
void main(List<String> args) {
  print(run(8000000 + args.length));
  print(balance);
}
```

```dart collect.dart
final class Node(final int value, final Node? next);
int read(Node? x) => x == null ? 0 : x.value;
Node push(Node? before, int i) {
  do {
    return Node(i + read(before), before);
  } while (false);
}
int run(int n) {
  Node? last;
  var sum = 0;
  for (var i = 0; i < n; i++) {
    final previous = i % 64 == 0 ? null : last;
    last = push(previous, i + 1);
    sum += read(previous) + last.value;
  }
  return sum;
}
void main(List<String> args) {
  print(run(2000000 + args.length));
}
```

```dart local.dart
int run(int n) {
  var balance = 17;
  var sum = 0;
  for (var i = 0; i < n; i++) {
    balance = (balance * 31 + i) & 16777215;
    sum += balance;
  }
  return sum + balance;
}
void main(List<String> args) {
  print(run(8000000 + args.length));
}
```

```dart workers.dart
int mix(int n, int h) {
  for (var i = 0; i < n; i++) {
    h = (h * 3 + 1) & 255;
  }
  return h;
}
int observe(int i) {
  do {
    return i + 7;
  } while (false);
}
int together(int n) => mix(n, 37) + mix(n + 1, 53) + observe(n);
void main(List<String> args) {
  print(together(24000000 + args.length));
}
```
