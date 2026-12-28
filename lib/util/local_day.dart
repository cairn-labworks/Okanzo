/// The local calendar day of [moment], without the time, so that two moments on
/// the same day are equal.
DateTime localDay(DateTime moment) =>
    DateTime(moment.year, moment.month, moment.day);
