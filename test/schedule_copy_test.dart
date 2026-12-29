import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/schedule/schedule_copy.dart';

String _english(String text) => text;

/// ₹500,000 at 7.25% compounded quarterly from 9 Dec 2025.
const HoldingSchedule _fixedTerms = HoldingSchedule(
  type: ScheduleType.fixedDeposit,
  startDate: '2025-12-09',
  annualRatePercent: 7.25,
  durationValue: 24,
);

/// The same deposit without an end.
const HoldingSchedule _openEndedTerms = HoldingSchedule(
  type: ScheduleType.fixedDeposit,
  startDate: '2025-12-09',
  annualRatePercent: 7.25,
);

ScheduleValuation _fixedDeposit({
  HoldingSchedule terms = _fixedTerms,
  required DateTime asOf,
}) => ScheduleCalculator.evaluateFixedDeposit(
  principal: 500000,
  schedule: terms,
  asOf: asOf,
);

/// ₹10,000 a month for 36 months at 6.7% compounded quarterly, from 1 Oct 2025.
const HoldingSchedule _recurringTerms = HoldingSchedule(
  type: ScheduleType.recurringDeposit,
  startDate: '2025-10-01',
  annualRatePercent: 6.7,
  durationValue: 36,
);

ScheduleValuation _recurringDeposit({required DateTime asOf}) =>
    ScheduleCalculator.evaluateRecurringDeposit(
      installmentAmount: 10000,
      schedule: _recurringTerms,
      asOf: asOf,
    );

/// After fifteen installments.
final ScheduleValuation _runningRecurringDeposit = _recurringDeposit(
  asOf: DateTime.utc(2026, 12),
);

final ScheduleValuation _maturedRecurringDeposit = _recurringDeposit(
  asOf: DateTime.utc(2029),
);

/// ₹15,000 a month from 5 Apr 2026, each past installment bought at ₹250.
final HoldingSchedule _sipTerms = HoldingSchedule(
  type: ScheduleType.sip,
  startDate: '2026-04-05',
  contributionAmount: 15000,
  sipLots: <SipLot>[
    for (int month = 4; month <= 12; month++)
      SipLot(
        date: '2026-${'$month'.padLeft(2, '0')}-05',
        investedAmount: 15000,
        executionPrice: 250,
        units: 60,
      ),
  ],
);

/// The same SIP, planned to end with its ninth installment.
final HoldingSchedule _completedSipTerms = HoldingSchedule(
  type: ScheduleType.sip,
  startDate: '2026-04-05',
  durationValue: 9,
  contributionAmount: 15000,
  sipLots: _sipTerms.sipLots,
);

/// The SIP as of 9 Dec 2026, after nine installments.
ScheduleValuation _sip({HoldingSchedule? terms, required double? price}) =>
    ScheduleCalculator.evaluateSip(
      existingUnits: 172.7,
      currentPrice: price,
      schedule: terms ?? _sipTerms,
      asOf: DateTime.utc(2026, 12, 9),
    );

/// What the calculator returns when all nine installments use the latest price:
/// rounding leaves the gain a hair below zero.
const ScheduleValuation _sipAtLatestPrice = ScheduleValuation(
  type: ScheduleType.sip,
  currentValue: 140820,
  principalOrInvested: 135000,
  interestOrGain: -2.9103830456733704e-11,
  gainPercent: -2.1558392930913853e-14,
  nextEventDate: '2027-01-05',
  completedCount: 9,
  existingUnits: 172.7,
  sipUnits: 4005.93,
  sipMarketValue: 135000,
);

/// ₹100,000 owed on 9 Nov 2026 and repaid over 12 months. Its EMI at 12% a year
/// is ₹8,884.88, of which ₹7,884.88 is principal in the first month.
const HoldingSchedule _loanTerms = HoldingSchedule(
  type: ScheduleType.loanEmi,
  startDate: '2026-11-09',
  durationValue: 12,
  emiAmount: 8884.88,
);

/// The same loan, set up from its rate instead of its EMI.
const HoldingSchedule _loanTermsByRate = HoldingSchedule(
  type: ScheduleType.loanEmi,
  startDate: '2026-11-09',
  durationValue: 12,
  loanInputMode: LoanInputMode.rate,
  annualRatePercent: 12,
);

/// The same loan while its EMI is not known.
const HoldingSchedule _incompleteLoanTerms = HoldingSchedule(
  type: ScheduleType.loanEmi,
  startDate: '2026-11-09',
  durationValue: 12,
);

