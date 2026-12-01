# BoringSSL release assets

The checked-in assets in `src/sdk/native/io/boringSslTls/` are the code, data and relocations from the archive members linked into `symbols.c`. The compiler links them in memory. Building an application requires only dartc.

The source revision is `c7eb007fd10627f1abb41a3e368b85e24cd20af9`, as pinned by Dart 3.14. The build uses `OPENSSL_SMALL` and the assembly sources from BoringSSL's manifest. The macOS build targets ARM64 and macOS 11 with Apple clang. Both Linux targets use GCC 12.2.0 and its C++ runtime source compiled with exceptions disabled. Their linked images import libc and libm. Each asset includes its license notices, which also appear in the resulting program and the pub package. [BoringSSL source](https://github.com/google/boringssl/tree/c7eb007fd10627f1abb41a3e368b85e24cd20af9) · [GCC runtime source](https://github.com/gcc-mirror/gcc/blob/releases/gcc-12.2.0/libstdc%2B%2B-v3/src/c%2B%2B11/functexcept.cc)

Run the builder on each target system, or use the same Linux containers as the compiler tests. In the latter case the temporary directory must have the same path inside the container. The builder checks the SHA-256 of its source inputs before use. Pass `--archive` and `--gcc-source` to rebuild from cached sources offline.

```sh
python3 -B tool/boringssl/build.py -j 4
TMPDIR=/private/tmp python3 -B tool/boringssl/build.py --container dartc-linux-arm64 -j 4
TMPDIR=/private/tmp python3 -B tool/boringssl/build.py --container dartc-linux-x64 -j 4
```

`elf.py` and `macho.py` read the release toolchain's relocatable object. `pack.py` resolves references within the code area, builds pointer tables, and preserves relocations to the separate read-only and writable objects and platform symbols. The target image writer supplies their final addresses. The code area starts on a page boundary so internally resolved ARM64 page references keep their meaning throughout final linking.
