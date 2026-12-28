/// The local day that a view model's amounts are for. Holdings with a schedule
/// change value when the day does, without a database write, so whatever was
/// worked out on another day is out of date.
class ValuedDay {
  ValuedDay([DateTime Function()? clock]) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  DateTime? _value;

  /// The start of that day. There is none before the first [update].
  DateTime get value => _value!;

  /// Whether there are amounts, and a new day has begun since.
  bool get isOver => _value != null && _value != _today;

  /// Moves on to today. Returns whether that is another day than before.
  bool update() {
    final DateTime today = _today;
    if (today == _value) return false;
    _value = today;
    return true;
  }

  DateTime get _today {
    final DateTime now = _clock();
    return DateTime(now.year, now.month, now.day);
  }
}
