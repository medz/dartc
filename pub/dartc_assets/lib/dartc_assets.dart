/// The native assets of programs: what build hooks make and where programs
/// find it, as `dart build cli` does it.
library;

export 'src/build_cli.dart' show buildCli;
export 'src/native_assets.dart' show nativeAssetsKey, readNativeAssets;
