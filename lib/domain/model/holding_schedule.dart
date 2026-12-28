import 'dart:convert';
import 'dart:math' as math;

import 'asset_type.dart';
import 'liability_type.dart';

/// Supported optional time-based valuation schedules for holdings.
enum ScheduleType {
  fixedDeposit('FIXED_DEPOSIT'),
  recurringDeposit('RECURRING_DEPOSIT'),
  sip('SIP'),
  loanEmi('LOAN_EMI');

  const ScheduleType(this.storageName);

  final String storageName;

  static ScheduleType? fromName(Object? raw) {
    if (raw is! String) return null;
    for (final ScheduleType value in values) {
      if (value.storageName == raw) return value;
    }
    return null;
  }
}

/// Contribution cadence for Recurring Deposits and SIPs.
enum ScheduleFrequency {
  weekly('WEEKLY', 'Weekly'),
  biweekly('BIWEEKLY', 'Bi-weekly'),
  monthly('MONTHLY', 'Monthly'),
  quarterly('QUARTERLY', 'Quarterly');

  const ScheduleFrequency(this.storageName, this.label);

  final String storageName;
  final String label;

  static ScheduleFrequency fromName(Object? raw) {
    if (raw is String) {
      for (final ScheduleFrequency value in values) {
        if (value.storageName == raw) return value;
      }
    }
    return ScheduleFrequency.monthly;
  }
}

/// Interest compounding frequency for Fixed and Recurring Deposits.
enum CompoundingFrequency {
  quarterly('QUARTERLY', 'Quarterly', 4),
  monthly('MONTHLY', 'Monthly', 12),
  halfYearly('HALF_YEARLY', 'Half-yearly', 2),
  yearly('YEARLY', 'Yearly', 1),
  simple('SIMPLE', 'Simple', 0);

  const CompoundingFrequency(this.storageName, this.label, this.periodsPerYear);

  final String storageName;
  final String label;

  /// Compounding periods per year; `0` represents simple interest.
  final int periodsPerYear;

  static CompoundingFrequency fromName(Object? raw) {
    if (raw is String) {
      for (final CompoundingFrequency value in values) {
        if (value.storageName == raw) return value;
      }
    }
    return CompoundingFrequency.quarterly;
  }
}

/// Unit for deposit duration, SIP duration, or loan tenure.
enum DurationUnit {
  months('MONTHS', 'months'),
  years('YEARS', 'years');

  const DurationUnit(this.storageName, this.label);

  final String storageName;
  final String label;

  static DurationUnit fromName(Object? raw) {
    if (raw is String) {
      for (final DurationUnit value in values) {
        if (value.storageName == raw) return value;
      }
    }
    return DurationUnit.months;
  }
}

/// How the user defines a Loan / Mortgage EMI schedule.
enum LoanInputMode {
  /// User enters Monthly EMI + Outstanding tenure; effective annual rate is implied.
  emi('EMI'),

  /// User enters Interest rate (% p.a.) + Outstanding tenure; monthly EMI is computed.
  rate('RATE');

  const LoanInputMode(this.storageName);

  final String storageName;

  static LoanInputMode fromName(Object? raw) {
    if (raw is String) {
      for (final LoanInputMode value in values) {
        if (value.storageName == raw) return value;
      }
    }
    return LoanInputMode.emi;
  }
}

/// A single resolved SIP installment purchase using historical market pricing.
///
/// Storing the execution price per cycle ensures each installment buys units at
/// the market price on that cycle's trading date so that accumulated units
/// valued at today's market price accurately differ from total invested cash.
class SipLot {
  const SipLot({
    required this.date,
    required this.investedAmount,
    required this.executionPrice,
    required this.units,
    this.priceDate,
    this.isHistorical = true,
  });

  /// What an installment cost while nobody knows yet what it bought.
  const SipLot.unpriced({required this.date, required this.investedAmount})
    : executionPrice = 0,
      units = 0,
      priceDate = null,
      isHistorical = false;

  factory SipLot.fromJson(Map<String, Object?> json) {
    final double invested = (json['investedAmount'] as num?)?.toDouble() ?? 0.0;
    final double price = (json['executionPrice'] as num?)?.toDouble() ?? 0.0;
    final double units =
        (json['units'] as num?)?.toDouble() ??
        (price > 0 ? invested / price : 0.0);
    return SipLot(
      date: json['date'] as String? ?? '',
      investedAmount: invested,
      executionPrice: price,
      units: units,
      priceDate: json['priceDate'] as String?,
      isHistorical: json['isHistorical'] as bool? ?? true,
    );
  }

  /// Scheduled SIP installment date (`YYYY-MM-DD`).
  final String date;

  /// Fixed amount invested on this cycle, in the holding's currency.
  final double investedAmount;

  /// Market price per unit on [priceDate] (or [date]), in the holding's currency.
  /// Zero while it is unknown.
  final double executionPrice;

  /// Units purchased on this cycle (`investedAmount / executionPrice`).
  final double units;

  /// Actual market trading date (`YYYY-MM-DD`) whose close price was used.
  final String? priceDate;

  /// True when [executionPrice] came from historical daily close data.
  final bool isHistorical;

  bool get isPriced => executionPrice > 0 && units > 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'date': date,
    'investedAmount': investedAmount,
    'executionPrice': executionPrice,
    'units': units,
    if (priceDate != null) 'priceDate': priceDate,
    'isHistorical': isHistorical,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SipLot &&
          date == other.date &&
          investedAmount == other.investedAmount &&
          executionPrice == other.executionPrice &&
          units == other.units &&
          priceDate == other.priceDate &&
          isHistorical == other.isHistorical;

  @override
  int get hashCode => Object.hash(
    date,
    investedAmount,
    executionPrice,
    units,
    priceDate,
    isHistorical,
  );
}

/// Optional schedule attached to a Deposit (FD/RD), Stock/Fund (SIP), or
/// Loan/Mortgage (EMI) holding.
class HoldingSchedule {
  const HoldingSchedule({
    required this.type,
    required this.startDate,
    this.annualRatePercent,
    this.durationValue,
    this.durationUnit = DurationUnit.months,
    this.compounding = CompoundingFrequency.quarterly,
    this.frequency = ScheduleFrequency.monthly,
    this.contributionAmount,
    this.reconciledDate,
    this.sipLots = const <SipLot>[],
    this.loanInputMode = LoanInputMode.emi,
    this.emiAmount,
  });

