import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';

/// Lays out the ARM64 text of an executable and binds branches to definitions
/// in the image. Unresolved branches need an address from the platform writer.
TextSection linkArm64Text(TextSection section, Iterable<Fragment> fragments) {
  final text = section.followedBy(fragments);
  final words = ByteData.sublistView(text.bytes);
  final imports = <CallSite>[];
  for (final call in text.calls) {
    if (text.symbols[call.symbol] case final target?) {
      bindArm64Branch(words, call.offset, target, call.symbol);
    } else {
      imports.add(call);
    }
  }
  return TextSection(
    text.bytes,
    text.symbols,
    imports,
    text.addresses,
    text.safepoints,
  );
}
