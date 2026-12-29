import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart' show Unicode;
import 'package:intl/intl.dart' show Bidi, DateFormat;

import '../../domain/model/holding_schedule.dart';
import '../../util/currency_util.dart';
import '../../util/decimal_format.dart';

/// Whether a figure is good news, bad news or neither.
enum ScheduleTone { neutral, positive, negative }

/// One labelled fact about a schedule.
typedef ScheduleFigure = ({String label, String value, ScheduleTone tone});

/// An annual rate, e.g. "7.25% p.a.".
String scheduleRate(double percent, String Function(String) localize) =>
    _ratePhrase(formatPlainDecimal(percent), localize);

String _ratePhrase(String percent, String Function(String) localize) =>
    localize('{rate}% p.a.').replaceAll('{rate}', percent);

/// What each installment or EMI costs, e.g. "₹15,000 / month".
String amountPer(
  double amount,
  String currency,
  ScheduleFrequency frequency,
  String Function(String) localize,
) => localize(switch (frequency) {
  ScheduleFrequency.weekly => '{amount} / week',
  ScheduleFrequency.biweekly => '{amount} / 2 weeks',
  ScheduleFrequency.monthly => '{amount} / month',
  ScheduleFrequency.quarterly => '{amount} / quarter',
}).replaceAll('{amount}', CurrencyUtil.format(amount, currency));

/// How long a loan still has to run, e.g. "138 months left".
String monthsLeft(int months, String Function(String) localize) => months == 1
    ? localize('1 month left')
    : localize('{count} months left').replaceAll('{count}', '$months');

/// Progress of a Recurring Deposit, e.g. "15 of 36 paid", or only the number
/// paid when it has no planned end.
String installmentsPaid(
  ScheduleValuation valuation,
  String Function(String) localize,
) {
  final String count = '${valuation.completedCount}';
  final int? total = valuation.totalCount;
  if (total == null) return count;
  return localize('{count} of {total} paid')
      .replaceAll('{count}', count)
      .replaceAll('{total}', '$total');
}

/// Facts on one line, e.g. "RD · 15 of 36 paid", in any reading direction.
String joinFacts(List<String> facts) {
  final bool rightToLeft = facts.any(Bidi.hasAnyRtl);
  return facts
      .map((String fact) => rightToLeft ? _isolate(fact) : fact)
      .join(' · ');
}

/// Beside right-to-left words, a bare amount would have its sign and currency
/// symbol moved to the wrong side of its digits.
String _isolate(String text) => '${Unicode.FSI}$text${Unicode.PDI}';

/// A day of a schedule, e.g. "Dec 9, 2027".
String scheduleDate(String iso, Locale locale) {
  final DateTime? date = parseIsoDate(iso);
  return date == null
      ? '—'
      : DateFormat.yMMMd(locale.toLanguageTag()).format(date);
}

/// Units with two decimals at most, e.g. "712.7".
String scheduleUnits(double units) =>
    formatPlainDecimal(double.parse(units.toStringAsFixed(2)));

/// What a past installment of a SIP bought, e.g. "52.1 units at ₹287.90". Until
/// its closing price is known, that is an estimate at the [latestPrice].
String installmentBought(
  SipLot installment, {
  required String currency,
  double? latestPrice,
  required String Function(String) localize,
}) {
  final double price = installment.isPriced
      ? installment.executionPrice
      : latestPrice ?? 0;
  if (price <= 0) return localize('Price pending');
  final String words = localize('{units} units at {price}');
  final String amount = CurrencyUtil.formatRate(price, currency);
  final String bought = words
      .replaceAll('{units}', scheduleUnits(installment.investedAmount / price))
      .replaceAll('{price}', Bidi.hasAnyRtl(words) ? _isolate(amount) : amount);
  return installment.isPriced && installment.isHistorical
      ? bought
      : '≈ $bought';
}

/// The word for a schedule that has run its course, or null until then.
String? finishedWord(
  ScheduleValuation valuation,
  String Function(String) localize,
) => valuation.isCompleted
    ? localize(switch (valuation.type) {
        ScheduleType.fixedDeposit || ScheduleType.recurringDeposit => 'Matured',
        ScheduleType.sip => 'Completed',
        ScheduleType.loanEmi => 'Paid off',
      })
    : null;

