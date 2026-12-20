final class Marker(final int id) {
  int conversions = 0;

  @override
  String toString() {
    conversions++;
    return 'marker($id)';
  }
}

void fail(Marker marker) {
  throw marker;
}

int recover(Marker marker) {
  try {
    fail(marker);
  } catch (caught) {
    if (identical(caught, marker)) return marker.id;
  }
  return -1;
}

int delivered(Marker marker) {
  final id = recover(marker);
  return marker.conversions == 0 ? id : -2;
}

void main(List<String> args) {
  final marker = Marker(args.length);
  print(delivered(marker));
  print(marker.toString());
  print(marker.conversions);
}
