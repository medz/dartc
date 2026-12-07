import 'offset.dart';

int choose(int x, int y) {
  final z = twicePlus(y, x);
  return z < 0 ? y : z;
}