/// One line for the entry tile in the asset and liability editors.
String scheduleSummary(
  ScheduleValuation valuation,
  HoldingSchedule schedule,
  String currency,
  String Function(String) localize,
) {
  final String? error = valuation.errorMessage;
  if (error != null) return localize(error);
  final String? finished = finishedWord(valuation, localize);
  final String earned =
      '+${CurrencyUtil.format(valuation.interestOrGain, currency)}';
  switch (valuation.type) {
    case ScheduleType.fixedDeposit:
      return joinFacts(<String>[
        localize('FD'),
        scheduleRate(valuation.annualRatePercent ?? 0, localize),
        finished ?? earned,
      ]);
    case ScheduleType.recurringDeposit:
      return joinFacts(<String>[
        localize('RD'),
        finished ?? installmentsPaid(valuation, localize),
        earned,
      ]);
    case ScheduleType.sip:
      return joinFacts(<String>[
        amountPer(
          schedule.contributionAmount ?? 0,
          currency,
          schedule.frequency,
          localize,
        ),
        if (valuation.gainPercent != null) _gainPercent(valuation),
      ]);
    case ScheduleType.loanEmi:
      if (finished != null) return finished;
      return joinFacts(<String>[
        amountPer(
          valuation.monthlyEmi ?? 0,
          currency,
          ScheduleFrequency.monthly,
          localize,
        ),
        monthsLeft(valuation.remainingCount ?? 0, localize),
      ]);
  }
}

/// The line under a holding on Home, short enough for a phone, e.g.
/// "RD · 15 of 36 paid". [units] says what a SIP holding consists of.
String scheduleSubtitle(
  ScheduleValuation valuation, {
  required String currency,
  String units = '',
  required bool hideBalances,
  required String Function(String) localize,
}) {
  final String? finished = finishedWord(valuation, localize);
  switch (valuation.type) {
    case ScheduleType.fixedDeposit:
      final double interest = valuation.interestOrGain;
      return joinFacts(<String>[
        localize('FD'),
        scheduleRate(valuation.annualRatePercent ?? 0, localize),
        if (finished != null)
          finished
        else if (!hideBalances && interest >= 0.5)
          '+${CurrencyUtil.format(interest, currency)}',
      ]);
    case ScheduleType.recurringDeposit:
      return joinFacts(<String>[
        localize('RD'),
        finished ?? installmentsPaid(valuation, localize),
      ]);
    case ScheduleType.sip:
      return joinFacts(<String>[
        if (units.isNotEmpty) units,
        localize('SIP'),
        ?finished,
      ]);
    case ScheduleType.loanEmi:
      return finished ?? monthsLeft(valuation.remainingCount ?? 0, localize);
  }
}

/// The chip on the details card.
String scheduleStatus(
  ScheduleValuation valuation,
  HoldingSchedule schedule, {
  required String currency,
  required bool hideBalances,
  required String Function(String) localize,
}) {
  final String? finished = finishedWord(valuation, localize);
  if (finished != null) return finished;
  if (valuation.isUpcoming) return localize('Upcoming');
  return switch (valuation.type) {
    ScheduleType.fixedDeposit => scheduleRate(
      valuation.annualRatePercent ?? 0,
      localize,
    ),
    ScheduleType.recurringDeposit => installmentsPaid(valuation, localize),
    ScheduleType.sip when hideBalances => localize(schedule.frequency.label),
    ScheduleType.sip => amountPer(
      schedule.contributionAmount ?? 0,
      currency,
      schedule.frequency,
      localize,
    ),
    ScheduleType.loanEmi => monthsLeft(valuation.remainingCount ?? 0, localize),
  };
}

/// What the figures on the details card leave open, if anything.
String? scheduleNote(
  ScheduleValuation valuation, {
  required String Function(String iso) formatDate,
  required String Function(String) localize,
}) {
  if (valuation.type == ScheduleType.sip) {
    return valuation.hasEstimatedInstallments &&
            valuation.sipMarketValue != null
        ? localize(
            'Some installments use the latest price until their closing price is available.',
          )
        : null;
  }
  final String? endDate = valuation.endDate;
  if (!valuation.isCompleted || endDate == null) return null;
  return localize(
    valuation.type == ScheduleType.loanEmi
        ? 'Loan balance reached zero on {date}.'
        : 'Matured on {date}. Edit to renew or record withdrawal.',
  ).replaceAll('{date}', formatDate(endDate));
}

/// What the units entered for a [sip] already contain.
String existingUnitsHint(
  HoldingSchedule sip, {
  required String Function(String iso) formatDate,
  required String Function(String) localize,
}) {
  final DateTime? start = parseIsoDate(sip.startDate);
  final DateTime? included = parseIsoDate(sip.reconciledDate);
  final DateTime? oldest = parseIsoDate(sip.sipLots.firstOrNull?.date);
  if (included == null &&
      sip.listedThrough != null &&
      start != null &&
      oldest != null &&
      oldest.difference(start).inDays > ScheduleCalculator.sipLeewayDays) {
    // What the older installments bought is among these units.
    return localize(
      'Units from before the oldest listed installment. Use 0 if you had none.',
    );
  }
  if (start == null || included == null || included.isBefore(start)) {
    return localize('Units from before this SIP. Use 0 if you had none.');
  }
  return localize('Includes SIP installments up to {date}.')
      .replaceAll('{date}', formatDate(sip.reconciledDate!));
}

