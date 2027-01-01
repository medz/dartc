part of '../dartc_windows.dart';

/// What the image tells the loader about itself.
const _configuration = 'c#configuration', _configurationBytes = 112;

/// What compilers expect in every program: the cookie by which functions notice
/// that something wrote past their variables, and the check of it. The loader
/// replaces a cookie of the usual value that the configuration of an image
/// tells. What passes through a frame without a return is not checked.
final class _Helpers(final CoffMachine _machine) implements InputObject {
  @override
  String get name => 'the helpers of dartc';
  @override
  Set<String> get optional => const {};

  static const _cookie = 1, _usual = 0x2b992ddfa232;

  /// The code of each function after that of the one before, and the places in
  /// it that refer to the cookie. Where a cookie is wrong, the process ends
  /// at once, as its stack can lead anywhere.
  late final _Code _code = switch (_machine) {
    .x64 => _x64,
    .arm64 => _arm64,
  };

  @override
  late final symbols = {
    '__security_cookie': InputSymbol(
      _cookie,
      _configurationBytes,
      isWeak: false,
    ),
    for (final MapEntry(:key, :value) in _code.starts.entries)
      key: InputSymbol(0, value, isWeak: false),
  };

  @override
  InputSection section(int number) => number == _cookie
      ? _cookieSection
      : InputSection(.code, _code.bytes, 0, 16, () => _code.references);

  late final _cookieSection = () {
    const cookieAt = 88;
    final bytes = Uint8List(_configurationBytes + 8);
    ByteData.sublistView(bytes)
      ..setUint32(0, _configurationBytes, .little)
      ..setUint64(_configurationBytes, _usual, .little);
    return InputSection(
      .data,
      bytes,
      0,
      16,
      () => [_toCookie(cookieAt, .address)],
      name: _configuration,
    );
  }();
}

InputLibrary _helpers(CoffMachine machine) {
  final object = _Helpers(machine);
  return InputLibrary(
    object.name,
    () => {for (final name in object.symbols.keys) name: () => object},
  );
}

InputReference _toCookie(int at, InputReferenceKind kind, [int addend = 0]) =>
    InputReference(
      at,
      kind,
      InputPlace(_Helpers._cookie, _configurationBytes, ''),
      addend,
    );

typedef _Code = ({
  Uint8List bytes,
  Map<String, int> starts,
  List<InputReference> references,
});

// Only RCX may change, as the result of the function is in its place already.
final _Code _x64 = (
  bytes: Uint8List.fromList(const [
    ...[0x48, 0x3b, 0x0d, 0, 0, 0, 0], // cmp rcx, [rip + cookie]
    ...[0x75, 1], // jne failed
    0xc3, // ret
    ...[0xb9, 2, 0, 0, 0], // failed: mov ecx, 2
    ...[0xcd, 0x29], // int 0x29
    ...[0xb8, 1, 0, 0, 0], // mov eax, 1
    0xc3, // ret
  ]),
  starts: const {'__security_check_cookie': 0, '__GSHandlerCheck': 17},
  references: [_toCookie(3, .relative, -4)],
);

// Only X16 and X17 may change. The cookie of a frame is above its variables,
// where the first function makes room for it.
final _Code _arm64 = (
  bytes: Uint32List.fromList(const [
    0x90000011, // adrp x17, cookie
    0xf9400231, // ldr x17, [x17, cookie]
    0xeb11001f, // cmp x0, x17
    0x54000041, // b.ne failed
    0xd65f03c0, // ret
    0x52800040, // failed: mov w0, #2
    0xd43e0060, // brk #0xf003
    //
    0xd10043ff, // sub sp, sp, #16
    0x90000011, // adrp x17, cookie
    0xf9400231, // ldr x17, [x17, cookie]
    0x910003f0, // mov x16, sp
    0xca110211, // eor x17, x16, x17
    0xf90007f1, // str x17, [sp, #8]
    0xd65f03c0, // ret
    //
    0x90000011, // adrp x17, cookie
    0xf9400231, // ldr x17, [x17, cookie]
    0x910003f0, // mov x16, sp
    0xca110211, // eor x17, x16, x17
    0xf94007f0, // ldr x16, [sp, #8]
    0x910043ff, // add sp, sp, #16
    0xeb11021f, // cmp x16, x17
    0x54000041, // b.ne failed
    0xd65f03c0, // ret
    0x52800040, // failed: mov w0, #2
    0xd43e0060, // brk #0xf003
    //
    0x52800020, // mov w0, #1
    0xd65f03c0, // ret
  ]).buffer.asUint8List(),
  starts: const {
    '__security_check_cookie': 0,
    '__security_push_cookie': 28,
    '__security_pop_cookie': 56,
    '__GSHandlerCheck': 100,
  },
  references: [
    for (final at in const [0, 32, 56]) ...[
      _toCookie(at, .page),
      _toCookie(at + 4, .pageOffset),
    ],
  ],
);
