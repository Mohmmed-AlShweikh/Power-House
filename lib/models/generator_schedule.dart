class GeneratorSchedule {
  const GeneratorSchedule(this.operatingHours);

  static const firstHour = 9;
  static const endHour = 24;
  static const hourCount = endHour - firstHour;
  static const maxMask = (1 << hourCount) - 1;

  final int operatingHours;

  static GeneratorSchedule? fromStorage(Object? value) =>
      value is int && value >= 0 && value <= maxMask
          ? GeneratorSchedule(value)
          : null;

  bool operatesAt(int hour) =>
      hour >= firstHour &&
      hour < endHour &&
      operatingHours & (1 << (hour - firstHour)) != 0;

  GeneratorSchedule toggle(int hour) =>
      GeneratorSchedule(operatingHours ^ (1 << (hour - firstHour)));

  List<({int start, int end, bool operating})> get periods {
    final result = <({int start, int end, bool operating})>[];
    var start = firstHour;
    for (var hour = firstHour + 1; hour <= endHour; hour++) {
      if (hour == endHour || operatesAt(hour) != operatesAt(start)) {
        result.add((start: start, end: hour, operating: operatesAt(start)));
        start = hour;
      }
    }
    return result;
  }
}