/// How the value above it was reached, in the editor and sheet footers. Empty
/// when nothing can be calculated yet.
String scheduleCaption(
  ScheduleValuation valuation, {
  required String currency,
  double? unitPrice,
  required String Function(String) localize,
}) {
  if (valuation.hasError) return '';
  String money(double amount) => CurrencyUtil.format(amount, currency);
  switch (valuation.type) {
    case ScheduleType.fixedDeposit:
    case ScheduleType.recurringDeposit:
      return localize('{amount} + {interest} interest')
          .replaceAll('{amount}', money(valuation.principalOrInvested))
          .replaceAll('{interest}', money(valuation.interestOrGain));
    case ScheduleType.sip:
      final String price = unitPrice == null
          ? localize('price not fetched yet')
          : CurrencyUtil.formatRate(unitPrice, currency);
      return '${scheduleUnits(valuation.totalUnits)} × $price';
    case ScheduleType.loanEmi:
      return finishedWord(valuation, localize) ??
          localize('{amount} principal repaid')
              .replaceAll('{amount}', money(valuation.principalPaid));
  }
}

/// The facts worth showing about a schedule, in reading order: all of them on
/// the details card ([details]), and in the sheet only those the user did not
/// just type. Empty when nothing can be calculated yet.
List<ScheduleFigure> scheduleFigures(
  ScheduleValuation valuation,
  HoldingSchedule schedule, {
  required String currency,
  required bool details,
  bool hideBalances = false,
  required String Function(String iso) formatDate,
  required String Function(String) localize,
}) {
  if (valuation.hasError) return const <ScheduleFigure>[];
  String money(double amount, {String sign = ''}) => hideBalances
      ? CurrencyUtil.maskShort
      : '$sign${CurrencyUtil.format(amount, currency)}';
  ScheduleFigure figure(
    String label,
    String value, [
    ScheduleTone tone = ScheduleTone.neutral,
  ]) {
    final String localized = localize(label);
    return (
      label: localized,
      value: Bidi.hasAnyRtl(localized) ? _isolate(value) : value,
      tone: tone,
    );
  }

  final String? nextDate = valuation.nextEventDate;
  switch (valuation.type) {
    case ScheduleType.fixedDeposit:
      return <ScheduleFigure>[
        if (details)
          figure('Deposit amount', money(valuation.principalOrInvested)),
        figure(
          'Interest so far',
          money(valuation.interestOrGain, sign: '+'),
          ScheduleTone.positive,
        ),
        figure(
          valuation.endDate == null ? 'In 1 year' : 'At maturity',
          money(valuation.maturityValue ?? valuation.currentValue),
        ),
      ];
    case ScheduleType.recurringDeposit:
      final double? maturityValue = valuation.maturityValue;
      return <ScheduleFigure>[
        figure('Deposited so far', money(valuation.principalOrInvested)),
        figure(
          'Interest so far',
          money(valuation.interestOrGain, sign: '+'),
          ScheduleTone.positive,
        ),
        if (nextDate != null) figure('Next deposit', formatDate(nextDate)),
        if (maturityValue != null) figure('At maturity', money(maturityValue)),
      ];
    case ScheduleType.sip:
      final double? worthNow = valuation.sipMarketValue;
      final String percent = _gainPercent(valuation);
      final String gain = money(
        valuation.interestOrGain.abs(),
        sign: _gainSign(valuation),
      );
      return <ScheduleFigure>[
        if (valuation.completedCount > 0) ...<ScheduleFigure>[
          figure('Invested', money(valuation.principalOrInvested)),
          if (worthNow != null) ...<ScheduleFigure>[
            figure('Worth now', money(worthNow)),
            figure(
              'Gain / loss',
              hideBalances ? percent : '$gain ($percent)',
              _isLoss(valuation)
                  ? ScheduleTone.negative
                  : ScheduleTone.positive,
            ),
          ],
        ],
        if (nextDate != null) figure('Next SIP', formatDate(nextDate)),
      ];
    case ScheduleType.loanEmi:
      final bool rateTyped = schedule.loanInputMode == LoanInputMode.rate;
      final double rate = valuation.annualRatePercent ?? 0;
      return <ScheduleFigure>[
        if (details || rateTyped)
          figure('Monthly EMI', money(valuation.monthlyEmi ?? 0)),
        if (details || !rateTyped)
          figure(
            'Interest rate',
            _ratePhrase(rate.toStringAsFixed(2), localize),
          ),
        figure(
          'Principal repaid',
          money(valuation.principalPaid),
          ScheduleTone.positive,
        ),
        if (nextDate != null) figure('Next EMI', formatDate(nextDate)),
      ];
  }
}

/// Installments bought at today's price can leave a crumb of floating-point
/// error below zero, so only a loss that shows counts as one.
bool _isLoss(ScheduleValuation sip) =>
    sip.interestOrGain <= -0.5 || (sip.gainPercent ?? 0) <= -0.05;

String _gainSign(ScheduleValuation sip) => _isLoss(sip) ? '-' : '+';

String _gainPercent(ScheduleValuation sip) =>
    '${_gainSign(sip)}${(sip.gainPercent ?? 0).abs().toStringAsFixed(1)}%';
