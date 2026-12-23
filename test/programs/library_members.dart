// Members of int, double, bool and String run from the bodies in
// pub/dartc_libraries, and read units and bits through its primitives.
void main() {
  var n = -48;
  var x = -2.5;
  var text = 'h\u{1f600}ll';
  print('${n.abs()} ${n.gcd(36)} ${n.sign} ${n.bitLength} ${n.remainder(5)}');
  print('${n.toSigned(5)} ${n.toUnsigned(8)} ${3.modPow(200, 13)}');
  print('${x.round()} ${x.floor()} ${x.ceilToDouble()} ${x ~/ 2}');
  print('${x.compareTo(n) > 0} ${3.0.hashCode == 3.hashCode}');
  print('${text.startsWith('\u{1f600}', 1)} ${text.compareTo('i') < 0}');
  print(true.hashCode == false.hashCode);
}
