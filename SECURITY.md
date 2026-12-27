# Security policy

## Supported versions

Fixes go into the latest release, and for a while into the minor version
before it, as [CONTRIBUTING.md](CONTRIBUTING.md#earlier-versions) says. Please
check that a problem is still there before reporting.

## Reporting a vulnerability

Report it privately through
[GitHub security advisories](https://github.com/medz/dartc/security/advisories/new).
Do not open a public issue.

Include the dartc version or commit, the host and target, and the smallest
program and command that show the problem.

In scope are the compiler, the code it puts into the programs and libraries
it builds, and the release archives. A compiled program that reads or writes
memory it should not, on input that the Dart language defines, is a
vulnerability of dartc. A bug in the Dart program being compiled is not.

You will get an answer within a week. Once a fix is released, the advisory is
published with credit to you unless you prefer otherwise.
