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
enum ScheduleField { principal, installment, sipAmount, emi, rate, duration }

/// What has been entered in the Builder Sheet, what is wrong with it, and the
/// schedule it makes.
class ScheduleDraft {
  /// A loan or mortgage has no [assetType]. [amount] is what the editor holds:
  /// the deposit amount, one installment or the outstanding principal.
  ///
  /// [applied] is the schedule in the editor. [saved] is the one in the database
  /// that it continues, which says what was really paid. [newAmountForAll] is
  /// what the sheet returned when it was last open.
  ScheduleDraft({
    AssetType? assetType,
    required this.currency,
    required String amount,
    this.existingUnits = 0,
    double? latestPrice,
    HoldingSchedule? applied,
    HoldingSchedule? saved,
    this.newAmountForAll = false,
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
       _applied = applied,
       _saved = _started(saved, today) {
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
    };
    _learnPrices(_saved);
    _learnPrices(applied);
    _opened = _entries;
  }

  final String currency;
  final DateTime today;

  /// The units entered for a SIP holding, which can include part of the SIP: see
  /// [includedThrough].
  final double existingUnits;
  final double? _latestPrice;

  ScheduleType type;
  String startDate;
  CompoundingFrequency compounding;
  ScheduleFrequency frequency;
  DurationUnit durationUnit;
  LoanInputMode loanInputMode;

  /// Whether the existing units include the installments that are past.
  /// Assumed of a new SIP until the user says otherwise, because the opposite
  /// would count them twice.
  late bool pastIncluded =
      _applied?.reconciledDate != null ||
      _saved == null && (_applied == null || !asksAboutPastInstallments);

  /// Whether a new SIP amount also replaces what past installments paid.
  bool newAmountForAll;

  final HoldingSchedule? _applied;

  /// The SIP in the database, with every installment it has counted on record.
  /// Null for a new SIP, and for one that has not started: nothing was paid yet.
  final HoldingSchedule? _saved;

  static HoldingSchedule? _started(HoldingSchedule? saved, DateTime today) {
    if (saved?.type != ScheduleType.sip) return null;
    final HoldingSchedule sip = ScheduleCalculator.recordSipInstallments(
      saved!,
      asOf: today,
    );
    final List<SipLot> paid = <SipLot>[
      for (final SipLot lot in sip.sipLots)
        // A clock that was wrong can leave records of days still to come.
        if (lot.date.compareTo(formatIsoDate(today)) <= 0) lot,
    ];
    return paid.isEmpty && sip.reconciledDate == null
        ? null
        : sip.copyWith(sipLots: paid);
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

  String text(ScheduleField field) => _text[field]!;

  /// Takes in a keystroke. The first digits of a number say little about the
  /// whole, so a mismatch they cause is held back until [finishTyping]. One
  /// that is already on screen stays there until it is put right.
  void enter(ScheduleField field, String text) {
    final bool mismatchShown = !_typing && _emiMismatch != null;
    _text[field] = text.trim();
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
    pastIncluded,
    newAmountForAll,
    ..._text.values,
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
    ScheduleType.sip => const <ScheduleField>[ScheduleField.sipAmount],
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
      _emiMismatch == null;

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

  /// Only a SIP from before today, on existing units, can be counted twice.
  bool get asksAboutPastInstallments =>
      type == ScheduleType.sip &&
      existingUnits > 0 &&
      startDate.compareTo(_todayIso) < 0;

  /// Installments up to this date are part of the existing units.
  String? get includedThrough {
    final String? corrected = _saved?.reconciledDate;
    if (!pastIncluded || corrected == null && !asksAboutPastInstallments) {
      return null;
    }
    // The day the units were made to match a statement, or were first said to
    // include the past, stays put.
    return _applied?.reconciledDate ?? corrected ?? _todayIso;
  }

  /// Whether installments that are counted were paid at another amount than the
  /// one entered.
  bool get asksAboutNewAmount {
    final double? amount = _number(ScheduleField.sipAmount);
    return _saved != null &&
        amount != null &&
        amount != _saved.contributionAmount &&
        includedThrough == null &&
        startDate.compareTo(_todayIso) <= 0;
  }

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

  /// The SIP as entered, with a record of what its past installments cost and
  /// bought. Only the saved SIP, the known prices and the entries decide that,
  /// not how the user got here.
  ///
  /// Whatever the saved SIP counted stays on record, also when it is not due any
  /// more: putting a wrong date, frequency or answer right brings it back.
  HoldingSchedule _sip(double amount) {
    final HoldingSchedule sip = HoldingSchedule(
      type: ScheduleType.sip,
      startDate: startDate,
      durationValue: _duration,
      durationUnit: durationUnit,
      frequency: frequency,
      contributionAmount: amount,
      reconciledDate: includedThrough,
    );
    final Set<String> due = ScheduleCalculator.countedSipInstallments(
      sip,
      asOf: today,
    ).toSet();
    final Map<String, double> paid = <String, double>{
      for (final SipLot lot in _saved?.sipLots ?? const <SipLot>[])
        lot.date: lot.investedAmount,
    };
    final bool forAll = asksAboutNewAmount && newAmountForAll;
    double costOf(String date) =>
        forAll ? amount : paid[date] ?? _costNear(date) ?? amount;
    return sip.copyWith(
      sipLots: <SipLot>[
        for (final String date in <String>{
          ...due,
          ...paid.keys,
        }.toList()..sort())
          if (_prices[date] case final SipLot bought)
            bought.withAmount(costOf(date))
          // Without a price, only a cost the terms do not tell is worth noting.
          else if (!due.contains(date) || costOf(date) != amount)
            SipLot.unpriced(date: date, investedAmount: costOf(date)),
      ],
    );
  }

  /// What an installment cost that the saved SIP did not have, because its dates
  /// were wrong: the same as the nearest one it did have. After the last one, a
  /// new amount can have been agreed already.
  double? _costNear(String date) {
    SipLot? before;
    for (final SipLot lot in _saved?.sipLots ?? const <SipLot>[]) {
      if (lot.date.compareTo(date) < 0) {
        before = lot;
        continue;
      }
      if (before == null) return lot.investedAmount;
      final DateTime day = parseIsoDate(date)!;
      final bool isNearer =
          day.difference(parseIsoDate(before.date)!) <
          parseIsoDate(lot.date)!.difference(day);
      return (isNearer ? before : lot).investedAmount;
    }
    return _saved?.contributionAmount;
  }

  /// What the last lookup of prices returned, if there was one.
  SipPriceResolution? get lookedUp => _lookedUp;

  double? get latestPrice => _lookedUp?.latestPrice ?? _latestPrice;

  /// Takes in [prices], whatever was changed while they were looked up.
  void addPrices(SipPriceResolution prices) {
    _lookedUp = prices;
    _learnPrices(prices.schedule);
  }

  /// The past installments whose closing price is not known, earliest first.
  List<String> get datesWithoutPrice => <String>[
    if (schedule case final HoldingSchedule sip)
      for (final String date in ScheduleCalculator.unpricedSipInstallments(
        sip,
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
        existingUnits: existingUnits,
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
