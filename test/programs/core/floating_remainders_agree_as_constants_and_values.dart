// Remainders of doubles, also with zero, infinite and NaN operands, are the
// same whether constants or values at run time give them.
const nan = double.nan, infinity = double.infinity;

final values = <double>[
  0.0,
  -0.0,
  1.5,
  -1.5,
  7.0,
  -7.0,
  1e300,
  nan,
  infinity,
  -infinity,
];

String text(num value) => value.isNaN ? 'NaN' : '$value';

void main() {
  for (final a in values) {
    final row = [
      for (final b in values) '${text(a % b)}/${text(a.remainder(b))}',
    ];
    print(row.join(' '));
  }
  // expect: NaN/NaN NaN/NaN 0.0/0.0 0.0/0.0 0.0/0.0 0.0/0.0 0.0/0.0 NaN/NaN 0.0/0.0 0.0/0.0
  // expect: NaN/NaN NaN/NaN 0.0/-0.0 0.0/-0.0 0.0/-0.0 0.0/-0.0 0.0/-0.0 NaN/NaN 0.0/-0.0 0.0/-0.0
  // expect: NaN/NaN NaN/NaN 0.0/0.0 0.0/0.0 1.5/1.5 1.5/1.5 1.5/1.5 NaN/NaN 1.5/1.5 1.5/1.5
  // expect: NaN/NaN NaN/NaN 0.0/-0.0 0.0/-0.0 5.5/-1.5 5.5/-1.5 1e+300/-1.5 NaN/NaN Infinity/-1.5 Infinity/-1.5
  // expect: NaN/NaN NaN/NaN 1.0/1.0 1.0/1.0 0.0/0.0 0.0/0.0 7.0/7.0 NaN/NaN 7.0/7.0 7.0/7.0
  // expect: NaN/NaN NaN/NaN 0.5/-1.0 0.5/-1.0 0.0/-0.0 0.0/-0.0 1e+300/-7.0 NaN/NaN Infinity/-7.0 Infinity/-7.0
  // expect: NaN/NaN NaN/NaN 0.0/0.0 0.0/0.0 1.0/1.0 1.0/1.0 0.0/0.0 NaN/NaN 1e+300/1e+300 1e+300/1e+300
  // expect: NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN
  // expect: NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN
  // expect: NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN NaN/NaN
  // The same, as constants.
  const folded = [
    7.0 % 0.0,
    7.0 % infinity,
    -7.0 % infinity,
    infinity % 2.0,
    nan % 2.0,
    -0.0 % 3.0,
    -7.5 % -2.0,
    1e300 % -7.0,
  ];
  print(folded.map(text).join(' ')); // expect: NaN 7.0 Infinity NaN NaN 0.0 0.5 1.0
}
