# FFI package tests

With the pinned Dart SDK and the workspace resolved, run from the repository root:

```sh
dart test pub/dartc_ffi/test
```

They resolve small libraries with the running SDK's `dart:ffi` and check what
`@Native` and `@DefaultAsset` give, as `Native.assetId` documents.
The ABI mapping test resolves public `Abi` constants for every target,
including a reference through another constant.
