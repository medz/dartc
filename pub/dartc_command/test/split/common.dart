/// What two features use and the start does not.
class const Point(final int x, final int y);

const origin = Point(0, 0);

String framed(String text, int number) => '[$number: $text]';
