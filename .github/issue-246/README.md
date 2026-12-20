# Issue 246 reproduction files

The measured dartc revision is [1d1636be](https://github.com/medz/dartc/tree/1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197).
The branch used a second checkout for the controls. The measurements
ran on native macOS ARM64, Linux ARM64 and Linux x64 outside normal CI.
The compiler and the benchmark tools came from the fixed checkout.

- [Job index](campaigns.json) links labels and upload digests to the
  controller commit used for each activity. Its
  `.github/workflows/issue-246.yml` contains the commands. The separate
  [identity](identity.json) and [relink](relink.json) runs rebuild
  artifacts. [Interrupted runs](interrupted.json) have their own
  [records](report/interrupted/) and contribute no completed cases.
- [Generation and execution](report/matrix.csv), [library layouts](report/libraries.csv)
  and [linked images](report/images.csv) separate the ABI, caller and
  compiler. [Timing decisions](report/decisions.csv) give one row per
  host, activity and case. [All samples](raw.tar.xz) preserve the
  observations behind the [detailed arms](report/details.csv) and
  [benchmark blocks](report/receipts.md).
- [Bindings](bindings.tar.xz) preserve the SSA matrix artifacts and
  instruction inputs for the [proofs](proof/). The binaries are data
  for inspection. No SDK binaries are in either archive.
- [Original uploads](archives.tsv) list the Actions artifact number,
  SHA-256 and relative destination stem. The ZIP files can expire.
  [Packet digests](packets.sha256) cover the two archived subsets here.

## Replay the arithmetic and the instruction checks

Work from the root of a clean checkout of the measured revision.
Copy this directory into `build/issue-246`. Keep the directory structure
and use Dart 3.14 with the locked inputs. The instruction checks below
use macOS, LLVM and Lean 4.24.0.

```sh
set -e
dart pub get
dart run patchwork apply analyzer
D=build/issue-246
(cd "$D" && shasum -a 256 -c packets.sha256)
tar -xf "$D/raw.tar.xz" -C "$D"
dart run "$D/analyze/records.dart"
```

```sh
A=build/issue-246/analyze
P=build/issue-246/proof
tool=$(xcrun --find llvm-objdump)
tar -xf "$D/bindings.tar.xz" -C "$D"
dart run "$A/bindings.dart" "$tool"
lean "$P/Calls.lean"
dart run "$P/bind.dart" "$D/raw/matrix" "$tool" "$P"
lean "$P/Bound.lean"
lean "$P/Witnesses.lean"
if lean "$P/Negative.lean" > "$P/negative.log" 2>&1
then
  exit 1
fi
test "$(grep -c 'error: unsolved goals' "$P/negative.log")" -eq 9
dart run "$P/bind_fold.dart" "$D" "$tool"
lean "$P/Actual.lean"
lean "$P/Squares.lean"
lean "$P/Nodes.lean"
```
