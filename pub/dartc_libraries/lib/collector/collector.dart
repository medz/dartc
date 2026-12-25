/// What the compiler tells the collector that it runs with. No program needs
/// this.
library;

import 'package:dartc_libraries/primitives.dart';

/// Makes the next collection a full one, and soon. Worth it where much that
/// lived for long has just died.
void collectNext() {
  // More memory than there can be makes a full collection due, and giving it
  // back does not call that off.
  const all = 1 << 50;
  addExternalBytes(all);
  addExternalBytes(-all);
}
