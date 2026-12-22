part of '../dartc_windows.dart';

/// The library of the system that each function comes from, as its reference
/// page names it.
String _provider(String function) =>
    _providers[function] ??
    (throw ImageError('No library of Windows provides $function.'));

final _providers = {
  for (final MapEntry(key: library, value: functions) in const {
    'KERNEL32.dll': 'ExitProcess GetStdHandle WriteFile',
  }.entries)
    for (final function in functions.split(' ')) function: library,
};
