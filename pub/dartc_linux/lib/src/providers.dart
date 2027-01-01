part of '../dartc_linux.dart';

/// The C library of a system. A name can be in another of its files.
enum CLibrary() {
  glibc,

  /// That of Android, from the version whose apps may call `statx`.
  bionic;

  /// The files that have [symbols].
  Set<String> providers(Iterable<String> symbols, ElfMachine machine) => {
    for (final symbol in symbols)
      switch (this) {
        .glibc when _isMath(symbol, machine) => 'libm.so.6',
        .glibc when _helpers.hasMatch(symbol) => 'libgcc_s.so.1',
        .glibc => 'libc.so.6',
        .bionic when _loading.contains(symbol) => 'libdl.so',
        .bionic when symbol != 'ldexp' && _isMath(symbol, machine) => 'libm.so',
        .bionic => 'libc.so',
      },
  };

  /// The largest page of a machine that runs the system.
  int pageBytes(ElfMachine machine) => switch ((this, machine)) {
    (.bionic, _) => 0x4000,
    (.glibc, .arm64) => 0x10000,
    (.glibc, .x64) => 0x1000,
  };

  static const _loading = {'dlopen', 'dlsym', 'dlclose', 'dlerror', 'dladdr'};

  /// What compilers call for what the processor has no instruction for, such as
  /// the arithmetic of numbers of 128 bits. glibc itself needs the file that
  /// has them, to end threads.
  static final _helpers = RegExp(
    r'^(__\w*([sdth]i|[sdtxhb]f|[sdtxh]c)\d|__(fix|float)\w+|_Unwind_\w+)$',
  );

  static bool _isMath(String symbol, ElfMachine machine) =>
      _libm.contains(symbol) ||
      machine == ElfMachine.x64 && _libmX64.contains(symbol);
}

// Exported names in libm.abilist absent from libc.abilist through glibc
// 2.44. A newer name matters only when the input object imports it.
// https://sourceware.org/git/?p=glibc.git;a=tree;f=sysdeps/unix/sysv/linux/aarch64;hb=glibc-2.44
// https://sourceware.org/git/?p=glibc.git;a=tree;f=sysdeps/unix/sysv/linux/x86_64/64;hb=glibc-2.44
const _standard = ['', 'f', 'l'];
const _extended = ['f32', 'f64', 'f128', 'f32x', 'f64x'];

final _libm = <String>{
  for (final type in const [..._standard, ..._extended]) ...{
    for (final base in _families) '$base$type',
    'lgamma${type}_r',
  },
  for (final type in _standard) ...{
    for (final base in _traditional) '$base$type',
    ..._finite(type),
  },
  for (final type in _extended)
    for (final base in const ['copysign', 'frexp', 'ldexp', 'modf', 'scalbn'])
      '$base$type',
  for (final op in const ['add', 'div', 'fma', 'mul', 'sqrt', 'sub']) ...{
    'f$op',
    'f${op}l',
    'd${op}l',
    for (final (i, result) in _precision.indexed)
      for (final input in _precision.skip(i + 1)) '$result$op$input',
  },
  ..._environment,
  'matherr',
  '_LIB_VERSION',
  'signgam',
  '__signgam',
};

final _libmX64 = <String>{
  ..._finite('f128'),
  '__finitef128',
  '__fpclassifyf128',
  '__iscanonicall',
  '__iseqsigf128',
  '__isinff128',
  '__issignalingf128',
  '__signbitf128',
};

const _precision = ['f32', 'f32x', 'f64', 'f64x', 'f128'];

Iterable<String> _finite(String type) => [
  for (final name in _finiteFamilies)
    if (type != 'f128' || name != 'scalb') '__$name${type}_finite',
  '__gamma${type}_r_finite',
  '__lgamma${type}_r_finite',
];

final _families =
    ('acos acosh acospi asin asinh asinpi atan atan2 atan2pi atanh '
            'atanpi cabs cacos cacosh canonicalize carg casin casinh catan '
            'catanh cbrt ccos ccosh ceil cexp cimag clog clog10 compoundn '
            'conj cos cosh cospi cpow cproj creal csin csinh csqrt ctan ctanh '
            'erf erfc exp exp10 exp10m1 exp2 exp2m1 expm1 fabs fdim floor fma '
            'fmax fmaximum fmaximum_mag fmaximum_mag_num fmaximum_num fmaxmag '
            'fmin fminimum fminimum_mag fminimum_mag_num fminimum_num fminmag '
            'fmod fromfp fromfpx getpayload hypot ilogb j0 j1 jn lgamma llogb '
            'llrint llround log log10 log10p1 log1p log2 log2p1 logb logp1 '
            'lrint lround nan nearbyint nextafter nextdown nextup pow pown '
            'powr remainder remquo rint rootn round roundeven rsqrt scalbln '
            'setpayload setpayloadsig sin sincos sinh sinpi sqrt tan tanh '
            'tanpi tgamma totalorder totalordermag trunc ufromfp ufromfpx y0 '
            'y1 yn')
        .split(' ');
final _traditional =
    ('__clog10 __fpclassify __iseqsig __issignaling '
            'drem gamma nexttoward pow10 scalb significand')
        .split(' ');
final _finiteFamilies =
    ('acos acosh asin atan2 atanh cosh exp10 exp2 exp '
            'fmod hypot j0 j1 jn log10 log2 log pow remainder scalb sinh sqrt y0 y1 yn')
        .split(' ');
final _environment =
    ('feclearexcept fedisableexcept feenableexcept fegetenv '
            'fegetexcept fegetexceptflag fegetmode fegetround feholdexcept '
            'feraiseexcept fesetenv fesetexcept fesetexceptflag fesetmode '
            'fesetround fetestexcept fetestexceptflag feupdateenv')
        .split(' ');
