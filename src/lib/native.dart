/// The types of C, and how its functions pass values.
library;

export 'package:dartc/compiler_api.dart'
    show Architecture, OperatingSystem, Target;

export 'src/native/convention.dart' show ByAddress, InPieces, Passing, Piece;
export 'src/native/passing.dart';

export 'package:dartc_driver/dartc_driver.dart'
    show
        BridgeEffects,
        CExport,
        HeaderWriter,
        HeapEntry,
        linuxMainStack,
        ManagedHeap,
        NativeArray,
        NativeBoolean,
        NativeCompound,
        NativeField,
        NativeFloating,
        NativeHandle,
        NativeInteger,
        NativePointer,
        NativeSignature,
        NativeType,
        NativeTypes,
        NativeVoid,
        alignTo,
        nativeAnnotation,
        nativeTypeOf,
        readCExports;
