// The analyzer knows these classes by this form.
// ignore_for_file: unnecessary_type_name_in_constructor
// ignore_for_file: use_primary_constructors

part of 'ffi.dart';

// The integers of C on the systems that dartc compiles for.

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int8(),
  Abi.macosX64: Int8(),
  Abi.iosArm64: Int8(),
  Abi.linuxArm64: Uint8(),
  Abi.linuxX64: Int8(),
  Abi.androidArm64: Uint8(),
  Abi.androidX64: Int8(),
  Abi.windowsArm64: Int8(),
  Abi.windowsX64: Int8(),
})
final class Char extends AbiSpecificInteger {
  const Char();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int8(),
  Abi.macosX64: Int8(),
  Abi.iosArm64: Int8(),
  Abi.linuxArm64: Int8(),
  Abi.linuxX64: Int8(),
  Abi.androidArm64: Int8(),
  Abi.androidX64: Int8(),
  Abi.windowsArm64: Int8(),
  Abi.windowsX64: Int8(),
})
final class SignedChar extends AbiSpecificInteger {
  const SignedChar();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint8(),
  Abi.macosX64: Uint8(),
  Abi.iosArm64: Uint8(),
  Abi.linuxArm64: Uint8(),
  Abi.linuxX64: Uint8(),
  Abi.androidArm64: Uint8(),
  Abi.androidX64: Uint8(),
  Abi.windowsArm64: Uint8(),
  Abi.windowsX64: Uint8(),
})
final class UnsignedChar extends AbiSpecificInteger {
  const UnsignedChar();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int16(),
  Abi.macosX64: Int16(),
  Abi.iosArm64: Int16(),
  Abi.linuxArm64: Int16(),
  Abi.linuxX64: Int16(),
  Abi.androidArm64: Int16(),
  Abi.androidX64: Int16(),
  Abi.windowsArm64: Int16(),
  Abi.windowsX64: Int16(),
})
final class Short extends AbiSpecificInteger {
  const Short();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint16(),
  Abi.macosX64: Uint16(),
  Abi.iosArm64: Uint16(),
  Abi.linuxArm64: Uint16(),
  Abi.linuxX64: Uint16(),
  Abi.androidArm64: Uint16(),
  Abi.androidX64: Uint16(),
  Abi.windowsArm64: Uint16(),
  Abi.windowsX64: Uint16(),
})
final class UnsignedShort extends AbiSpecificInteger {
  const UnsignedShort();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int32(),
  Abi.macosX64: Int32(),
  Abi.iosArm64: Int32(),
  Abi.linuxArm64: Int32(),
  Abi.linuxX64: Int32(),
  Abi.androidArm64: Int32(),
  Abi.androidX64: Int32(),
  Abi.windowsArm64: Int32(),
  Abi.windowsX64: Int32(),
})
final class Int extends AbiSpecificInteger {
  const Int();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint32(),
  Abi.macosX64: Uint32(),
  Abi.iosArm64: Uint32(),
  Abi.linuxArm64: Uint32(),
  Abi.linuxX64: Uint32(),
  Abi.androidArm64: Uint32(),
  Abi.androidX64: Uint32(),
  Abi.windowsArm64: Uint32(),
  Abi.windowsX64: Uint32(),
})
final class UnsignedInt extends AbiSpecificInteger {
  const UnsignedInt();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int64(),
  Abi.macosX64: Int64(),
  Abi.iosArm64: Int64(),
  Abi.linuxArm64: Int64(),
  Abi.linuxX64: Int64(),
  Abi.androidArm64: Int64(),
  Abi.androidX64: Int64(),
  Abi.windowsArm64: Int32(),
  Abi.windowsX64: Int32(),
})
final class Long extends AbiSpecificInteger {
  const Long();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.macosX64: Uint64(),
  Abi.iosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
  Abi.androidArm64: Uint64(),
  Abi.androidX64: Uint64(),
  Abi.windowsArm64: Uint32(),
  Abi.windowsX64: Uint32(),
})
final class UnsignedLong extends AbiSpecificInteger {
  const UnsignedLong();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int64(),
  Abi.macosX64: Int64(),
  Abi.iosArm64: Int64(),
  Abi.linuxArm64: Int64(),
  Abi.linuxX64: Int64(),
  Abi.androidArm64: Int64(),
  Abi.androidX64: Int64(),
  Abi.windowsArm64: Int64(),
  Abi.windowsX64: Int64(),
})
final class LongLong extends AbiSpecificInteger {
  const LongLong();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.macosX64: Uint64(),
  Abi.iosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
  Abi.androidArm64: Uint64(),
  Abi.androidX64: Uint64(),
  Abi.windowsArm64: Uint64(),
  Abi.windowsX64: Uint64(),
})
final class UnsignedLongLong extends AbiSpecificInteger {
  const UnsignedLongLong();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int64(),
  Abi.macosX64: Int64(),
  Abi.iosArm64: Int64(),
  Abi.linuxArm64: Int64(),
  Abi.linuxX64: Int64(),
  Abi.androidArm64: Int64(),
  Abi.androidX64: Int64(),
  Abi.windowsArm64: Int64(),
  Abi.windowsX64: Int64(),
})
final class IntPtr extends AbiSpecificInteger {
  const IntPtr();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.macosX64: Uint64(),
  Abi.iosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
  Abi.androidArm64: Uint64(),
  Abi.androidX64: Uint64(),
  Abi.windowsArm64: Uint64(),
  Abi.windowsX64: Uint64(),
})
final class UintPtr extends AbiSpecificInteger {
  const UintPtr();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Uint64(),
  Abi.macosX64: Uint64(),
  Abi.iosArm64: Uint64(),
  Abi.linuxArm64: Uint64(),
  Abi.linuxX64: Uint64(),
  Abi.androidArm64: Uint64(),
  Abi.androidX64: Uint64(),
  Abi.windowsArm64: Uint64(),
  Abi.windowsX64: Uint64(),
})
final class Size extends AbiSpecificInteger {
  const Size();
}

@AbiSpecificIntegerMapping({
  Abi.macosArm64: Int32(),
  Abi.macosX64: Int32(),
  Abi.iosArm64: Int32(),
  Abi.linuxArm64: Uint32(),
  Abi.linuxX64: Int32(),
  Abi.androidArm64: Uint32(),
  Abi.androidX64: Int32(),
  Abi.windowsArm64: Uint16(),
  Abi.windowsX64: Uint16(),
})
final class WChar extends AbiSpecificInteger {
  const WChar();
}
