void main() {
  for (final date in [
    // The clocks of central Europe skip from 2:00 to 3:00.
    DateTime(2024, 3, 31, 1, 59, 59),
    DateTime(2024, 3, 31, 2, 30),
    DateTime(2024, 3, 31, 3),
    // They show the hour from 2:00 twice.
    DateTime(2024, 10, 27, 2, 30),
    DateTime(2024, 10, 27, 3),
    DateTime.parse('2024-07-01 12:00:00'),
    DateTime.utc(2024, 10, 27, 1, 30).toLocal(),
    DateTime.utc(2024, 10, 27, 0, 30).toLocal().add(const Duration(hours: 1)),
    DateTime(2024, 7, 1).copyWith(month: 1),
    DateTime.fromMillisecondsSinceEpoch(0),
    DateTime.utc(2024, 7).copyWith(isUtc: false),
  ]) {
    print(
      '$date ${date.timeZoneName} ${date.timeZoneOffset.inHours} '
      '${date.toUtc()}',
    );
  }
}
