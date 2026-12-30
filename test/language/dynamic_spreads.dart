void main() {
  final numbers = {1: 2}, texts = {3: 'three'};
  final dynamic unknown = numbers, list = [1];
  final map = {...unknown, ...texts};
  print(map);
  map['four'] = 4.5;
  print(map);
  print({...?unknown, ...texts} is Map<int, Object>);
  final set = {
    ...['b'],
    ...list,
  };
  print(set..add(2.5));
}
