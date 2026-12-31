/// What libraries that other programs use are written with. This is
/// `dartc:ffi`, which only dartc knows.
library;

// Another compiler takes the first, which does nothing. So does a dartc from
// before 0.10, which knows `Export` by the path of that file.
export 'src/interop/annotation.dart' if (dartc.library.ffi) 'dartc:ffi';
