part of 'core.dart';

abstract interface class List<E> implements Iterable<E> {
  external factory List.filled(int length, E fill, {bool growable = false});
  external factory List.empty({bool growable = false});
  external factory List.from(
    Iterable<Object?> elements, {
    bool growable = true,
  });
  external factory List.of(Iterable<E> elements, {bool growable = true});
  external factory List.generate(
    int length,
    E generator(int index), {
    bool growable = true,
  });
  external factory List.unmodifiable(Iterable elements);
  external factory List.unmodifiableOf(Iterable<E> elements);
  external static List<T> castFrom<S, T>(List<S> source);
  external static void copyRange<T>(
    List<T> target,
    int at,
    List<T> source, [
    int? start,
    int? end,
  ]);
  external static void writeIterable<T>(
    List<T> target,
    int at,
    Iterable<T> source,
  );
  List<R> cast<R>();
  E operator [](int index);
  void operator []=(int index, E value);
  void set first(E value);
  void set last(E value);
  int get length;
  set length(int newLength);
  void add(E value);
  void addAll(Iterable<E> iterable);
  Iterable<E> get reversed;
  void sort([int compare(E a, E b)?]);
  void shuffle([Random? random]);
  int indexOf(E element, [int start = 0]);
  int indexWhere(bool test(E element), [int start = 0]);
  int lastIndexWhere(bool test(E element), [int? start]);
  int lastIndexOf(E element, [int? start]);
  void clear();
  void insert(int index, E element);
  void insertAll(int index, Iterable<E> iterable);
  void setAll(int index, Iterable<E> iterable);
  bool remove(Object? value);
  E removeAt(int index);
  E removeLast();
  void removeWhere(bool test(E element));
  void retainWhere(bool test(E element));
  List<E> operator +(List<E> other);
  List<E> sublist(int start, [int? end]);
  Iterable<E> getRange(int start, int end);
  void setRange(int start, int end, Iterable<E> iterable, [int skipCount = 0]);
  void removeRange(int start, int end);
  void fillRange(int start, int end, [E? fillValue]);
  void replaceRange(int start, int end, Iterable<E> replacements);
  Map<int, E> asMap();
  bool operator ==(Object other);
}