  factory HoldingSchedule.fromJson(Map<String, Object?> json) {
    final ScheduleType? parsedType = ScheduleType.fromName(json['type']);
    if (parsedType == null) {
      throw const FormatException('Unknown schedule type');
    }
    final List<SipLot> lots =
        (json['sipLots'] as List<Object?>?)
            ?.whereType<Map<String, Object?>>()
            .map(SipLot.fromJson)
            .where(
              (SipLot lot) =>
                  parseIsoDate(lot.date) != null &&
                  lot.investedAmount.isFinite &&
                  lot.investedAmount > 0 &&
                  lot.executionPrice.isFinite &&
                  lot.executionPrice >= 0 &&
                  lot.units.isFinite &&
                  lot.units >= 0,
            )
            .toList(growable: false) ??
        const <SipLot>[];
    return HoldingSchedule(
      type: parsedType,
      startDate: json['startDate'] as String? ?? '',
      annualRatePercent: (json['annualRatePercent'] as num?)?.toDouble(),
      durationValue: (json['durationValue'] as num?)?.toInt(),
      durationUnit: DurationUnit.fromName(json['durationUnit']),
      compounding: CompoundingFrequency.fromName(json['compounding']),
      frequency: ScheduleFrequency.fromName(json['frequency']),
      contributionAmount: (json['contributionAmount'] as num?)?.toDouble(),
      reconciledDate: _nonEmpty(json['reconciledDate']),
      sipLots: lots,
      loanInputMode: LoanInputMode.fromName(json['loanInputMode']),
      emiAmount: (json['emiAmount'] as num?)?.toDouble(),
    );
  }

