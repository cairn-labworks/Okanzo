import 'dart:collection' show SplayTreeMap;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;

import '../../data/repository/asset_repository.dart' show SipPriceResolution;
import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart'
    show
        formatInput,
        formatRoundedInput,
        isPositiveDecimal,
        losesInputPrecision,
        numberPrecisionError;

/// The numbers typed in the Builder Sheet.
enum ScheduleField {
  principal,
  installment,
  sipAmount,
  emi,
  rate,
  duration,
  totalUnits,
  existingUnits,
}

/// What has been entered in the Builder Sheet, what is wrong with it, and the
/// schedule it makes.
class ScheduleDraft {
  /// A loan or mortgage has no [assetType]. [amount] is what the editor holds:
  /// the deposit amount, one installment or the outstanding principal. For a SIP
  /// it holds [units] instead. [applied] is the schedule in the editor.
  ScheduleDraft({
    AssetType? assetType,
    required this.currency,
    required String amount,
    this.units = 0,
    double? latestPrice,
    HoldingSchedule? applied,
    required this.today,
  }) : type = switch (assetType) {
         null => ScheduleType.loanEmi,
         AssetType.bankDeposit =>
           applied?.type == ScheduleType.recurringDeposit
               ? ScheduleType.recurringDeposit
               : ScheduleType.fixedDeposit,
         _ => ScheduleType.sip,
       },
       startDate = applied?.startDate ?? formatIsoDate(today),
       compounding = applied?.compounding ?? CompoundingFrequency.quarterly,
       frequency = applied?.frequency ?? ScheduleFrequency.monthly,
       durationUnit = applied?.durationUnit ?? DurationUnit.months,
       loanInputMode = applied?.loanInputMode ?? LoanInputMode.emi,
       _latestPrice = latestPrice,
       _applied = applied {
    String input(num? value) => value == null ? '' : formatInput(value * 1.0);
    // Zero is a fine value for a holding, but not an amount to repay or invest.
    final String usable = isPositiveDecimal(amount.trim()) ? amount.trim() : '';
    final bool recurring = type == ScheduleType.recurringDeposit;
    _text = <ScheduleField, String>{
      ScheduleField.principal: recurring ? '' : usable,
      ScheduleField.installment: recurring ? usable : '',
      ScheduleField.sipAmount: input(applied?.contributionAmount),
      ScheduleField.emi: input(applied?.emiAmount),
      ScheduleField.rate: input(applied?.annualRatePercent),
      ScheduleField.duration: input(applied?.durationValue),
      // Beside a list, units are what its installments did not buy.
      ScheduleField.existingUnits:
          _hadPast && applied!.reconciledDate == null && units > 0
          ? input(units)
          : '',
    };
    // Before there was a past, they are simply all the user has.
    if (!_hadPast && units > 0) _total = input(units);
    if (_hadPast) _loadPast(applied!);
    _existingFor = _paid.firstKey();
    _opened = _entries;
  }

  final String currency;
  final DateTime today;

  /// The units of a SIP holding in the editor.
  final double units;
  final double? _latestPrice;

  ScheduleType type;
  String startDate;
  CompoundingFrequency compounding;
  ScheduleFrequency frequency;
  DurationUnit durationUnit;
  LoanInputMode loanInputMode;

  /// Whether the past of a SIP is a list of its installments, instead of the
  /// total units they led to.
  bool listsInstallments = false;

  /// What each listed installment paid, by its day.
  final SplayTreeMap<String, double> _paid = SplayTreeMap<String, double>();
  Map<String, double>? _removed;

  final HoldingSchedule? _applied;

  /// Whether the SIP in the editor has a past already, so that no new start date
  /// can make it go away.
  late final bool _hadPast =
      _applied?.type == ScheduleType.sip &&
      (_applied!.startDate.compareTo(_todayIso) < 0 ||
          _applied.reconciledDate != null ||
          _applied.listedThrough != null);

  /// Lists what [sip] has bought so far.
  void _loadPast(HoldingSchedule sip) {
    final Set<String> counted = ScheduleCalculator.countedSipInstallments(
      sip,
      asOf: today,
    ).toSet();
    final HoldingSchedule recorded = ScheduleCalculator.recordSipInstallments(
      sip,
      asOf: today,
    );
    final String included = sip.reconciledDate ?? '';
    for (final SipLot lot in recorded.sipLots) {
      // A clock that was wrong can leave records of days still to come.
      if (counted.contains(lot.date) ||
          lot.date.compareTo(included) <= 0 &&
              lot.date.compareTo(_todayIso) <= 0) {
        _paid[lot.date] = lot.investedAmount;
      }
    }
    _learnPrices(recorded);
    listsInstallments = sip.reconciledDate == null;
  }

