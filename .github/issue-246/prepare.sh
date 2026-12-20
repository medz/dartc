#!/usr/bin/env bash
set -euxo pipefail
test "$(git rev-parse HEAD)" = 1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197
git rev-parse HEAD 'HEAD^{tree}' HEAD:src/sdk/std HEAD:pub HEAD:third_party/language HEAD:third_party/co19
date -u
uname -smr
ulimit -s
uptime
case "$(uname -sm)" in
  'Darwin arm64')
    asset=macos_arm64
    sha=bf41fc639220bcfe68962527370f217e227e0add03bea62391cd743e3674172c
    sysctl machdep.cpu.brand_string hw.logicalcpu hw.memsize
    sw_vers
    ;;
  'Linux aarch64')
    asset=linux_arm64
    sha=8a337cbb65ef355209b6d7044b8cece5b185da8aa62e018a7c819e131dc21673
    ;;
  'Linux x86_64')
    asset=linux_x64
    sha=689ce50bee1bce09fa2e3ff7b575dd1c68ed97fb63913bd03d8f71551a0e3205
    ;;
  *) exit 1 ;;
esac
if [[ $(uname) == Linux ]]; then
  lscpu
  nproc
  grep Cpus_allowed_list /proc/self/status
  if [[ -f /sys/fs/cgroup/cpu.max ]]; then cat /sys/fs/cgroup/cpu.max; fi
fi
cc --version
clang --version
python3 --version
dart --version
dart pub get
dart run patchwork apply analyzer
echo 'ec97898b138a28d85a282379e31178b0731d6d3d20b3c3746aa30237e50248b7  pubspec.lock' | shasum -a 256 -c -
shasum -a 256 patches/analyzer@14.7.0.patch pubspec.lock
cp pubspec.lock build/results/
clang -O2 -g0 bench/native/heap_calls/clock.c -o build/clock
if [[ $(uname) == Darwin ]]; then
  clang -O2 -dynamiclib test/parallel/observe.c -o build/observe
else
  clang -O2 -fPIC -shared test/parallel/observe.c -ldl -pthread -o build/observe
fi
mkdir -p build/seed
curl -fLSs --retry 3 "https://github.com/medz/dartc/releases/download/v0.6.2/dartc-$asset.tar.xz" -o build/seed/package.tar.xz
echo "$sha  build/seed/package.tar.xz" | shasum -a 256 -c -
tar -xf build/seed/package.tar.xz -C build/seed dartc
file build/seed/dartc
build/seed/dartc --help
build/clock build/seed/dartc tool/build.dart -o build/dartc-build
build/clock build/dartc-build --checkout="$PWD" --with="$PWD/build/seed/dartc" | tee build/results/build.txt
file build/dartc
build/dartc --help
entry=$(sed -n 's/^Compiler entry //p' build/results/build.txt)
shasum -a 256 build/seed/dartc build/dartc-build build/dartc "$entry"
wc -c build/seed/dartc build/dartc-build build/dartc "$entry"
git diff --exit-code --stat
