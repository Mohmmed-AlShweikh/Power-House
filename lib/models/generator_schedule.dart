class GeneratorSchedule {
  const GeneratorSchedule(this.operatingHours);

  static const firstHour = 8;
  static const endHour = 25;
  static const hourCount = endHour - firstHour;
  static const maxMask = (1 << hourCount) - 1;

  final int operatingHours;

  static GeneratorSchedule? fromStorage(Object? value) =>
      value is int && value >= 0 && value <= maxMask
      ? GeneratorSchedule(value)
      : null;

  // Keep the 09:00–23:00 bits in their original positions so saved
  // schedules do not shift as the editing window grows.
  static int _slotMask(int hour) {
    if (hour == 8) return 1 << 15;
    if (hour == 24) return 1 << 16;
    return 1 << (hour - 9);
  }

  // Midnight is represented as 24 in the display window, and 00:00
  // is accepted as an alias when checking a clock hour.
  bool operatesAt(int hour) => _operatesAtSlot(hour == 0 ? 24 : hour);

  bool _operatesAtSlot(int hour) =>
      hour >= firstHour &&
      hour < endHour &&
      operatingHours & _slotMask(hour) != 0;

  GeneratorSchedule toggle(int hour) {
    final slot = hour == 0 ? 24 : hour;
    RangeError.checkValueInInterval(slot, firstHour, endHour - 1, 'hour');
    return GeneratorSchedule(operatingHours ^ _slotMask(slot));
  }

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