  /// The total units as typed, or null while they are left alone.
  String? _total;

  /// The total given before, with what later installments have added to it as far
  /// as anyone can tell. A list is never summed up here: a total is what the user
  /// holds, not what the app makes of prices that may be missing.
  String get _grownTotal {
    final String? included = _applied?.reconciledDate;
    if (included == null) return '';
    double total = units;
    for (final SipLot lot in _recorded) {
      if (lot.date.compareTo(included) <= 0) continue;
      total += lot.isPriced
          ? lot.units
          : lot.investedAmount / (latestPrice ?? 0);
    }
    return total.isFinite ? formatRoundedInput(total, 4) : '';
  }

  /// What is known about the price on each installment date. That holds for any
  /// amount and any terms, so nothing has to be looked up twice.
  final Map<String, SipLot> _prices = <String, SipLot>{};
  SipPriceResolution? _lookedUp;

  void _learnPrices(HoldingSchedule? sip) {
    for (final SipLot lot in sip?.sipLots ?? const <SipLot>[]) {
      // Newer is better, but a closing price is final.
      final bool known = _prices[lot.date]?.isFinal(_todayIso) ?? false;
      if (lot.isPriced && !known) _prices[lot.date] = lot;
    }
  }

  bool get isDeposit =>
      type == ScheduleType.fixedDeposit ||
      type == ScheduleType.recurringDeposit;

  /// Whether the holding has a schedule already.
  bool get canBeStopped => _applied != null;

  late final Map<ScheduleField, String> _text;
  bool _typing = false;

  String text(ScheduleField field) => switch (field) {
    ScheduleField.totalUnits => _total ?? _grownTotal,
    ScheduleField.existingUnits when _existingIsOutdated => '',
    _ => _text[field]!,
  };

  /// How far back the list went when the units beside it were entered, or null
  /// if it was empty.
  String? _existingFor;

  /// Whether the list has got older installments since then. They may have bought
  /// some of those units, so the number has to be entered again.
  bool get _existingIsOutdated {
    final String? oldest = _paid.firstKey();
    return _existingFor != null &&
        oldest != null &&
        oldest.compareTo(_existingFor!) < 0 &&
        double.tryParse(_text[ScheduleField.existingUnits]!) != 0;
  }

  /// Takes in a keystroke. The first digits of a number say little about the
  /// whole, so a mismatch they cause is held back until [finishTyping]. One
  /// that is already on screen stays there until it is put right.
  void enter(ScheduleField field, String text) {
    final bool mismatchShown = !_typing && _emiMismatch != null;
    final String typed = text.trim();
    if (field == ScheduleField.totalUnits) {
      _total = typed == _grownTotal ? null : typed;
    } else {
      _text[field] = typed;
      if (field == ScheduleField.existingUnits) _existingFor = _paid.firstKey();
    }
    _typing = !mismatchShown;
  }

  void finishTyping() => _typing = false;

  /// Everything the user can change.
  List<Object?> get _entries => <Object?>[
    type,
    startDate,
    compounding,
    frequency,
    durationUnit,
    loanInputMode,
    listsInstallments,
    _total,
    ..._text.values,
    for (final MapEntry<String, double>(:String key, :double value)
        in _paid.entries)
      (key, value),
  ];

  late final List<Object?> _opened;

  /// Whether the user has changed anything. Prices do not count.
  bool get isChanged => !listEquals(_entries, _opened);

  ({List<Object?> entries, Map<ScheduleField, String> undo})? _lastSwitch;

  /// Asks for the interest rate instead of the EMI, or the other way round. The
  /// new number is worked out where possible and otherwise left empty. Going
  /// straight back restores what was there, free of rounding.
  void switchLoanInput() {
    final ScheduleValuation? loan = valuation;
    final Map<ScheduleField, String> before = Map<ScheduleField, String>.of(
      _text,
    );
    final bool toRate = loanInputMode == LoanInputMode.emi;
    if (listEquals(_lastSwitch?.entries, _entries)) {
      _text.addAll(_lastSwitch!.undo);
    } else if (toRate) {
      _text[ScheduleField.rate] =
          loan?.annualRatePercent!.toStringAsFixed(2) ?? '';
    } else {
      _text[ScheduleField.emi] = loan == null
          ? ''
          : _roundedUp(loan.monthlyEmi!);
    }
    loanInputMode = toRate ? LoanInputMode.rate : LoanInputMode.emi;
    _lastSwitch = (entries: _entries, undo: before);
  }