ScheduleValuation _loan({
  HoldingSchedule terms = _loanTerms,
  required DateTime asOf,
}) => ScheduleCalculator.evaluateLoanEmi(
  principal: 100000,
  schedule: terms,
  asOf: asOf,
);

/// Each figure as "label: value", with its tone when it has one.
List<String> _figures(
  ScheduleValuation valuation,
  HoldingSchedule schedule, {
  required bool details,
  bool hideBalances = false,
}) => <String>[
  for (final ScheduleFigure figure in scheduleFigures(
    valuation,
    schedule,
    currency: 'INR',
    details: details,
    hideBalances: hideBalances,
    formatDate: (String iso) => 'on $iso',
    localize: _english,
  ))
    '${figure.label}: ${figure.value}'
        '${figure.tone == ScheduleTone.neutral ? '' : ' (${figure.tone.name})'}',
];

/// The characters of right-to-left [text] in the order they are painted, from
/// the left edge to the right.
String _painted(String text) {
  final TextPainter painter = TextPainter(
    text: TextSpan(text: text),
    textDirection: TextDirection.rtl,
  )..layout();
  final List<(double, String)> glyphs = <(double, String)>[];
  for (int i = 0; i < text.length; i++) {
    final List<TextBox> boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    );
    if (boxes.isNotEmpty && boxes.first.right > boxes.first.left) {
      glyphs.add((boxes.first.left, text[i]));
    }
  }
  painter.dispose();
  glyphs.sort((a, b) => a.$1.compareTo(b.$1));
  return glyphs.map(((double, String) glyph) => glyph.$2).join();
}

