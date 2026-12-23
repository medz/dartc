import 'dart:ffi';

/// Windows passes the arguments that no parameter names in words, doubles too.
/// C says what [_snprintf](https://learn.microsoft.com/en-us/cpp/c-runtime-library/reference/snprintf-snprintf-snprintf-l-snwprintf-snwprintf-l)
/// writes and gives.
void main() {
  final library = DynamicLibrary.open('msvcrt.dll');
  final allocate = library
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final print = library
      .lookupFunction<
        Int Function(
          Pointer<Uint8>,
          Size,
          Pointer<Uint8>,
          VarArgs<(Int, Double, Double, Int64, Double, Int, Double)>,
        ),
        int Function(
          Pointer<Uint8>,
          int,
          Pointer<Uint8>,
          int,
          double,
          double,
          int,
          double,
          int,
          double,
        )
      >('_snprintf');
  const format = '%d %.2f %g %I64d %g %d %g';
  const expected = '-42 2.50 -0.125 9223372036854775807 1e+100 7 0.5';
  final given = allocate(64), written = allocate(64);
  for (final (i, unit) in '$format\x00'.codeUnits.indexed) {
    given[i] = unit;
  }
  const most = 0x7fffffffffffffff;
  final count = print(written, 64, given, -42, 2.5, -0.125, most, 1e100, 7, .5);
  final text = String.fromCharCodes([for (var i = 0; i < 64; i++) written[i]]);
  assert(count == expected.length, '$count');
  assert(text.startsWith('$expected\x00'), text);
}
