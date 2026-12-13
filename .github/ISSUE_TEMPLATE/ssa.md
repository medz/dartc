---
name: SSA implementation
about: Define the program, language guarantees and native acceptance for a compiler change.
---

## Program and contract

<!-- Give the smallest real caller and a case that needs the general behavior.
Link the pinned language clause, public SDK declaration or ABI. What may the implementation choose? -->

## Design in pub/

<!-- Derive the work from these requirements. Identify the responsible stage, the last caller and any src/ code to delete. Never port a legacy or VM implementation. -->

## Acceptance

Follow [native acceptance](https://github.com/medz/dartc/blob/main/ARCHITECTURE.md#native-acceptance) and #244.

- [ ] Name the actual SSA bodies and run the default and strict cases on macOS ARM64, Linux ARM64 and Linux x64. Identify any platform-specific contract.
- [ ] Cover eligible native work and required serial behavior in this change (#392).
- [ ] Bind algorithms to actual output in `tool/formal.dart`.
- [ ] Name the workloads, equivalent hand-written C and assembly controls, and how to measure time, text, linked bytes, peak RSS and compiler cost. Meet C speed per workload and host (#285).
