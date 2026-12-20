part of '../dartc_linux.dart';

// Exported names in libm.abilist absent from libc.abilist at the supported
// glibc baseline. Symbols shared by the two libraries need only libc.
// https://sourceware.org/git/?p=glibc.git;a=tree;f=sysdeps/unix/sysv/linux/aarch64;hb=glibc-2.34
// https://sourceware.org/git/?p=glibc.git;a=tree;f=sysdeps/unix/sysv/linux/x86_64/64;hb=glibc-2.34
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
  for (final op in const ['add', 'div', 'mul', 'sub']) ...{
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
    ('acos acosh asin asinh atan atan2 atanh cabs cacos cacosh '
            'canonicalize carg casin casinh catan catanh cbrt ccos ccosh ceil cexp '
            'cimag clog clog10 conj cos cosh cpow cproj creal csin csinh csqrt ctan '
            'ctanh erf erfc exp exp10 exp2 expm1 fabs fdim floor fma fmax fmaxmag '
            'fmin fminmag fmod fromfp fromfpx getpayload hypot ilogb j0 j1 jn lgamma '
            'llogb llrint llround log log10 log1p log2 logb lrint lround nan nearbyint '
            'nextafter nextdown nextup pow remainder remquo rint round roundeven '
            'scalbln setpayload setpayloadsig sin sincos sinh sqrt tan tanh tgamma '
            'totalorder totalordermag trunc ufromfp ufromfpx y0 y1 yn')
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