  /// Starts a matured Fixed Deposit again on the day it matured, with all it
  /// was worth by then.
  void renew() {
    final ScheduleValuation matured = valuation!;
    _text[ScheduleField.principal] = formatRoundedInput(
      matured.currentValue,
      CurrencyUtil.fractionDigits(currency),
    );
    startDate = matured.endDate!;
  }

  /// An EMI rounded down would leave a little of the loan unpaid.
  String _roundedUp(double amount) {
    final double scale = math
        .pow(10, CurrencyUtil.fractionDigits(currency))
        .toDouble();
    return formatInput((amount * scale - 1e-9).ceilToDouble() / scale);
  }

  /// The numbers the current kind of schedule cannot do without, in the order
  /// they appear.
  List<ScheduleField> get requiredFields => switch (type) {
    ScheduleType.fixedDeposit => const <ScheduleField>[
      ScheduleField.principal,
      ScheduleField.rate,
    ],
    ScheduleType.recurringDeposit => const <ScheduleField>[
      ScheduleField.installment,
      ScheduleField.duration,
      ScheduleField.rate,
    ],
    ScheduleType.sip => <ScheduleField>[
      ScheduleField.sipAmount,
      if (asksAboutPast && !listsInstallments) ScheduleField.totalUnits,
      if (asksForExistingUnits) ScheduleField.existingUnits,
    ],
    ScheduleType.loanEmi => <ScheduleField>[
      ScheduleField.principal,
      if (loanInputMode == LoanInputMode.rate)
        ScheduleField.rate
      else
        ScheduleField.emi,
      ScheduleField.duration,
    ],
  };

  bool get _isComplete =>
      requiredFields.every((ScheduleField field) => _number(field) != null) &&
      _errorIn(ScheduleField.duration) == null &&
      _emiMismatch == null &&
      !(asksAboutPast && listsInstallments && _paid.isEmpty);

  /// What to say under [field], in English. A field left empty is not wrong.
  String? errorOf(ScheduleField field) =>
      _errorIn(field) ??
      (field == ScheduleField.emi && !_typing ? _emiMismatch : null);

  String? _errorIn(ScheduleField field) {
    final String value = text(field);
    if (value.isEmpty) return null;
    switch (field) {
      case ScheduleField.principal:
      case ScheduleField.installment:
      case ScheduleField.sipAmount:
      case ScheduleField.emi:
        if (losesInputPrecision(value)) return numberPrecisionError;
        return isPositiveDecimal(value)
            ? null
            : 'Enter an amount greater than 0';
      case ScheduleField.rate:
        final double rate = double.tryParse(value) ?? -1;
        return rate >= 0 && rate <= 100
            ? null
            : 'Enter an interest rate between 0% and 100% p.a.';
      case ScheduleField.duration:
        final int months = _months ?? 0;
        if (months <= 0) return 'Enter a duration greater than 0';
        return months <= ScheduleCalculator.maxDurationMonths
            ? null
            : ScheduleCalculator.durationTooLong;
      case ScheduleField.totalUnits:
      case ScheduleField.existingUnits:
        if (losesInputPrecision(value)) return numberPrecisionError;
        return (double.tryParse(value) ?? -1) >= 0
            ? null
            : 'Enter a valid non-negative number of units';
    }
  }

  /// Why the EMI and the time left cannot both be right.
  String? get _emiMismatch {
    if (type != ScheduleType.loanEmi || loanInputMode != LoanInputMode.emi) {
      return null;
    }
    final double? principal = _number(ScheduleField.principal);
    final double? emi = _number(ScheduleField.emi);
    if (principal == null ||
        emi == null ||
        _number(ScheduleField.duration) == null) {
      return null;
    }
    return ScheduleCalculator.solveImpliedLoanRate(
      principal: principal,
      monthlyEmi: emi,
      tenureMonths: _months!,
    ).errorMessage;
  }

  /// The number in [field], or null while it is missing or wrong.
  double? _number(ScheduleField field) =>
      _errorIn(field) == null ? double.tryParse(text(field)) : null;

  int? get _duration => int.tryParse(text(ScheduleField.duration));

  int? get _months {
    final int? duration = _duration;
    return duration == null ? null : duration * durationUnit.inMonths;
  }

  String get _todayIso => formatIsoDate(today);

  /// Whether the SIP has a past. Only the user knows what that bought, so it is
  /// asked for: as a total, or as a list of installments.
  bool get asksAboutPast =>
      type == ScheduleType.sip &&
      (startDate.compareTo(_todayIso) < 0 || _hadPast || _paid.isNotEmpty);

