part of 'ffi.dart';

// The types of C name what memory holds. No program makes a value of them,
// except as an annotation.

abstract final class NativeType() implements ForeignObject {}

abstract final class SizedNativeType() implements NativeType {}

abstract base class Opaque() implements NativeType {}

abstract final class _NativeInteger() implements SizedNativeType {}

abstract final class _NativeDouble() implements SizedNativeType {}

final class const Int8() implements _NativeInteger;

final class const Int16() implements _NativeInteger;

final class const Int32() implements _NativeInteger;

final class const Int64() implements _NativeInteger;

final class const Uint8() implements _NativeInteger;

final class const Uint16() implements _NativeInteger;

final class const Uint32() implements _NativeInteger;

final class const Uint64() implements _NativeInteger;

final class const Float() implements _NativeDouble;

final class const Double() implements _NativeDouble;

final class const Bool() implements SizedNativeType;

abstract final class Void() implements NativeType {}

abstract final class Handle() implements NativeType {}

abstract final class NativeFunction<T extends Function>()
    implements NativeType {}

abstract final class VarArgs<T extends Record>() implements NativeType {}

/// An integer whose size and sign depend on the system.
base class const AbiSpecificInteger() implements SizedNativeType;

final class const AbiSpecificIntegerMapping(final Map<Abi, NativeType> mapping);
