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
  ScheduleDraft({
    required AssetType? assetType,
    required this.currency,
    required String amount,
    required this.today,
    this.heldUnits = 0,
    double? latestPrice,
    HoldingSchedule? applied,
    HoldingSchedule? saved,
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
       _saved =
           applied?.type == ScheduleType.sip && saved?.type == ScheduleType.sip
           ? saved
           : null {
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
    _opened = _entries;
  }

  final String currency;
  final DateTime today;

  /// Units held before this SIP, or including part of it: see
  /// [includedThrough].
  final double heldUnits;
  final double? _latestPrice;

  ScheduleType type;
  String startDate;
  CompoundingFrequency compounding;
  ScheduleFrequency frequency;
  DurationUnit durationUnit;
  LoanInputMode loanInputMode;

  /// Whether the units already held include the installments that are past.
  /// Assumed of a new SIP until the user says otherwise, because the opposite
  /// would count them twice.
  late bool pastIncluded =
      _applied?.reconciledDate != null ||
      _saved == null && (_applied == null || !asksAboutPastInstallments);

  /// Whether a new SIP amount also replaces what past installments paid.
  late bool newAmountForAll = _appliedToAll;

  final HoldingSchedule? _applied;

  /// The SIP in the database, as long as the draft still describes that SIP.
  final HoldingSchedule? _saved;

  /// Whether "All installments" was chosen when the editor's schedule was
  /// applied. Its records then no longer say what was paid.
  late final bool _appliedToAll =
      _saved != null &&
      _applied!.contributionAmount != _saved.contributionAmount &&
      _applied.sipLots.every(
        (SipLot lot) => lot.investedAmount == _applied.contributionAmount,
      );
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
            : 'Duration cannot exceed 100 years (1,200 months).';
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
    if (duration == null) return null;
    return durationUnit == DurationUnit.years ? duration * 12 : duration;
  }

  String get _todayIso => formatIsoDate(today);

  /// Only a SIP from before today, on units already held, can be counted twice.
  bool get asksAboutPastInstallments =>
      type == ScheduleType.sip &&
      heldUnits > 0 &&
      startDate.compareTo(_todayIso) < 0;

  /// Installments up to this date are part of the units already held.
  String? get includedThrough {
    if (!pastIncluded) return null;
    final String? saved = _saved?.reconciledDate;
    final String? applied = _applied?.reconciledDate;
    // The day the saved units were made to match a statement stays put, unless
    // the SIP was set up again since.
    if (saved != null && (applied == null || applied == saved)) return saved;
    return asksAboutPastInstallments ? _todayIso : null;
  }

  bool _hasStarted(String startDate) => startDate.compareTo(_todayIso) <= 0;

  /// Whether installments that are counted were paid at another amount than the
  /// one entered.
  bool get asksAboutNewAmount =>
      _isNewAmount && includedThrough == null && _hasStarted(startDate);

  bool get _isNewAmount {
    final double? amount = _number(ScheduleField.sipAmount);
    return _saved != null &&
        amount != null &&
        amount != _saved.contributionAmount &&
        _hasStarted(_saved.startDate);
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
        final double amount = _number(ScheduleField.sipAmount)!;
        final HoldingSchedule paid = _withPrices(_paidSip(amount));
        return paid.contributionAmount == amount
            ? paid
            : ScheduleCalculator.raiseSipAmount(
                paid,
                amount,
                latestPrice: latestPrice,
                asOf: today,
              );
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

  /// The SIP at the amount its past installments were paid at: the saved one
  /// if [amount] is only for future installments, otherwise [amount] itself.
  ///
  /// Records outrank the schedule's amount, so they are only kept where they
  /// say what was really paid.
  HoldingSchedule _paidSip(double amount) {
    final HoldingSchedule? saved = _saved;
    final bool keepsHistory =
        saved != null &&
        (amount == saved.contributionAmount ||
            _isNewAmount && !(asksAboutNewAmount && newAmountForAll));
    final List<SipLot> records;
    if (keepsHistory) {
      records = _appliedToAll ? saved.sipLots : _applied!.sipLots;
    } else if (amount == _applied?.contributionAmount &&
        (saved == null || _appliedToAll)) {
      records = _applied!.sipLots;
    } else {
      records = const <SipLot>[];
    }
    return HoldingSchedule(
      type: ScheduleType.sip,
      startDate: startDate,
      durationValue: _duration,
      durationUnit: durationUnit,
      frequency: frequency,
      contributionAmount: keepsHistory ? saved.contributionAmount : amount,
      reconciledDate: includedThrough,
      sipLots: records,
    );
  }

  ({HoldingSchedule sip, SipPriceResolution prices})? _priced;

  HoldingSchedule _withPrices(HoldingSchedule sip) =>
      _priced?.sip == sip ? _priced!.prices.schedule : sip;

  /// The last prices that were taken in, if any.
  SipPriceResolution? get prices => _priced?.prices;

  double? get latestPrice => _priced?.prices.latestPrice ?? _latestPrice;

  /// A SIP with past installments that still need their closing price, and the
  /// first of their dates. Null when there is nothing to look up.
  ({HoldingSchedule sip, String from})? get pricesNeeded {
    if (type != ScheduleType.sip || !_isComplete) return null;
    final HoldingSchedule sip = _paidSip(_number(ScheduleField.sipAmount)!);
    if (_priced?.sip == sip) return null;
    final Map<String, SipLot> records = <String, SipLot>{
      for (final SipLot lot in sip.sipLots) lot.date: lot,
    };
    for (final String date in ScheduleCalculator.dueSipCycleDates(
      sip,
      asOf: today,
    )) {
      // Today has no closing price yet, so the latest one is as good as any.
      if (date == _todayIso && latestPrice != null) continue;
      if (!ScheduleCalculator.isFinalizedHistoricalLot(
        records[date],
        cycleIso: date,
        todayIso: _todayIso,
      )) {
        return (sip: sip, from: date);
      }
    }
    return null;
  }

  /// Takes in [prices] for [sip], unless that is no longer what is entered.
  void addPrices(HoldingSchedule sip, SipPriceResolution prices) {
    if (pricesNeeded?.sip == sip) _priced = (sip: sip, prices: prices);
  }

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
        baseUnits: heldUnits,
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