  /// Whether the list says nothing about some of the [units] in the editor.
  bool get asksForExistingUnits =>
      asksAboutPast && listsInstallments && units > 0;

  /// The listed installments, earliest first. One without a price waits for it.
  List<SipLot> get _recorded => <SipLot>[
    for (final MapEntry<String, double>(key: String date, value: double amount)
        in _paid.entries)
      _prices[date]?.withAmount(amount) ??
          SipLot.unpriced(date: date, investedAmount: amount),
  ];

  /// The listed installments, newest first.
  List<SipLot> get installments => _recorded.reversed.toList(growable: false);

  bool isListed(String date) => _paid.containsKey(date);

  /// Puts an installment on the list, instead of the one on [replaced].
  void setInstallment(String date, double amount, {String? replaced}) {
    _paid.remove(replaced);
    _paid[date] = amount;
    _removed = null;
    // The same installment, only a bit earlier.
    if (replaced != null &&
        replaced == _existingFor &&
        date.compareTo(replaced) < 0) {
      _existingFor = date;
    }
  }

  void removeInstallment(String date) => _paid.remove(date);

  void removeInstallments() {
    _removed = Map<String, double>.of(_paid);
    _paid.clear();
  }

  bool get canRestoreInstallments => _paid.isEmpty && _removed != null;

  void restoreInstallments() {
    _paid.addAll(_removed!);
    _removed = null;
  }

  /// The days until today on which the entered terms ask for an installment.
  List<String> get scheduledDates =>
      ScheduleCalculator.scheduledSipDates(_terms(0), asOf: today);

  /// Those of [scheduledDates] that the list does not reach, at either end of it.
  /// A gap in between is an installment that was skipped.
  List<String> get unlistedDates {
    if (_paid.isEmpty) return scheduledDates;
    // One that was moved a little is still the same installment.
    const Duration leeway = Duration(days: ScheduleCalculator.sipLeewayDays);
    final String first = formatIsoDate(
      parseIsoDate(_paid.firstKey()!)!.subtract(leeway),
    );
    final String last = formatIsoDate(
      parseIsoDate(_paid.lastKey()!)!.add(leeway),
    );
    return <String>[
      for (final String date in scheduledDates)
        if (date.compareTo(first) < 0 || date.compareTo(last) > 0) date,
    ];
  }

  /// The one of [unlistedDates] next to the list, so that it grows without gaps:
  /// after its newest installment, or else before its oldest.
  String? get nextUnlisted {
    final List<String> dates = unlistedDates;
    final String newest = _paid.lastKey() ?? '';
    return dates
            .where((String date) => date.compareTo(newest) > 0)
            .firstOrNull ??
        dates.lastOrNull;
  }

  /// Whether the list starts later than the SIP did. The units beside it may then
  /// be what the older installments bought.
  bool get lacksOldest =>
      _paid.isNotEmpty &&
      (unlistedDates.firstOrNull?.compareTo(_paid.firstKey()!) ?? 0) < 0;

  /// Whether [nextUnlisted] may have bought some of the units beside the list.
  bool get existingMayHoldNext =>
      asksForExistingUnits &&
      _number(ScheduleField.existingUnits) != 0 &&
      lacksOldest &&
      nextUnlisted!.compareTo(_paid.firstKey()!) < 0;

  bool get canAddScheduledInstallments =>
      _number(ScheduleField.sipAmount) != null;

  void addScheduledInstallments() {
    final double amount = _number(ScheduleField.sipAmount)!;
    for (final String date in unlistedDates) {
      _paid[date] = amount;
    }
    _removed = null;
  }

  /// What to suggest for one more installment: the next one that is missing, for
  /// the same amount as the newest.
  ({String date, String amount}) get nextInstallment {
    final double? amount =
        _paid[_paid.lastKey()] ?? _number(ScheduleField.sipAmount);
    return (
      date: nextUnlisted ?? _todayIso,
      amount: amount == null ? '' : formatInput(amount),
    );
  }

  /// The last installment that the total units of today contain.
  String get lastInstallment => scheduledDates.lastOrNull ?? _todayIso;

  /// Whether the SIP goes on from the total it was given before, which later
  /// installments have added to.
  bool get _keepsTotal => _applied?.reconciledDate != null && _total == null;

  /// The units to keep on the holding itself, or null to leave them alone.
  String? get holdingUnits => !asksAboutPast
      ? null
      : listsInstallments
      ? (asksForExistingUnits ? text(ScheduleField.existingUnits) : null)
      : _keepsTotal
      ? null
      : text(ScheduleField.totalUnits);

