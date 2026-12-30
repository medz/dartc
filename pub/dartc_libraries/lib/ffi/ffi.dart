/// Memory, functions and libraries of C.
///
/// The members that are `external` are those whose code depends on a native
/// type, which the compiler knows at each use. All others are written with
/// them.
library dart.ffi;

import 'dart:collection';

import 'package:dartc_libraries/async/async.dart' show Zone;
import 'package:dartc_libraries/isolate/isolate.dart' show SendPort;
import 'package:dartc_libraries/isolate/internal.dart'
    as internal
    show closeNativePort, postCObject, postInteger;
import 'package:dartc_libraries/isolate/internal.dart'
    show nativePortOf, openConcurrentNativePort, openNativePort, portOf;
import 'package:dartc_libraries/mailbox.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/c_string.dart';
import 'package:dartc_libraries/system/poller.dart';
import 'package:dartc_libraries/system/system.dart';
import 'package:dartc_libraries/table.dart';
import 'package:dartc_libraries/threads.dart';
import 'package:dartc_libraries/typed_data/views.dart';

part 'abi.dart';
part 'addresses.dart';
part 'api.dart';
part 'arrays.dart';
part 'callables.dart';
part 'c_types.dart';
part 'compounds.dart';
part 'dynamic_library.dart';
part 'functions.dart';
part 'handles.dart';
part 'native_api.dart';
part 'native_finalizer.dart';
part 'native_types.dart';
part 'number_arrays.dart';
part 'numbers.dart';
part 'pointers.dart';

/// How many bytes a [T] takes, with its padding.
int sizeOf<T extends SizedNativeType>() => _sizeOf<T>();

/// As [sizeOf], whose argument the analyzer wants to be a constant type.
external int _sizeOf<T extends NativeType>();

/// Whether the integer [T] is signed.
external bool _isSigned<T extends AbiSpecificInteger>();

/// A [T] whose memory starts at [offset] in [bytes].
external T _compoundAt<T extends NativeType>(Bytes bytes, int offset);
