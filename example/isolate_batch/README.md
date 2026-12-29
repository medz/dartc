# Call an isolate-backed batch from C

> [!IMPORTANT]
> dartc has not compiled this example since 0.8.0: a library cannot start
> isolates yet, so `Isolate.run` and `Isolate.spawn` are refused in one.
> dartc 0.7.0 does, with `--kind static` instead of `build` and `--emit static`.

The caller supplies one input and one output byte per slot. Each ASCII letter
becomes uppercase; a nonletter produces zero in its own slot. Dart copies the
input into a Dart list, runs the batch in a worker with `Isolate.run`, then
writes the results to the C buffer on the calling isolate. Neither pointer is
sent to the worker. C owns both buffers and keeps them alive until the call
returns; no allocation needs to be freed across the language boundary.

In dartc, host threads enter a given library serially. The same thread can
reenter it, and **only the outermost call** runs the event loop before it
returns. Here `uppercase_batch` is that outermost call, so the caller can
check every slot immediately, without polling or sleeping. Use result slots
for expected errors: an uncaught Dart exception escaping an export terminates
the host process.

## Run

From the repository root with Dart SDK 3.14, the native `dartc` command and a
host C compiler (tested on macOS ARM64):

```sh
dart pub get
mkdir -p build/isolate_batch
dartc example/isolate_batch/batch.dart --emit static \
  -o build/isolate_batch/libbatch.a --header build/isolate_batch/batch.h
cc -std=c11 -Ibuild/isolate_batch example/isolate_batch/main.c \
  build/isolate_batch/libbatch.a -lm -o build/isolate_batch/caller
./build/isolate_batch/caller
```

```text
batch 1: 65 66 0
batch 2: 0 90 81
```

In the first batch `a` changes to `A` (65), `B` stays `B` (66), and `!`
returns the error byte (0). The second batch reuses the same output buffer
with different inputs; all three slots must change.