  /// The amount to keep on the holding itself. A SIP adds to its units instead.
  String? get holdingAmount => switch (type) {
    ScheduleType.fixedDeposit ||
    ScheduleType.loanEmi => text(ScheduleField.principal),
    ScheduleType.recurringDeposit => text(ScheduleField.installment),
    ScheduleType.sip => null,
  };

  /// The schedule as entered, or null while something is missing or wrong.
  HoldingSchedule? get schedule {
    if (!_isComplete) return null;
    switch (type) {
      case ScheduleType.fixedDeposit:
        return HoldingSchedule(
          type: type,
          startDate: startDate,
          annualRatePercent: _number(ScheduleField.rate),
          durationValue: _duration,
          durationUnit: durationUnit,
          compounding: compounding,
        );
      case ScheduleType.recurringDeposit:
        return HoldingSchedule(
          type: type,
          startDate: startDate,
          annualRatePercent: _number(ScheduleField.rate),
          durationValue: _duration,
          durationUnit: durationUnit,
          compounding: compounding,
          frequency: frequency,
        );
      case ScheduleType.sip:
        return _sip(_number(ScheduleField.sipAmount)!);
      case ScheduleType.loanEmi:
        final bool rateMode = loanInputMode == LoanInputMode.rate;
        return HoldingSchedule(
          type: type,
          startDate: startDate,
          durationValue: _duration,
          durationUnit: durationUnit,
          loanInputMode: loanInputMode,
          annualRatePercent: rateMode ? _number(ScheduleField.rate) : null,
          emiAmount: rateMode ? null : _number(ScheduleField.emi),
        );
    }
  }

  HoldingSchedule _terms(double amount) => HoldingSchedule(
    type: ScheduleType.sip,
    startDate: startDate,
    durationValue: _duration,
    durationUnit: durationUnit,
    frequency: frequency,
    contributionAmount: amount,
  );

  /// The SIP as entered. From today on its past is what the user says it is, and
  /// the terms only decide about later installments. A list that is not used
  /// stays on record, in case the user comes back to it.
  HoldingSchedule _sip(double amount) => !asksAboutPast
      ? _terms(amount)
      : _terms(amount).copyWith(
          reconciledDate: listsInstallments
              ? null
              : _keepsTotal
              ? _applied!.reconciledDate
              : _todayIso,
          listedThrough: _todayIso,
          sipLots: _recorded,
        );

  /// What the last lookup of prices returned, if there was one.
  SipPriceResolution? get lookedUp => _lookedUp;

  double? get latestPrice => _lookedUp?.latestPrice ?? _latestPrice;

  /// Takes in [prices], whatever was changed while they were looked up.
  void addPrices(SipPriceResolution prices) {
    _lookedUp = prices;
    _learnPrices(prices.schedule);
  }

  /// The SIP as far as it was entered, to look up its past prices.
  HoldingSchedule get sipToPrice => _sip(_number(ScheduleField.sipAmount) ?? 0);

  /// The past installments whose closing price is not known, earliest first.
  List<String> get datesWithoutPrice => <String>[
    if (type == ScheduleType.sip)
      for (final String date in ScheduleCalculator.unpricedSipInstallments(
        sipToPrice,
        asOf: today,
      ))
        // Today has no closing price yet, so the latest one is as good as any.
        if (date != _todayIso || latestPrice == null) date,
  ];

  /// What the schedule makes of the holding today, or null until it is
  /// complete.
  ScheduleValuation? get valuation {
    final HoldingSchedule? schedule = this.schedule;
    if (schedule == null) return null;
    final ScheduleValuation valuation = switch (type) {
      ScheduleType.fixedDeposit => ScheduleCalculator.evaluateFixedDeposit(
        principal: _number(ScheduleField.principal)!,
        schedule: schedule,
        asOf: today,
        includeCurve: true,
      ),
      ScheduleType.recurringDeposit =>
        ScheduleCalculator.evaluateRecurringDeposit(
          installmentAmount: _number(ScheduleField.installment)!,
          schedule: schedule,
          asOf: today,
          includeCurve: true,
        ),
      ScheduleType.sip => ScheduleCalculator.evaluateSip(
        existingUnits: switch (holdingUnits) {
          null => units,
          final String entered => double.parse(entered),
        },
        currentPrice: latestPrice,
        schedule: schedule,
        asOf: today,
        includeCurve: true,
      ),
      ScheduleType.loanEmi => ScheduleCalculator.evaluateLoanEmi(
        principal: _number(ScheduleField.principal)!,
        schedule: schedule,
        asOf: today,
        includeCurve: true,
      ),
    };
    return valuation.hasError ? null : valuation;
  }
}
