class Area {
  final int size;

  Area({int width = 3, int height = 5}) : size = width * height;
  factory Area.other({int width, int height}) = Area;
  factory Area.third({int width, int height}) = Area.other;
  const Area.fixed([this.size = 4]);
  const factory Area.short([int size]) = Area.fixed;
}

class Named<T> {
  final T value;
  final String name;

  Named(this.value, {this.name = 'none'});
  factory Named.other(T value, {String name}) = Named<T>;
}

void main() {
  print(Area.other().size);
  print(Area.third(width: 2).size);
  print(const Area.short().size);
  print(Area.short().size);
  print(Named<int>.other(1).name);
  final make = Area.third, short = Area.short;
  print(make().size);
  print(short().size);
}
