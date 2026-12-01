import 'dart:io';

/// Reports a completed build with the size of its output.
void reportBuilt(File file) =>
    stdout.writeln('Built ${file.path} (${formatSize(file.lengthSync())}).');

/// A byte count in binary units, rounded to one decimal place.
String formatSize(int bytes) {
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB'];
  var value = bytes.toDouble();
  var unit = 0;
  while ((value * 10).round() >= 1024 * 10) {
    value /= 1024;
    unit++;
  }
  final digits = value.toStringAsFixed(1);
  final number = digits.endsWith('.0')
      ? digits.substring(0, digits.length - 2)
      : digits;
  return '$number ${units[unit]}';
}
