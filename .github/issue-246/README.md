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
  SHA-256 and relative destination stem. A repeated Actions run can retire earlier uploads.
  [Packet digests](packets.sha256) cover all three archived subsets here.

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

### Recheck all products offline

The [archive list](archives.tsv) records the Actions ZIP
IDs, SHA-256 digests and destination paths. All 51 original ZIPs were
verified and independently extracted. GitHub no longer served the six
original `identity` and `relink` uploads after those activities were
run again. The [remaining files](members.tar.xz) together
with the first two packets reconstruct all 6,680 file contents from
the original runs. The three packets omit ZIP framing and timestamps.

Continue after extracting the first two packets. The commands below
check both index digests and every saved file against the original
extraction. Each available ZIP must also match its original digest.
Later uploads, including checks of the PR head, always require matching
ZIPs because they are outside the original index.

```sh
tar -xf "$D/members.tar.xz" -C "$D"
export DARTC_BASELINE_FILES=members
dart run "$A/hosts.dart" complete
dart run "$A/matrix.dart"
dart run "$A/wrappers.dart" "$tool"
dart run "$A/seven.dart" "$tool"
dart run "$A/sums.dart" "$tool"
dart run "$A/interrupted.dart" "$tool"
dart run "$A/self.dart" complete
dart run "$A/ordinary.dart"
dart run "$A/report.dart" complete
dart run "$A/mixed.dart" "$tool"
dart run "$A/identity.dart" "$tool" 1 1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197
dart run "$A/relink.dart" "$tool" 1 1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197
```

A fresh native run uses the corresponding controller checkout.
Toolchain or path differences may prevent byte matches.
