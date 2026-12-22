part of 'ffi.dart';

// The integers of C on the systems that dartc compiles for.

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int8(),
  Abi.linuxArm64: Uint8(),
  Abi.linuxX64: Int8(),
})
final class const Char() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int8(),
  Abi.linuxArm64: Int8(),
  Abi.linuxX64: Int8(),
})
final class const SignedChar() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint8(),
  Abi.linuxArm64: Uint8(),
  Abi.linuxX64: Uint8(),
})
final class const UnsignedChar() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int16(),
  Abi.linuxArm64: Int16(),
  Abi.linuxX64: Int16(),
})
final class const Short() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint16(),
  Abi.linuxArm64: Uint16(),
  Abi.linuxX64: Uint16(),
})
final class const UnsignedShort() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int32(),
  Abi.linuxArm64: Int32(),
  Abi.linuxX64: Int32(),
})
final class const Int() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint32(),
  Abi.linuxArm64: Uint32(),
  Abi.linuxX64: Uint32(),
})
final class const UnsignedInt() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int64(),
  Abi.linuxArm64: Int64(),
  Abi.linuxX64: Int64(),
})
final class const Long() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
})
final class const UnsignedLong() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int64(),
  Abi.linuxArm64: Int64(),
  Abi.linuxX64: Int64(),
})
final class const LongLong() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
})
final class const UnsignedLongLong() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int64(),
  Abi.linuxArm64: Int64(),
  Abi.linuxX64: Int64(),
})
final class const IntPtr() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
})
final class const UintPtr() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
})
final class const Size() extends AbiSpecificInteger;

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int32(),
  Abi.linuxArm64: Uint32(),
  Abi.linuxX64: Int32(),
})
final class const WChar() extends AbiSpecificInteger;