  static HoldingSchedule? tryFromJsonString(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return tryFromJson(decoded);
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  static HoldingSchedule? tryFromJson(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    try {
      final HoldingSchedule schedule = HoldingSchedule.fromJson(raw);
      if (parseIsoDate(schedule.startDate) == null) return null;
      return schedule;
    } on FormatException {
      return null;
    }
  }

  static bool supportsAssetType(AssetType type) =>
      type == AssetType.bankDeposit ||
      type == AssetType.stock ||
      type == AssetType.mutualFund;

  static bool supportsLiabilityType(LiabilityType type) =>
      type == LiabilityType.loan || type == LiabilityType.mortgage;

  final ScheduleType type;

  /// Deposit date, first installment date, SIP start date, or loan principal
  /// as-of date in local calendar ISO format (`YYYY-MM-DD`).
  final String startDate;

  /// Annual interest rate in percent (e.g. `7.25` for 7.25% p.a.).
  final double? annualRatePercent;

  /// Optional duration or loan tenure value expressed in [durationUnit].
  final int? durationValue;
  final DurationUnit durationUnit;
  final CompoundingFrequency compounding;
  final ScheduleFrequency frequency;

  /// Periodic SIP amount in the holding's currency (for [ScheduleType.sip]). It
  /// applies to installments without a record in [sipLots].
  /// For [ScheduleType.recurringDeposit], the periodic deposit amount lives in
  /// `AssetEntity.manualValue` to avoid double-counting.
  final double? contributionAmount;

  /// Local ISO date (`YYYY-MM-DD`) when SIP units were last reconciled with a
  /// broker statement. Cycles on or before this date are included in
  /// `AssetEntity.quantity`.
  final String? reconciledDate;

  /// What each past [ScheduleType.sip] installment paid and the price it bought
  /// at, keyed by cycle date. A record outranks [contributionAmount], so raising
  /// a SIP leaves its history alone.
  final List<SipLot> sipLots;

  final LoanInputMode loanInputMode;
  final double? emiAmount;

  int? get durationMonths {
    final int? value = durationValue;
    if (value == null || value <= 0) return null;
    return durationUnit == DurationUnit.years ? value * 12 : value;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'type': type.storageName,
    'startDate': startDate,
    if (annualRatePercent != null) 'annualRatePercent': annualRatePercent,
    if (durationValue != null) 'durationValue': durationValue,
    if (durationValue != null) 'durationUnit': durationUnit.storageName,
    if (type == ScheduleType.fixedDeposit ||
        type == ScheduleType.recurringDeposit)
      'compounding': compounding.storageName,
    if (type == ScheduleType.recurringDeposit || type == ScheduleType.sip)
      'frequency': frequency.storageName,
    if (contributionAmount != null) 'contributionAmount': contributionAmount,
    if (reconciledDate != null) 'reconciledDate': reconciledDate,
    if (sipLots.isNotEmpty)
      'sipLots': <Object?>[for (final SipLot lot in sipLots) lot.toJson()],
    if (type == ScheduleType.loanEmi)
      'loanInputMode': loanInputMode.storageName,
    if (emiAmount != null) 'emiAmount': emiAmount,
  };

  String toJsonString() => jsonEncode(toJson());

  HoldingSchedule copyWith({
    ScheduleType? type,
    String? startDate,
    double? annualRatePercent,
    bool clearAnnualRate = false,
    int? durationValue,
    bool clearDuration = false,
    DurationUnit? durationUnit,
    CompoundingFrequency? compounding,
    ScheduleFrequency? frequency,
    double? contributionAmount,
    bool clearContributionAmount = false,
    String? reconciledDate,
    bool clearReconciledDate = false,
    List<SipLot>? sipLots,
    LoanInputMode? loanInputMode,
    double? emiAmount,
    bool clearEmiAmount = false,
  }) => HoldingSchedule(
    type: type ?? this.type,
    startDate: startDate ?? this.startDate,
    annualRatePercent: clearAnnualRate
        ? null
        : (annualRatePercent ?? this.annualRatePercent),
    durationValue: clearDuration ? null : (durationValue ?? this.durationValue),
    durationUnit: durationUnit ?? this.durationUnit,
    compounding: compounding ?? this.compounding,
    frequency: frequency ?? this.frequency,
    contributionAmount: clearContributionAmount
        ? null
        : (contributionAmount ?? this.contributionAmount),
    reconciledDate: clearReconciledDate
        ? null
        : (reconciledDate ?? this.reconciledDate),
    sipLots: sipLots ?? this.sipLots,
    loanInputMode: loanInputMode ?? this.loanInputMode,
    emiAmount: clearEmiAmount ? null : (emiAmount ?? this.emiAmount),
  );

  /// This schedule without the prices its installments were bought at, which
  /// belong to one ticker and currency. What each of them cost stays.
  HoldingSchedule withoutSipPrices() => copyWith(
    sipLots: <SipLot>[
      for (final SipLot lot in sipLots)
        SipLot.unpriced(date: lot.date, investedAmount: lot.investedAmount),
    ],
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HoldingSchedule &&
          type == other.type &&
          startDate == other.startDate &&
          annualRatePercent == other.annualRatePercent &&
          durationValue == other.durationValue &&
          durationUnit == other.durationUnit &&
          compounding == other.compounding &&
          frequency == other.frequency &&
          contributionAmount == other.contributionAmount &&
          reconciledDate == other.reconciledDate &&
          _listEquals(sipLots, other.sipLots) &&
          loanInputMode == other.loanInputMode &&
          emiAmount == other.emiAmount;

  @override
  int get hashCode => Object.hash(
    type,
    startDate,
    annualRatePercent,
    durationValue,
    durationUnit,
    compounding,
    frequency,
    contributionAmount,
    reconciledDate,
    Object.hashAll(sipLots),
    loanInputMode,
    emiAmount,
  );

  static String? _nonEmpty(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  static bool _listEquals<T>(List<T> a, List<T> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Normalized trajectory sample for the Builder Sheet preview curve.
class CurvePoint {
  const CurvePoint({required this.fraction, required this.value});

  final double fraction;
  final double value;
}

/// Result of solving implied interest rate for a loan from principal, EMI, and
/// tenure.
class LoanRateSolution {
  const LoanRateSolution({
    this.annualRatePercent,
    this.monthlyRate,
    this.errorCode,
    this.errorMessage,
  });

  final double? annualRatePercent;
  final double? monthlyRate;
  final String? errorCode;
  final String? errorMessage;

  bool get isValid => errorCode == null && annualRatePercent != null;
}

/// Complete computed valuation for a scheduled holding as of a given date.
class ScheduleValuation {
  const ScheduleValuation({
    required this.type,
    required this.currentValue,
    this.principalOrInvested = 0.0,
    this.interestOrGain = 0.0,
    this.gainPercent,
    this.annualRatePercent,
    this.endDate,
    this.maturityValue,
    this.nextEventDate,
    this.completedCount = 0,
    this.totalCount,
    this.remainingCount,
    this.progress,
    this.todayFraction = 0.5,
    this.isCompleted = false,
    this.isUpcoming = false,
    this.baseUnits = 0.0,
    this.sipUnits = 0.0,
    this.historicalCycleCount = 0,
    this.estimatedCycleCount = 0,
    this.sipMarketValue,
    this.averageBuyPrice,
    this.monthlyEmi,
    this.principalPaid = 0.0,
    this.interestPaid = 0.0,
    this.nextPrincipal = 0.0,
    this.nextInterest = 0.0,
    this.curvePoints = const <CurvePoint>[],
    this.errorMessage,
  });

  final ScheduleType type;

  /// The live holding value in its own currency.
  final double currentValue;

  /// FD principal, RD total deposited, SIP total invested, or Loan starting principal.
  final double principalOrInvested;

  /// FD/RD accrued interest, SIP unrealized gain/loss, or Loan principal paid down.
  final double interestOrGain;

  /// Unrealized gain/loss percentage for SIP (e.g. `9.8` for +9.8%).
  final double? gainPercent;

  /// Effective annual interest rate (% p.a.) for FD, RD, or Loan EMI.
  final double? annualRatePercent;

  /// Maturity (FD/RD), payoff (Loan EMI), or last installment of a fixed-length
  /// SIP, in `YYYY-MM-DD`. Null while the schedule has no end.
  final String? endDate;

  /// Projected value at maturity, or one year from today for an open-ended FD.
  final double? maturityValue;

  /// Next installment / SIP / EMI date (`YYYY-MM-DD`), or null if completed.
  final String? nextEventDate;

  final int completedCount;
  final int? totalCount;
  final int? remainingCount;

  /// Progress in `[0.0, 1.0]`, or null for ongoing open-ended schedules.
  final double? progress;

  /// Horizontal fraction `[0.0, 1.0]` for placing the Today marker on the curve.
  final double todayFraction;

  /// True when FD/RD matured, fixed SIP finished, or Loan balance reached 0.
  final bool isCompleted;
  final bool isUpcoming;

  // SIP-specific metrics
  final double baseUnits;
  final double sipUnits;
  final int historicalCycleCount;
  final int estimatedCycleCount;
  final double? sipMarketValue;
  final double? averageBuyPrice;

  // Loan EMI-specific metrics
  final double? monthlyEmi;
  final double principalPaid;
  final double interestPaid;
  final double nextPrincipal;
  final double nextInterest;

  /// Values from the start to [endDate] (one year from today for an open-ended
  /// deposit), or to today for a SIP. Empty unless the caller asked for a curve,
  /// because Home evaluates every row. A SIP also needs a price and at least two
  /// counted installments.
  final List<CurvePoint> curvePoints;
  final String? errorMessage;

  bool get hasError => errorMessage != null;
  double get totalUnits => baseUnits + sipUnits;
  bool get hasEstimatedSipCycles => estimatedCycleCount > 0;
}

/// Pure financial schedule calculator for Fixed Deposits, Recurring Deposits,
/// Market SIPs (with historical cycle-date prices), and Loan EMI amortization.
class ScheduleCalculator {
  const ScheduleCalculator._();

  static const int maxDurationMonths = 1200;
  static const int _maxGeneratedCycles = 1200;

  /// 25 samples are dense enough to draw the curve without smoothing tricks.
  static const int _curveSegments = 24;

  /// Evaluates a Fixed Deposit as of [asOf].
  static ScheduleValuation evaluateFixedDeposit({
    required double principal,
    required HoldingSchedule schedule,
    DateTime? asOf,
    bool includeCurve = false,
  }) {
    final DateTime today = _dateOnly(asOf ?? DateTime.now());
    final DateTime? start = parseIsoDate(schedule.startDate);
    if (start == null || !principal.isFinite || principal < 0) {
      return ScheduleValuation(
        type: ScheduleType.fixedDeposit,
        currentValue: principal.isFinite ? math.max(0.0, principal) : 0.0,
        errorMessage: 'Enter a valid deposit date and amount.',
      );
    }
    final double ratePct = (schedule.annualRatePercent ?? 0.0).clamp(
      0.0,
      100.0,
    );
    final int? months = schedule.durationMonths;
    if (months != null && months > maxDurationMonths) {
      return ScheduleValuation(
        type: ScheduleType.fixedDeposit,
        currentValue: principal,
        principalOrInvested: principal,
        errorMessage: 'Duration cannot exceed 100 years (1,200 months).',
      );
    }
    final DateTime? maturity = months != null
        ? addCalendarMonths(start, months)
        : null;
    final bool upcoming = today.isBefore(start);
    final bool matured = maturity != null && !today.isBefore(maturity);
    final DateTime effective = upcoming ? start : (matured ? maturity : today);
    final double elapsedMonths = _monthsBetween(start, effective);
    final double horizonMonths = months?.toDouble() ?? elapsedMonths + 12;
    final double elapsedShare = (elapsedMonths / horizonMonths).clamp(0.0, 1.0);
    double valueAfter(double elapsed) =>
        _compound(principal, ratePct, schedule.compounding, elapsed);

    final double currentValue = valueAfter(elapsedMonths);
    final double interestEarned = math.max(0.0, currentValue - principal);
    final double maturityValue = valueAfter(horizonMonths);

    return ScheduleValuation(
      type: ScheduleType.fixedDeposit,
      currentValue: currentValue,
      principalOrInvested: principal,
      interestOrGain: interestEarned,
      annualRatePercent: ratePct,
      endDate: maturity != null ? formatIsoDate(maturity) : null,
      maturityValue: maturityValue,
      progress: months != null ? elapsedShare : null,
      todayFraction: elapsedShare,
      isCompleted: matured,
      isUpcoming: upcoming,
      curvePoints: <CurvePoint>[
        if (includeCurve)
          for (int i = 0; i <= _curveSegments; i++)
            CurvePoint(
              fraction: i / _curveSegments,
              value: valueAfter(horizonMonths * i / _curveSegments),
            ),
      ],
    );
  }

  /// Evaluates a Recurring Deposit as of [asOf].
  static ScheduleValuation evaluateRecurringDeposit({
    required double installmentAmount,
    required HoldingSchedule schedule,
    DateTime? asOf,
    bool includeCurve = false,
  }) {
    final DateTime today = _dateOnly(asOf ?? DateTime.now());
    final DateTime? start = parseIsoDate(schedule.startDate);
    if (start == null || !installmentAmount.isFinite || installmentAmount < 0) {
      return const ScheduleValuation(
        type: ScheduleType.recurringDeposit,
        currentValue: 0.0,
        errorMessage: 'Enter a valid start date and deposit amount.',
      );
    }
    final double ratePct = (schedule.annualRatePercent ?? 0.0).clamp(
      0.0,
      100.0,
    );
    if (schedule.durationMonths != null &&
        schedule.durationMonths! > maxDurationMonths) {
      return const ScheduleValuation(
        type: ScheduleType.recurringDeposit,
        currentValue: 0.0,
        errorMessage: 'Duration cannot exceed 100 years (1,200 months).',
      );
    }
    final int? rawTotalCount = plannedInstallmentCount(
      schedule.durationMonths,
      schedule.frequency,
    );
    final int? totalCount = rawTotalCount != null
        ? math.min(rawTotalCount, _maxGeneratedCycles)
        : null;
    final DateTime? maturity = totalCount != null
        ? stepScheduleDate(start, schedule.frequency, totalCount)
        : null;
    final bool upcoming = today.isBefore(start);
    final bool matured = maturity != null && !today.isBefore(maturity);
    final DateTime effective = upcoming ? start : (matured ? maturity : today);

    DateTime installmentDate(int index) =>
        stepScheduleDate(start, schedule.frequency, index);
    final int cap = totalCount ?? _maxGeneratedCycles;
    int completedCount = 0;
    if (!upcoming) {
      while (completedCount < cap &&
          !installmentDate(completedCount).isAfter(effective)) {
        completedCount++;
      }
    }

    // Time is always measured from the start. Month-end installments (31 Jan,
    // 28 Feb, 31 Mar) are only whole months apart when seen from there.
    final int horizonCount = totalCount ?? 12;
    final double elapsedMonths = _monthsBetween(start, effective);
    final double horizonMonths = _monthsBetween(
      start,
      installmentDate(horizonCount),
    );
    final List<double> dueAfter = <double>[
      for (int i = 0; i < math.max(completedCount, horizonCount); i++)
        _monthsBetween(start, installmentDate(i)),
    ];
    double valueAfter(double elapsed, int count) {
      double value = 0.0;
      for (int i = 0; i < count; i++) {
        value += _compound(
          installmentAmount,
          ratePct,
          schedule.compounding,
          elapsed - dueAfter[i],
        );
      }
      return value;
    }

    final double totalDeposited = completedCount * installmentAmount;
    final double currentValue = valueAfter(elapsedMonths, completedCount);
    final double interestEarned = math.max(0.0, currentValue - totalDeposited);
    final double? maturityValue = totalCount != null
        ? valueAfter(horizonMonths, totalCount)
        : null;
    final DateTime? nextDate =
        totalCount != null && completedCount >= totalCount
        ? null
        : installmentDate(completedCount);
    final double? progress = totalCount != null && totalCount > 0
        ? (completedCount / totalCount).clamp(0.0, 1.0)
        : null;
    final int curveStride = (horizonCount / _curveSegments).ceil();

    return ScheduleValuation(
      type: ScheduleType.recurringDeposit,
      currentValue: currentValue,
      principalOrInvested: totalDeposited,
      interestOrGain: interestEarned,
      annualRatePercent: ratePct,
      endDate: maturity != null ? formatIsoDate(maturity) : null,
      maturityValue: maturityValue,
      nextEventDate: nextDate != null ? formatIsoDate(nextDate) : null,
      completedCount: completedCount,
      totalCount: totalCount,
      remainingCount: totalCount != null
          ? math.max(0, totalCount - completedCount)
          : null,
      progress: progress,
      todayFraction: (elapsedMonths / horizonMonths).clamp(0.0, 1.0),
      isCompleted: matured,
      isUpcoming: upcoming,
      curvePoints: <CurvePoint>[
        if (includeCurve) ...<CurvePoint>[
          // The balance steps up on every due date. Sampling just before each
          // one keeps the line even, all the way to maturity.
          for (int i = 0; i < horizonCount; i += curveStride)
            CurvePoint(
              fraction: dueAfter[i] / horizonMonths,
              value: valueAfter(dueAfter[i], i),
            ),
          CurvePoint(
            fraction: 1.0,
            value: valueAfter(horizonMonths, horizonCount),
          ),
        ],
      ],
    );
  }

  /// Generates all SIP cycle dates (`YYYY-MM-DD`) due on or before [asOf],
  /// excluding dates on or before [HoldingSchedule.reconciledDate].
  static List<String> dueSipCycleDates(
    HoldingSchedule schedule, {
    DateTime? asOf,
  }) {
    final DateTime today = _dateOnly(asOf ?? DateTime.now());
    final DateTime? start = parseIsoDate(schedule.startDate);
    if (start == null || today.isBefore(start)) return const <String>[];
    final DateTime? reconciled = parseIsoDate(schedule.reconciledDate);
    final int? totalCount = plannedInstallmentCount(
      schedule.durationMonths,
      schedule.frequency,
    );
    final int cap = totalCount != null
        ? math.min(totalCount, _maxGeneratedCycles)
        : _maxGeneratedCycles;
    final List<String> dates = <String>[];
    for (int i = 0; i < cap; i++) {
      final DateTime cycleDate = stepScheduleDate(start, schedule.frequency, i);
      if (cycleDate.isAfter(today)) break;
      if (reconciled == null || cycleDate.isAfter(reconciled)) {
        dates.add(formatIsoDate(cycleDate));
      }
    }
    return dates;
  }

  /// Evaluates a Stock or Mutual Fund / ETF SIP as of [asOf].
  ///
  /// A recorded [SipLot] is authoritative for its date: its own amount and units
  /// count, whatever [HoldingSchedule.contributionAmount] is today. Installments
  /// without a record (for example newly due ones awaiting refresh) invest the
  /// current amount. Until a price is recorded, units are bought at
  /// [currentPrice]. Installments still waiting for their closing price are
  /// tracked in [ScheduleValuation.estimatedCycleCount].
  static ScheduleValuation evaluateSip({
    required double baseUnits,
    required double? currentPrice,
    required HoldingSchedule schedule,
    DateTime? asOf,
    bool includeCurve = false,
  }) {
    final DateTime today = _dateOnly(asOf ?? DateTime.now());
    final DateTime? start = parseIsoDate(schedule.startDate);
    final double sipAmount = schedule.contributionAmount ?? 0.0;
    final bool hasPrice =
        currentPrice != null && currentPrice.isFinite && currentPrice > 0;
    final double safeBaseUnits = baseUnits.isFinite && baseUnits > 0
        ? baseUnits
        : 0.0;

    if (start == null || !sipAmount.isFinite || sipAmount <= 0) {
      return ScheduleValuation(
        type: ScheduleType.sip,
        currentValue: hasPrice ? safeBaseUnits * currentPrice : 0.0,
        baseUnits: safeBaseUnits,
        errorMessage: 'Enter a valid SIP start date and contribution amount.',
      );
    }
    if (schedule.durationMonths != null &&
        schedule.durationMonths! > maxDurationMonths) {
      return ScheduleValuation(
        type: ScheduleType.sip,
        currentValue: hasPrice ? safeBaseUnits * currentPrice : 0.0,
        baseUnits: safeBaseUnits,
        errorMessage: 'Duration cannot exceed 100 years (1,200 months).',
      );
    }

    final DateTime? reconciled = parseIsoDate(schedule.reconciledDate);
    final int? rawTotalCount = plannedInstallmentCount(
      schedule.durationMonths,
      schedule.frequency,
    );
    final int? totalCount = rawTotalCount != null
        ? math.min(rawTotalCount, _maxGeneratedCycles)
        : null;
    final bool upcoming = today.isBefore(start);
    final int cap = totalCount ?? _maxGeneratedCycles;

    int totalDueSinceStart = 0;
    DateTime? nextDate;
    final List<String> activeCycles = <String>[];
    if (!upcoming) {
      for (int i = 0; i < cap; i++) {
        final DateTime cycleDate = stepScheduleDate(
          start,
          schedule.frequency,
          i,
        );
        if (cycleDate.isAfter(today)) {
          nextDate = cycleDate;
          break;
        }
        totalDueSinceStart++;
        if (reconciled == null || cycleDate.isAfter(reconciled)) {
          activeCycles.add(formatIsoDate(cycleDate));
        }
      }
      if (nextDate == null &&
          (totalCount == null || totalDueSinceStart < totalCount)) {
        nextDate = stepScheduleDate(
          start,
          schedule.frequency,
          totalDueSinceStart,
        );
      }
    } else {
      nextDate = start;
    }

    final Map<String, SipLot> lotByDate = <String, SipLot>{
      for (final SipLot lot in schedule.sipLots) lot.date: lot,
    };

    double sipInvested = 0.0;
    double sipUnits = 0.0;
    int historicalCycles = 0;
    int estimatedCycles = 0;
    final List<double> curveValues = <double>[];

    for (final String cycleIso in activeCycles) {
      final SipLot? recorded = lotByDate[cycleIso];
      if (recorded != null && recorded.isPriced) {
        sipInvested += recorded.investedAmount;
        sipUnits += recorded.units;
        if (recorded.isHistorical) {
          historicalCycles++;
        } else {
          estimatedCycles++;
        }
      } else {
        final double paid = recorded?.investedAmount ?? sipAmount;
        sipInvested += paid;
        if (hasPrice) {
          sipUnits += paid / currentPrice;
        }
        estimatedCycles++;
      }
      if (includeCurve && hasPrice) {
        curveValues.add((safeBaseUnits + sipUnits) * currentPrice);
      }
    }

    final double totalUnits = safeBaseUnits + sipUnits;
    final double? sipMarketValue = hasPrice ? sipUnits * currentPrice : null;
    final double currentValue = hasPrice ? totalUnits * currentPrice : 0.0;
    final double sipGainLoss = sipMarketValue != null
        ? sipMarketValue - sipInvested
        : 0.0;
    final double? gainPercent = (sipMarketValue != null && sipInvested > 0)
        ? (sipGainLoss / sipInvested) * 100.0
        : null;
    final double? avgBuyPrice = sipUnits > 0 ? sipInvested / sipUnits : null;
    final bool completed =
        totalCount != null && totalDueSinceStart >= totalCount;
    final double? progress = totalCount != null && totalCount > 0
        ? (totalDueSinceStart / totalCount).clamp(0.0, 1.0)
        : null;

    return ScheduleValuation(
      type: ScheduleType.sip,
      currentValue: currentValue,
      principalOrInvested: sipInvested,
      interestOrGain: sipGainLoss,
      gainPercent: gainPercent,
      endDate: totalCount != null
          ? formatIsoDate(
              stepScheduleDate(start, schedule.frequency, totalCount - 1),
            )
          : null,
      nextEventDate: completed || nextDate == null
          ? null
          : formatIsoDate(nextDate),
      completedCount: activeCycles.length,
      totalCount: totalCount,
      remainingCount: totalCount != null
          ? math.max(0, totalCount - totalDueSinceStart)
          : null,
      progress: progress,
      todayFraction: 1.0,
      isCompleted: completed,
      isUpcoming: upcoming,
      baseUnits: safeBaseUnits,
      sipUnits: sipUnits,
      historicalCycleCount: historicalCycles,
      estimatedCycleCount: estimatedCycles,
      sipMarketValue: sipMarketValue,
      averageBuyPrice: avgBuyPrice,
      curvePoints: <CurvePoint>[
        if (curveValues.length >= 2)
          for (int i = 0; i < curveValues.length; i++)
            CurvePoint(
              fraction: i / (curveValues.length - 1),
              value: curveValues[i],
            ),
      ],
    );
  }

  /// Solves the effective annual interest rate (% p.a.) implied by a
  /// reducing-balance loan's [principal], [monthlyEmi], and [tenureMonths].
  static LoanRateSolution solveImpliedLoanRate({
    required double principal,
    required double monthlyEmi,
    required int tenureMonths,
  }) {
    if (!principal.isFinite ||
        principal <= 0 ||
        !monthlyEmi.isFinite ||
        monthlyEmi <= 0 ||
        tenureMonths <= 0) {
      return const LoanRateSolution(
        errorCode: 'incomplete',
        errorMessage: 'Enter principal, monthly EMI, and remaining tenure.',
      );
    }
    if (tenureMonths > maxDurationMonths) {
      return const LoanRateSolution(
        errorCode: 'tenure',
        errorMessage: 'Tenure cannot exceed 100 years (1,200 months).',
      );
    }
    final double totalPaid = monthlyEmi * tenureMonths;
    if (totalPaid < principal - 0.01) {
      return const LoanRateSolution(
        errorCode: 'underpaying',
        errorMessage: 'This EMI is too low to repay the loan in that time.',
      );
    }
    if ((totalPaid - principal).abs() <= 0.01) {
      return const LoanRateSolution(annualRatePercent: 0.0, monthlyRate: 0.0);
    }

    double emiAt(double monthlyRate) {
      if (monthlyRate == 0) return principal / tenureMonths;
      final double denom =
          1.0 - math.pow(1.0 + monthlyRate, -tenureMonths).toDouble();
      if (denom <= 0 || !denom.isFinite) return double.infinity;
      return principal * monthlyRate / denom;
    }

    double lo = 0.0;
    double hi = 0.5; // 600% p.a. upper bound
    if (emiAt(hi) < monthlyEmi) {
      return const LoanRateSolution(
        errorCode: 'extreme',
        errorMessage: 'This EMI is too high for that time. Check both.',
      );
    }
    for (int iter = 0; iter < 64; iter++) {
      final double mid = (lo + hi) / 2.0;
      if (emiAt(mid) < monthlyEmi) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final double monthly = (lo + hi) / 2.0;
    final double annualPct = (monthly * 12.0 * 100.0 * 100.0).round() / 100.0;
    return LoanRateSolution(annualRatePercent: annualPct, monthlyRate: monthly);
  }

  /// Computes standard reducing-balance monthly EMI from [principal],
  /// [annualRatePercent], and [tenureMonths].
  static double? computeEmiFromRate({
    required double principal,
    required double annualRatePercent,
    required int tenureMonths,
  }) {
    if (!principal.isFinite ||
        principal <= 0 ||
        !annualRatePercent.isFinite ||
        annualRatePercent < 0 ||
        tenureMonths <= 0 ||
        tenureMonths > maxDurationMonths) {
      return null;
    }
    if (annualRatePercent == 0.0) return principal / tenureMonths;
    final double r = (annualRatePercent / 100.0) / 12.0;
    final double denom = 1.0 - math.pow(1.0 + r, -tenureMonths).toDouble();
    if (denom <= 0 || !denom.isFinite) return null;
    return principal * r / denom;
  }

  /// Evaluates a Loan or Mortgage reducing-balance EMI schedule as of [asOf].
  static ScheduleValuation evaluateLoanEmi({
    required double principal,
    required HoldingSchedule schedule,
    DateTime? asOf,
    bool includeCurve = false,
  }) {
    final DateTime today = _dateOnly(asOf ?? DateTime.now());
    final DateTime? start = parseIsoDate(schedule.startDate);
    final int? tenureMonths = schedule.durationMonths;
    if (start == null ||
        !principal.isFinite ||
        principal <= 0 ||
        tenureMonths == null ||
        tenureMonths <= 0) {
      return ScheduleValuation(
        type: ScheduleType.loanEmi,
        currentValue: principal.isFinite ? math.max(0.0, principal) : 0.0,
        principalOrInvested: principal.isFinite
            ? math.max(0.0, principal)
            : 0.0,
        errorMessage: 'Enter outstanding principal, start date, and tenure.',
      );
    }
    if (tenureMonths > maxDurationMonths) {
      return ScheduleValuation(
        type: ScheduleType.loanEmi,
        currentValue: principal,
        principalOrInvested: principal,
        errorMessage: 'Tenure cannot exceed 100 years (1,200 months).',
      );
    }

    double monthlyEmi;
    double annualRatePct;
    double monthlyRate;

    if (schedule.loanInputMode == LoanInputMode.rate) {
      final double? rate = schedule.annualRatePercent;
      if (rate == null || !rate.isFinite || rate < 0 || rate > 100) {
        return ScheduleValuation(
          type: ScheduleType.loanEmi,
          currentValue: principal,
          principalOrInvested: principal,
          errorMessage: 'Enter an interest rate between 0% and 100% p.a.',
        );
      }
      final double? computed = computeEmiFromRate(
        principal: principal,
        annualRatePercent: rate,
        tenureMonths: tenureMonths,
      );
      if (computed == null || !computed.isFinite) {
        return ScheduleValuation(
          type: ScheduleType.loanEmi,
          currentValue: principal,
          principalOrInvested: principal,
          errorMessage: 'Could not calculate monthly EMI.',
        );
      }
      monthlyEmi = computed;
      annualRatePct = rate;
      monthlyRate = (rate / 100.0) / 12.0;
    } else {
      final double? emi = schedule.emiAmount;
      if (emi == null || !emi.isFinite || emi <= 0) {
        return ScheduleValuation(
          type: ScheduleType.loanEmi,
          currentValue: principal,
          principalOrInvested: principal,
          errorMessage: 'Enter a positive monthly EMI.',
        );
      }
      final LoanRateSolution solved = solveImpliedLoanRate(
        principal: principal,
        monthlyEmi: emi,
        tenureMonths: tenureMonths,
      );
      if (!solved.isValid) {
        return ScheduleValuation(
          type: ScheduleType.loanEmi,
          currentValue: principal,
          principalOrInvested: principal,
          monthlyEmi: emi,
          errorMessage: solved.errorMessage,
        );
      }
      monthlyEmi = emi;
      annualRatePct = solved.annualRatePercent!;
      monthlyRate = solved.monthlyRate!;
    }

    final bool upcoming = today.isBefore(start);
    int elapsedMonths = 0;
    if (!upcoming) {
      for (int m = 1; m <= tenureMonths; m++) {
        if (!addCalendarMonths(start, m).isAfter(today)) {
          elapsedMonths++;
        } else {
          break;
        }
      }
    }

    double balance = principal;
    double principalPaid = 0.0;
    double interestPaid = 0.0;
    final Set<int> sampleMonths = <int>{
      if (includeCurve)
        for (int i = 1; i < _curveSegments; i++)
          (tenureMonths * i / _curveSegments).round(),
    };
    final List<CurvePoint> curve = <CurvePoint>[
      if (includeCurve) CurvePoint(fraction: 0.0, value: principal),
    ];

    double simBal = principal;
    for (int m = 1; m <= tenureMonths; m++) {
      final double mInterest = simBal * monthlyRate;
      final double mPrincipal = math.min(
        simBal,
        math.max(0.0, monthlyEmi - mInterest),
      );
      simBal = math.max(0.0, simBal - mPrincipal);
      if (m <= elapsedMonths) {
        interestPaid += mInterest;
        principalPaid += mPrincipal;
        balance = simBal;
      }
      if (m < tenureMonths && sampleMonths.contains(m)) {
        curve.add(CurvePoint(fraction: m / tenureMonths, value: simBal));
      }
    }
    if (includeCurve) curve.add(const CurvePoint(fraction: 1.0, value: 0.0));

    final double zeroTolerance = math.max(1e-4, principal * 1e-11);
    if (elapsedMonths >= tenureMonths || balance < zeroTolerance) {
      balance = 0.0;
      principalPaid = principal;
    }
    final bool paidOff = balance == 0.0;
    final int remainingMonths = paidOff
        ? 0
        : math.max(0, tenureMonths - elapsedMonths);
    final double nextInterest = paidOff ? 0.0 : balance * monthlyRate;
    final double nextPrincipal = paidOff
        ? 0.0
        : math.min(balance, math.max(0.0, monthlyEmi - nextInterest));
    final DateTime payoffDate = addCalendarMonths(start, tenureMonths);
    final DateTime? nextEmiDate = paidOff
        ? null
        : addCalendarMonths(start, elapsedMonths + 1);
    final double progress = (principalPaid / principal).clamp(0.0, 1.0);

    return ScheduleValuation(
      type: ScheduleType.loanEmi,
      currentValue: balance,
      principalOrInvested: principal,
      interestOrGain: principalPaid,
      annualRatePercent: annualRatePct,
      endDate: formatIsoDate(payoffDate),
      nextEventDate: nextEmiDate != null ? formatIsoDate(nextEmiDate) : null,
      completedCount: elapsedMonths,
      totalCount: tenureMonths,
      remainingCount: remainingMonths,
      progress: progress,
      todayFraction: (elapsedMonths / tenureMonths).clamp(0.0, 1.0),
      isCompleted: paidOff,
      isUpcoming: upcoming,
      monthlyEmi: monthlyEmi,
      principalPaid: principalPaid,
      interestPaid: interestPaid,
      nextPrincipal: nextPrincipal,
      nextInterest: nextInterest,
      curvePoints: curve,
    );
  }

  /// Returns true when [lot] represents a finalized historical trading-day
  /// close for [cycleIso] (a trading day on or after [cycleIso] and strictly
  /// before [todayIso]), so it should not be re-fetched on subsequent refreshes.
  static bool isFinalizedHistoricalLot(
    SipLot? lot, {
    required String cycleIso,
    required String todayIso,
  }) =>
      lot != null &&
      lot.isHistorical &&
      lot.executionPrice > 0 &&
      lot.priceDate != null &&
      lot.priceDate!.compareTo(cycleIso) >= 0 &&
      lot.priceDate!.compareTo(todayIso) < 0;

  /// Resolves historical daily closing prices onto each due SIP cycle date.
  ///
  /// For each cycle date `d`, selects the first trading day on or after `d`
  /// within a 10-day forward window (matching real-world execution when a cycle
  /// lands on a weekend/holiday), falling back to the nearest trading day on or
  /// before `d` within 10 days (or [fallbackCurrentPrice] when `d` is today).
  ///
  /// Only lots matched to a finalized trading day (`priceDate >= cycleDate` and
  /// `priceDate < today`) are marked `isHistorical: true` so weekend fallbacks
  /// and intraday same-day quotes automatically upgrade once the next trading
  /// day closes. Only the price of a record is ever replaced, never the amount.
  static List<SipLot> resolveSipLotsFromCloses({
    required HoldingSchedule schedule,
    required Map<String, double> dailyClosesByIsoDate,
    double? fallbackCurrentPrice,
    DateTime? asOf,
  }) {
    final double sipAmount = schedule.contributionAmount ?? 0.0;
    if (schedule.type != ScheduleType.sip || sipAmount <= 0) {
      return const <SipLot>[];
    }
    final DateTime today = _dateOnly(asOf ?? DateTime.now());
    final String todayIso = formatIsoDate(today);
    final List<String> cycleDates = dueSipCycleDates(schedule, asOf: today);
    if (cycleDates.isEmpty) return const <SipLot>[];

    final List<String> sortedTradingDays = dailyClosesByIsoDate.keys.toList()
      ..sort();
    final Map<String, SipLot> existingByDate = <String, SipLot>{
      for (final SipLot lot in schedule.sipLots) lot.date: lot,
    };

    final List<SipLot> resolved = <SipLot>[];
    for (final String cycleIso in cycleDates) {
      final SipLot? existing = existingByDate[cycleIso];
      if (isFinalizedHistoricalLot(
        existing,
        cycleIso: cycleIso,
        todayIso: todayIso,
      )) {
        resolved.add(existing!);
        continue;
      }
      final double amount = existing?.investedAmount ?? sipAmount;
      final ({String date, double price})? matched = _matchTradingClose(
        cycleIso,
        sortedTradingDays,
        dailyClosesByIsoDate,
      );
      if (matched != null && matched.price > 0) {
        final bool isFinalized =
            matched.date.compareTo(cycleIso) >= 0 &&
            matched.date.compareTo(todayIso) < 0;
        resolved.add(
          SipLot(
            date: cycleIso,
            investedAmount: amount,
            executionPrice: matched.price,
            units: amount / matched.price,
            priceDate: matched.date,
            isHistorical: isFinalized,
          ),
        );
      } else if (fallbackCurrentPrice != null &&
          fallbackCurrentPrice.isFinite &&
          fallbackCurrentPrice > 0) {
        resolved.add(
          SipLot(
            date: cycleIso,
            investedAmount: amount,
            executionPrice: fallbackCurrentPrice,
            units: amount / fallbackCurrentPrice,
            isHistorical: false,
          ),
        );
      } else if (existing != null) {
        resolved.add(existing);
      }
    }
    return resolved;
  }

  /// Returns [schedule] with [newAmount] for every installment still to come.
  ///
  /// The schedule's amount applies to past installments that have no record, so
  /// each of those is recorded first at the amount it was paid, with
  /// [latestPrice], if there is one, standing in until its closing price is
  /// known.
  static HoldingSchedule raiseSipAmount(
    HoldingSchedule schedule,
    double newAmount, {
    double? latestPrice,
    DateTime? asOf,
  }) {
    final double paid = schedule.contributionAmount ?? 0.0;
    final bool hasPrice =
        latestPrice != null && latestPrice.isFinite && latestPrice > 0;
    final Set<String> recorded = <String>{
      for (final SipLot lot in schedule.sipLots) lot.date,
    };
    return schedule.copyWith(
      contributionAmount: newAmount,
      sipLots: <SipLot>[
        ...schedule.sipLots,
        if (paid > 0)
          for (final String date in dueSipCycleDates(schedule, asOf: asOf))
            if (!recorded.contains(date))
              hasPrice
                  ? SipLot(
                      date: date,
                      investedAmount: paid,
                      executionPrice: latestPrice,
                      units: paid / latestPrice,
                      isHistorical: false,
                    )
                  : SipLot.unpriced(date: date, investedAmount: paid),
      ]..sort((SipLot a, SipLot b) => a.date.compareTo(b.date)),
    );
  }

  static ({String date, double price})? _matchTradingClose(
    String targetIso,
    List<String> sortedDays,
    Map<String, double> closes,
  ) {
    if (sortedDays.isEmpty) return null;
    final DateTime? target = parseIsoDate(targetIso);
    if (target == null) return null;

    // Binary search for the first trading day >= targetIso.
    int lo = 0;
    int hi = sortedDays.length;
    while (lo < hi) {
      final int mid = (lo + hi) >> 1;
      if (sortedDays[mid].compareTo(targetIso) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }

    // Prefer the next trading day on or after cycle date within 10 calendar days.
    if (lo < sortedDays.length) {
      final String candidateIso = sortedDays[lo];
      final DateTime? candidate = parseIsoDate(candidateIso);
      final double? price = closes[candidateIso];
      if (candidate != null &&
          price != null &&
          price.isFinite &&
          price > 0 &&
          _daysBetween(target, candidate) <= 10) {
        return (date: candidateIso, price: price);
      }
    }

    // Fallback to the nearest preceding trading day within 10 calendar days
    // (for example when today's cycle executes before market close).
    if (lo > 0) {
      final String prevIso = sortedDays[lo - 1];
      final DateTime? prev = parseIsoDate(prevIso);
      final double? price = closes[prevIso];
      if (prev != null &&
          price != null &&
          price.isFinite &&
          price > 0 &&
          _daysBetween(prev, target) <= 10) {
        return (date: prevIso, price: price);
      }
    }
    return null;
  }

  static int? plannedInstallmentCount(
    int? durationMonths,
    ScheduleFrequency frequency,
  ) {
    if (durationMonths == null || durationMonths <= 0) return null;
    return switch (frequency) {
      ScheduleFrequency.weekly => math.max(
        1,
        (durationMonths * 4.3333).round(),
      ),
      ScheduleFrequency.biweekly => math.max(
        1,
        (durationMonths * 2.1667).round(),
      ),
      ScheduleFrequency.quarterly => math.max(
        1,
        (durationMonths / 3.0).round(),
      ),
      ScheduleFrequency.monthly => math.max(1, durationMonths),
    };
  }

  static DateTime stepScheduleDate(
    DateTime start,
    ScheduleFrequency frequency,
    int stepIndex,
  ) => switch (frequency) {
    ScheduleFrequency.weekly => DateTime.utc(
      start.year,
      start.month,
      start.day + stepIndex * 7,
    ),
    ScheduleFrequency.biweekly => DateTime.utc(
      start.year,
      start.month,
      start.day + stepIndex * 14,
    ),
    ScheduleFrequency.quarterly => addCalendarMonths(start, stepIndex * 3),
    ScheduleFrequency.monthly => addCalendarMonths(start, stepIndex),
  };

  static double _compound(
    double principal,
    double annualRatePercent,
    CompoundingFrequency compounding,
    double months,
  ) {
    if (principal <= 0 || months <= 0 || annualRatePercent <= 0) {
      return principal;
    }
    final double r = annualRatePercent / 100.0;
    final int n = compounding.periodsPerYear;
    if (n == 0) return principal * (1.0 + r * months / 12.0);
    return principal * math.pow(1.0 + r / n, n * months / 12.0).toDouble();
  }

  /// Interest time from [start] to [end]: whole calendar months plus the
  /// elapsed share of the current one. Banks count every month as 1/12 year,
  /// so a leap day inside the term must not add interest.
  static double _monthsBetween(DateTime start, DateTime end) {
    if (!end.isAfter(start)) return 0.0;
    int months = (end.year - start.year) * 12 + end.month - start.month;
    DateTime from = addCalendarMonths(start, months);
    if (from.isAfter(end)) {
      months--;
      from = addCalendarMonths(start, months);
    }
    final DateTime to = addCalendarMonths(start, months + 1);
    return months + _daysBetween(from, end) / _daysBetween(from, to);
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  static int _daysBetween(DateTime a, DateTime b) => b.difference(a).inDays;
}

/// Parses a `YYYY-MM-DD` local calendar date into a UTC midnight [DateTime],
/// returning null if malformed or out of calendar bounds.
DateTime? parseIsoDate(String? raw) {
  if (raw == null) return null;
  final String trimmed = raw.trim();
  if (trimmed.length != 10 || trimmed[4] != '-' || trimmed[7] != '-') {
    return null;
  }
  final int? year = int.tryParse(trimmed.substring(0, 4));
  final int? month = int.tryParse(trimmed.substring(5, 7));
  final int? day = int.tryParse(trimmed.substring(8, 10));
  if (year == null || month == null || day == null) return null;
  final DateTime parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

/// Formats a [DateTime]'s calendar date as `YYYY-MM-DD`.
String formatIsoDate(DateTime date) {
  final String y = date.year.toString().padLeft(4, '0');
  final String m = date.month.toString().padLeft(2, '0');
  final String d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Adds [months] calendar months to [start], clamping to the last day of the
/// target month (e.g. Jan 31 + 1 month -> Feb 28/29).
DateTime addCalendarMonths(DateTime start, int months) {
  final int totalMonths = (start.year * 12 + (start.month - 1)) + months;
  final int year = totalMonths >= 0
      ? totalMonths ~/ 12
      : ((totalMonths + 1) ~/ 12) - 1;
  final int monthIndex = totalMonths - year * 12; // 0..11
  final int lastDay = DateTime.utc(year, monthIndex + 2, 0).day;
  return DateTime.utc(year, monthIndex + 1, math.min(start.day, lastDay));
}
