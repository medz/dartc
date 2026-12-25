# What this package promises about secrets

Nobody outside the project has audited this code. Report a vulnerability as the
[security policy](https://github.com/medz/dartc/security/policy) of the
repository says.

## Time

How long the code runs, and which memory it uses, must not tell what a key or
another secret is. The code is written for that:

- A secret is added, subtracted, multiplied, shifted by a known distance and
  combined bit by bit. It is never compared, never an index, never divided and
  never the distance of a shift.
- Secrets are in lists of a fixed type and size, such as `Uint32List`.
- A number made from a secret stays from −2^62 to 2^62 − 1, which the Dart VM
  holds without an object of its own. SHA-384, SHA-512, AES-GCM, X25519 and the
  curves of NIST are the exceptions. Their words, or products, have 64 bits.
  Whether the Dart VM allocates for one of these can depend on a secret, and so
  can the time.
- Signatures are checked with `BigInt`, whose time tells the numbers. All of
  them are public.

That a sealed text was altered is no secret, and shows. Where it was altered
does not.

What that is worth depends on the compiler:

- **dartc**: checked for each change, on Linux x64 and ARM64. A program computes
  with each of several secrets, and every instruction it executes, and every
  address it reads or writes, must be the same from its start to its end. No
  division may take a secret. Valgrind also follows a secret through the
  program, and reports any branch or address that it decides. The check covers
  that program, so it is evidence, not a proof. It does not see what a processor does ahead
  of the program, one that fetches from what looks like an address in the data,
  or one whose multiplication takes longer for some numbers.
- **The Dart SDK**: not checked. The Dart VM compiles a function again while it
  runs, may turn a mask into a branch, and may allocate an object for a number
  beyond 2^62. Where it compresses pointers, that limit is 2^30.
- Processors with 32 bits are out of scope.

## Memory

Keys are overwritten after use. In a program that dartc compiles, that removes
them. The Dart VM moves objects, and may leave a copy behind. Neither promises
anything about registers, the stack or what the system writes to disk.