void main() {
  final String? originalLocale = Intl.defaultLocale;
  setUpAll(() => Intl.defaultLocale = 'en_US');
  tearDownAll(() => Intl.defaultLocale = originalLocale);

  test('rates, amounts per period, progress and units read naturally', () {
    expect(scheduleRate(7.25, _english), '7.25% p.a.');
    expect(scheduleRate(7, _english), '7% p.a.');

    String per(ScheduleFrequency frequency) =>
        amountPer(15000, 'INR', frequency, _english);
    expect(per(ScheduleFrequency.weekly), '₹15,000 / week');
    expect(per(ScheduleFrequency.biweekly), '₹15,000 / 2 weeks');
    expect(per(ScheduleFrequency.monthly), '₹15,000 / month');
    expect(per(ScheduleFrequency.quarterly), '₹15,000 / quarter');

    expect(monthsLeft(138, _english), '138 months left');
    expect(monthsLeft(1, _english), '1 month left');

    const ScheduleValuation openEnded = ScheduleValuation(
      type: ScheduleType.recurringDeposit,
      currentValue: 0,
      completedCount: 15,
    );
    expect(
      installmentsPaid(_runningRecurringDeposit, _english),
      '15 of 36 paid',
    );
    expect(installmentsPaid(openEnded, _english), '15');

    expect(scheduleUnits(712.6982), '712.7');
    expect(scheduleUnits(2000), '2000');
  });

  group('entry tile summary', () {
    test('a deposit shows its rate or progress and the interest earned', () {
      expect(
        scheduleSummary(
          _fixedDeposit(asOf: DateTime.utc(2026, 12, 9)),
          _fixedTerms,
          'INR',
          _english,
        ),
        'FD · 7.25% p.a. · +₹37,248',
      );
      expect(
        scheduleSummary(
          _runningRecurringDeposit,
          _recurringTerms,
          'INR',
          _english,
        ),
        'RD · 15 of 36 paid · +₹5,973',
      );
    });

    test('a matured deposit says so', () {
      expect(
        scheduleSummary(
          _fixedDeposit(asOf: DateTime.utc(2028)),
          _fixedTerms,
          'INR',
          _english,
        ),
        'FD · 7.25% p.a. · Matured',
      );
      expect(
        scheduleSummary(
          _maturedRecurringDeposit,
          _recurringTerms,
          'INR',
          _english,
        ),
        'RD · Matured · +₹39,492',
      );
    });

    test('a SIP shows what is invested each time and how it is doing', () {
      String summary(ScheduleValuation valuation) =>
          scheduleSummary(valuation, _sipTerms, 'INR', _english);

      expect(summary(_sip(price: 275)), '₹15,000 / month · +10.0%');
      expect(summary(_sip(price: 225)), '₹15,000 / month · -10.0%');
      expect(summary(_sip(price: null)), '₹15,000 / month');
      expect(
        summary(
          _sip(
            terms: _sipTerms.copyWith(reconciledDate: '2026-12-09'),
            price: 275,
          ),
        ),
        '₹15,000 / month',
      );
    });

    test('rounding alone never shows a SIP as a loss', () {
      expect(
        scheduleSummary(_sipAtLatestPrice, _sipTerms, 'INR', _english),
        '₹15,000 / month · +0.0%',
      );
    });

    test('a loan shows its EMI and how long is left', () {
      String summary(DateTime asOf) =>
          scheduleSummary(_loan(asOf: asOf), _loanTerms, 'INR', _english);

      expect(
        summary(DateTime.utc(2026, 12, 9)),
        '₹8,885 / month · 11 months left',
      );
      expect(
        summary(DateTime.utc(2027, 10, 9)),
        '₹8,885 / month · 1 month left',
      );
      expect(summary(DateTime.utc(2027, 11, 9)), 'Paid off');
    });

    test('an incomplete schedule explains what is missing', () {
      const HoldingSchedule incomplete = HoldingSchedule(
        type: ScheduleType.loanEmi,
        startDate: '2026-11-09',
      );
      final ScheduleValuation valuation = _loan(
        terms: incomplete,
        asOf: DateTime.utc(2026, 12, 9),
      );

      expect(
        scheduleSummary(
          valuation,
          incomplete,
          'INR',
          (String text) => '<$text>',
        ),
        '<${valuation.errorMessage}>',
      );
    });
  });

  group('footer caption', () {
    String caption(ScheduleValuation valuation, {double? unitPrice}) =>
        scheduleCaption(
          valuation,
          currency: 'INR',
          unitPrice: unitPrice,
          localize: _english,
        );

    test('a deposit splits its value into deposits and interest', () {
      expect(
        caption(_fixedDeposit(asOf: DateTime.utc(2026, 12, 9))),
        '₹500,000 + ₹37,248 interest',
      );
      expect(caption(_runningRecurringDeposit), '₹150,000 + ₹5,973 interest');
    });

    test('a SIP shows all its units and the price they are valued at', () {
      // To the paisa, or the two would not multiply to the value beside them.
      expect(caption(_sip(price: 95.64), unitPrice: 95.64), '712.7 × ₹95.64');
      expect(
        caption(
          _sip(
            terms: _sipTerms.copyWith(reconciledDate: '2026-12-09'),
            price: null,
          ),
        ),
        '172.7 × price not fetched yet',
      );
    });

    test('a loan shows the principal repaid', () {
      expect(
        caption(_loan(asOf: DateTime.utc(2026, 12, 9))),
        '₹7,885 principal repaid',
      );
      expect(caption(_loan(asOf: DateTime.utc(2027, 11, 9))), 'Paid off');
    });

    test('an incomplete schedule has no caption', () {
      expect(
        caption(
          _loan(terms: _incompleteLoanTerms, asOf: DateTime.utc(2026, 12, 9)),
        ),
        isEmpty,
      );
    });
  });

  group('figures', () {
    test('a Fixed Deposit shows deposit, interest and maturity amount', () {
      final ScheduleValuation valuation = _fixedDeposit(
        asOf: DateTime.utc(2026, 12, 9),
      );

      expect(_figures(valuation, _fixedTerms, details: true), <String>[
        'Deposit amount: ₹500,000',
        'Interest so far: +₹37,248 (positive)',
        'At maturity: ₹577,270',
      ]);
      expect(_figures(valuation, _fixedTerms, details: false), <String>[
        'Interest so far: +₹37,248 (positive)',
        'At maturity: ₹577,270',
      ], reason: 'the sheet does not repeat the deposit amount just typed');
    });

    test('an open-ended Fixed Deposit looks one year ahead', () {
      expect(
        _figures(
          _fixedDeposit(
            terms: _openEndedTerms,
            asOf: DateTime.utc(2025, 12, 9),
          ),
          _openEndedTerms,
          details: false,
        ),
        <String>['Interest so far: +₹0 (positive)', 'In 1 year: ₹537,248'],
      );
    });

    test('a Recurring Deposit shows its next deposit until it matures', () {
      expect(
        _figures(_runningRecurringDeposit, _recurringTerms, details: true),
        <String>[
          'Deposited so far: ₹150,000',
          'Interest so far: +₹5,973 (positive)',
          'Next deposit: on 2027-01-01',
          'At maturity: ₹399,492',
        ],
      );
      expect(
        _figures(_maturedRecurringDeposit, _recurringTerms, details: true),
        <String>[
          'Deposited so far: ₹360,000',
          'Interest so far: +₹39,492 (positive)',
          'At maturity: ₹399,492',
        ],
      );
    });

    test('a SIP shows money in, worth now, gain or loss and the next date', () {
      expect(_figures(_sip(price: 275), _sipTerms, details: true), <String>[
        'Invested: ₹135,000',
        'Worth now: ₹148,500',
        'Gain / loss: +₹13,500 (+10.0%) (positive)',
        'Next SIP: on 2027-01-05',
      ]);
      expect(
        _figures(_sip(price: 225), _sipTerms, details: true),
        contains('Gain / loss: -₹13,500 (-10.0%) (negative)'),
      );
    });

    test('rounding alone never shows a SIP as a loss', () {
      expect(
        _figures(_sipAtLatestPrice, _sipTerms, details: true),
        contains('Gain / loss: +₹0 (+0.0%) (positive)'),
      );
    });

    test('a SIP leaves out what it cannot know yet', () {
      expect(_figures(_sip(price: null), _sipTerms, details: true), <String>[
        'Invested: ₹135,000',
        'Next SIP: on 2027-01-05',
      ], reason: 'there is no worth or gain without a price');

      final HoldingSchedule corrected = _sipTerms.copyWith(
        reconciledDate: '2026-12-09',
      );
      expect(
        _figures(_sip(terms: corrected, price: 275), corrected, details: true),
        <String>['Next SIP: on 2027-01-05'],
        reason: 'no installment is counted since the units were corrected',
      );
    });

    test('a completed SIP has no next date', () {
      expect(
        _figures(
          _sip(terms: _completedSipTerms, price: 275),
          _completedSipTerms,
          details: true,
        ),
        <String>[
          'Invested: ₹135,000',
          'Worth now: ₹148,500',
          'Gain / loss: +₹13,500 (+10.0%) (positive)',
        ],
      );
    });

    test('a loan shows EMI, rate, principal repaid and the next EMI', () {
      expect(
        _figures(
          _loan(asOf: DateTime.utc(2026, 12, 9)),
          _loanTerms,
          details: true,
        ),
        <String>[
          'Monthly EMI: ₹8,885',
          'Interest rate: 12.00% p.a.',
          'Principal repaid: ₹7,885 (positive)',
          'Next EMI: on 2027-01-09',
        ],
      );
      expect(
        _figures(
          _loan(asOf: DateTime.utc(2027, 11, 9)),
          _loanTerms,
          details: true,
        ),
        <String>[
          'Monthly EMI: ₹8,885',
          'Interest rate: 12.00% p.a.',
          'Principal repaid: ₹100,000 (positive)',
        ],
        reason: 'a loan that is paid off has no next EMI',
      );
    });

    test('the sheet works out whichever of EMI and rate was not typed', () {
      final DateTime asOf = DateTime.utc(2026, 12, 9);

      expect(_figures(_loan(asOf: asOf), _loanTerms, details: false), <String>[
        'Interest rate: 12.00% p.a.',
        'Principal repaid: ₹7,885 (positive)',
        'Next EMI: on 2027-01-09',
      ]);
      expect(
        _figures(
          _loan(terms: _loanTermsByRate, asOf: asOf),
          _loanTermsByRate,
          details: false,
        ),
        <String>[
          'Monthly EMI: ₹8,885',
          'Principal repaid: ₹7,885 (positive)',
          'Next EMI: on 2027-01-09',
        ],
      );
    });

    test('an incomplete schedule has no figures', () {
      expect(
        _figures(
          _loan(terms: _incompleteLoanTerms, asOf: DateTime.utc(2026, 12, 9)),
          _incompleteLoanTerms,
          details: true,
        ),
        isEmpty,
      );
    });

    test('hidden balances keep only percentages and dates', () {
      final DateTime asOf = DateTime.utc(2026, 12, 9);
      List<String> hidden(
        ScheduleValuation valuation,
        HoldingSchedule schedule,
      ) => _figures(valuation, schedule, details: true, hideBalances: true);

      expect(hidden(_fixedDeposit(asOf: asOf), _fixedTerms), <String>[
        'Deposit amount: ••••',
        'Interest so far: •••• (positive)',
        'At maturity: ••••',
      ]);
      expect(hidden(_runningRecurringDeposit, _recurringTerms), <String>[
        'Deposited so far: ••••',
        'Interest so far: •••• (positive)',
        'Next deposit: on 2027-01-01',
        'At maturity: ••••',
      ]);
      expect(hidden(_sip(price: 225), _sipTerms), <String>[
        'Invested: ••••',
        'Worth now: ••••',
        'Gain / loss: -10.0% (negative)',
        'Next SIP: on 2027-01-05',
      ]);
      expect(hidden(_loan(asOf: asOf), _loanTerms), <String>[
        'Monthly EMI: ••••',
        'Interest rate: 12.00% p.a.',
        'Principal repaid: •••• (positive)',
        'Next EMI: on 2027-01-09',
      ]);
    });
  });

  test('Japanese uses its own words and order, with no English left over', () {
    final String Function(String) japanese = const AppLocalizations(
      Locale('ja'),
    ).text;
    final DateTime asOf = DateTime.utc(2026, 12, 9);

    expect(
      scheduleSummary(
        _runningRecurringDeposit,
        _recurringTerms,
        'INR',
        japanese,
      ),
      '積立預金 · 36回中15回積立済み · +₹5,973',
    );
    expect(
      scheduleCaption(
        _loan(asOf: asOf),
        currency: 'INR',
        localize: japanese,
      ),
      '元本 ₹7,885 返済済み',
    );

    for (final (ScheduleValuation valuation, HoldingSchedule schedule)
        in <(ScheduleValuation, HoldingSchedule)>[
          (_fixedDeposit(asOf: asOf), _fixedTerms),
          (_fixedDeposit(asOf: DateTime.utc(2028)), _fixedTerms),
          (_fixedDeposit(terms: _openEndedTerms, asOf: asOf), _openEndedTerms),
          (_runningRecurringDeposit, _recurringTerms),
          (_maturedRecurringDeposit, _recurringTerms),
          (_sip(price: 275), _sipTerms),
          (_sip(price: null), _sipTerms),
          (_loan(asOf: asOf), _loanTerms),
          (_loan(asOf: DateTime.utc(2027, 10, 9)), _loanTerms),
          (_loan(asOf: DateTime.utc(2027, 11, 9)), _loanTerms),
        ]) {
      final List<String> shown = <String>[
        scheduleSummary(valuation, schedule, 'INR', japanese),
        scheduleCaption(valuation, currency: 'INR', localize: japanese),
        for (final ScheduleFigure figure in scheduleFigures(
          valuation,
          schedule,
          currency: 'INR',
          details: true,
          formatDate: (String iso) => iso,
          localize: japanese,
        )) ...<String>[figure.label, figure.value],
      ];
      // "SIP" is the product's name in Japanese too.
      expect(
        shown.join('\n').replaceAll('SIP', ''),
        isNot(contains(RegExp('[A-Za-z]'))),
      );
    }
  });

  test('Arabic keeps signs and symbols on the correct side of amounts', () {
    final String Function(String) arabic = const AppLocalizations(Locale('ar'))
        .text;
    final DateTime asOf = DateTime.utc(2026, 12, 9);

    final String deposit = _painted(
      scheduleSummary(_fixedDeposit(asOf: asOf), _fixedTerms, 'INR', arabic),
    );
    expect(deposit, contains('7.25%'));
    expect(deposit, contains('+₹37,248'));

    // Dirhams have a Latin symbol, which reorders differently from "₹".
    final String caption = _painted(
      scheduleCaption(
        _fixedDeposit(asOf: asOf),
        currency: 'AED',
        localize: arabic,
      ),
    );
    expect(
      caption.indexOf('AED500,000'),
      greaterThan(caption.indexOf('AED37,248')),
      reason: 'the deposit comes first when read from the right',
    );

    final ScheduleFigure gain = scheduleFigures(
      _sip(price: 225),
      _sipTerms,
      currency: 'INR',
      details: true,
      formatDate: (String iso) => iso,
      localize: arabic,
    ).singleWhere((ScheduleFigure f) => f.tone == ScheduleTone.negative);
    expect(_painted(gain.value), '-₹13,500 (-10.0%)');

    final String bought = _painted(
      installmentBought(
        const SipLot(
          date: '2026-12-05',
          investedAmount: 15000,
          executionPrice: 250,
          units: 60,
          priceDate: '2026-12-07',
        ),
        currency: 'INR',
        localize: arabic,
      ),
    );
    expect(bought, contains('₹250.00'));
    expect(
      bought.indexOf('60'),
      greaterThan(bought.indexOf('₹250.00')),
      reason: 'the units come first when read from the right',
    );
  });
}
