import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:okanzo/data/local/dao/asset_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/remote/stock/chart_response.dart';
import 'package:okanzo/data/remote/stock/stock_price_service.dart';
import 'package:okanzo/data/remote/stock/stock_search_service.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/portfolio_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/asset/asset_edit_screen.dart';
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/components/holding_editor_chrome.dart';
import 'package:okanzo/ui/schedule/schedule_builder_screen.dart';
import 'package:okanzo/ui/schedule/schedule_copy.dart';
import 'package:okanzo/ui/schedule/schedule_curve.dart';
import 'package:okanzo/ui/schedule/schedule_draft.dart';
import 'package:okanzo/ui/schedule/schedule_figures.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/chart_test_helpers.dart';
import 'helpers/fx_test_helpers.dart';

final DateTime _today = DateTime.utc(2026, 12, 9);

/// The test font is about twice as wide as a real one. On this screen it wraps
/// like a real font on a phone of 360 x 640.
const Size _smallPhoneInTestFont = Size(640, 640);

/// A table with room for one asset.
class _Assets extends Fake implements AssetDao {
  AssetEntity? stored;

  @override
  Future<AssetEntity?> getById(int id) async => stored;

  @override
  Future<int> maxPosition(int portfolioId, AssetType type) async => 0;

  @override
  Future<int> insert(AssetEntity asset) async {
    stored = asset.copyWith(id: 1);
    return 1;
  }

  @override
  Future<void> update(AssetEntity asset) async => stored = asset;
}

class _Portfolios extends Fake implements PortfolioRepository {
  @override
  Stream<List<PortfolioEntity>> observeAll() =>
      Stream<List<PortfolioEntity>>.value(const <PortfolioEntity>[]);
}

class _App extends Fake implements AppContainer {
  _App(this.settingsRepository, this.assetRepository);

  @override
  final SettingsRepository settingsRepository;
  @override
  final AssetRepository assetRepository;
  @override
  final PortfolioRepository portfolioRepository = _Portfolios();
  @override
  final StockSearchService stockSearchService = StockSearchService(
    client: MockClient((_) async => http.Response('', 503)),
  );
}

/// The price service on the other end of the real repository.
class _PriceServer {
  /// The first date each request asked prices for.
  final List<String> requests = <String>[];
  bool online = true;
  Completer<void>? _gate;

  /// Keeps requests waiting until [answer].
  void hold() => _gate = Completer<void>();

  void answer() {
    _gate!.complete();
    _gate = null;
  }

  final _Assets assets = _Assets();
  late final AssetRepository repository = AssetRepository(
    assets,
    StockPriceService(StockApi(client: MockClient(_handle))),
    fxRepositoryForTest(),
  );

  Future<http.Response> _handle(http.Request request) async {
    // The service asks for a week more, in case the date was a holiday.
    final int seconds = int.parse(request.url.queryParameters['period1']!);
    requests.add(
      formatIsoDate(
        DateTime.fromMillisecondsSinceEpoch(
          seconds * 1000,
          isUtc: true,
        ).add(const Duration(days: 7)),
      ),
    );
    await _gate?.future;
    if (!online) throw http.ClientException('Failed host lookup');
    return chartResponse(const <String, double>{
      '2026-09-07': 100,
      '2026-10-05': 200,
      '2026-11-05': 250,
      '2026-12-07': 400,
    }, latestPrice: 500);
  }
}

/// The sheet as an editor opens it, and what it handed back.
class _Sheet {
  bool closed = false;
  ScheduleBuilderResult? result;
}

/// Opens the sheet for an asset of [type], or for a loan without one.
Future<_Sheet> _open(
  WidgetTester tester, {
  AssetType? type,
  String currency = 'INR',
  String amount = '',
  double units = 0,
  double? price,
  String? symbol,
  HoldingSchedule? applied,
  AssetRepository? repository,
  DateTime? asOf,
  Size size = const Size(411, 914),
  double textScale = 1,
  Locale locale = const Locale('en'),
  AppTheme theme = AppTheme.classic,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final _Sheet sheet = _Sheet();
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: buildTheme(brightness: brightness, appTheme: theme),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (BuildContext context, Widget? child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Builder(
        builder: (BuildContext context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              sheet.result = await showScheduleBuilderSheet(
                context,
                ScheduleDraft(
                  assetType: type,
                  currency: currency,
                  amount: amount,
                  units: units,
                  latestPrice: price,
                  applied: applied,
                  today: asOf ?? _today,
                ),
                symbol: symbol,
                assetRepository: repository,
              );
              sheet.closed = true;
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return sheet;
}

Finder _field(String label) => find.byWidgetPredicate(
  (Widget widget) => widget is LabeledTextField && widget.label == label,
);

Finder _picker(String label) => find.byWidgetPredicate(
  (Widget widget) => widget is PickerField && widget.label == label,
);

String _typed(WidgetTester tester, String label) => tester
    .widget<EditableText>(
      find.descendant(of: _field(label), matching: find.byType(EditableText)),
    )
    .controller
    .text;

String _picked(WidgetTester tester, String label) =>
    tester.widget<PickerField>(_picker(label)).value;

final Finder _applyButton = find.byKey(
  const ValueKey<String>('apply-schedule-button'),
);

bool _canApply(WidgetTester tester) =>
    tester.widget<FilledButton>(_applyButton).onPressed != null;

/// The live value in the footer.
final Finder _valueText = find.byWidgetPredicate(
  (Widget widget) =>
      widget.key == const ValueKey<String>('asset-estimated-value') ||
      widget.key == const ValueKey<String>('liability-outstanding-amount'),
);

String _value(WidgetTester tester) => tester.widget<Text>(_valueText).data!;

/// The facts listed below the inputs, by label, also when out of sight.
Map<String, String> _figures(WidgetTester tester) => <String, String>{
  for (final ScheduleFigures grid in tester.widgetList<ScheduleFigures>(
    find.byType(ScheduleFigures, skipOffstage: false),
  ))
    for (final ScheduleFigure figure in grid.figures)
      figure.label: figure.value,
};

/// How the past of a SIP is entered, or null when it is not asked for.
String? _pastBy(WidgetTester tester) {
  final SegmentedChoice<bool>? choice = tester
      .widgetList<SegmentedChoice<bool>>(find.byType(SegmentedChoice<bool>))
      .firstOrNull;
  return choice?.options[choice.selected];
}

Finder _row(String date) => find.byKey(ValueKey<String>('installment-$date'));

/// The listed installments, from the top, with everything said about them.
List<String> _rows(WidgetTester tester) => <String>[
  for (final Element row
      in find
          .byWidgetPredicate(
            (Widget widget) => switch (widget.key) {
              ValueKey<String>(:final String value) => value.startsWith(
                'installment-',
              ),
              _ => false,
            },
          )
          .evaluate())
    <String>[
      for (final Text text in tester.widgetList<Text>(
        find.descendant(
          of: find.byWidget(row.widget),
          matching: find.byType(Text),
        ),
      ))
        text.data!,
    ].join(' | '),
];

/// The dates below the two ends of the curve, or nothing without a curve.
List<String> _curveEnds(WidgetTester tester) => <String>[
  for (final Text label in tester.widgetList<Text>(
    find.descendant(
      of: find.byType(ScheduleCurve, skipOffstage: false),
      matching: find.byType(Text, skipOffstage: false),
      skipOffstage: false,
    ),
  ))
    label.data!,
];

/// The curve as drawn: its line, from the start on, and where today is marked.
({List<Offset> line, Offset today}) _drawnCurve(WidgetTester tester) {
  late Path line;
  late Offset today;
  expect(
    find.descendant(
      of: find.byType(ScheduleCurve),
      matching: find.byType(CustomPaint),
    ),
    paints..everything((Symbol method, List<Object?> arguments) {
      if (method == #drawCircle) today = arguments.first! as Offset;
      if (method == #drawPath &&
          (arguments.last! as Paint).style == PaintingStyle.stroke) {
        line = arguments.first! as Path;
      }
      return true;
    }),
  );
  final PathMetric metric = line.computeMetrics().single;
  return (
    line: <Offset>[
      for (double at = 0; at <= metric.length; at += 0.25)
        metric.getTangentForOffset(at)!.position,
    ],
    today: today,
  );
}

/// Every message shown in red under a field.
List<String> _errors(WidgetTester tester) => <String>[
  for (final TextField field in tester.widgetList<TextField>(
    find.byType(TextField),
  ))
    ?field.decoration?.errorText,
];

Future<void> _enter(WidgetTester tester, String label, String text) async {
  await tester.enterText(
    find.descendant(of: _field(label), matching: find.byType(TextField)),
    text,
  );
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _openPicker(WidgetTester tester, String label) => _tap(
  tester,
  find.descendant(of: _picker(label), matching: find.byType(InkWell)),
);

Future<void> _pickDate(WidgetTester tester, String label, String date) async {
  await _openPicker(tester, label);
  await tester.tap(find.byTooltip('Switch to input'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.byType(TextField),
    ),
    date,
  );
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

Future<void> _pick(WidgetTester tester, String label, String option) async {
  await _openPicker(tester, label);
  await tester.tap(find.widgetWithText(ListTile, option));
  await tester.pumpAndSettle();
}

/// One of each kind of sheet, filled in. The SIP lists nine installments.
const List<(AssetType?, String, HoldingSchedule)> _filledIn =
    <(AssetType?, String, HoldingSchedule)>[
      (
        AssetType.bankDeposit,
        '400000',
        HoldingSchedule(
          type: ScheduleType.fixedDeposit,
          startDate: '2024-03-09',
          annualRatePercent: 7.1,
          durationValue: 24,
        ),
      ),
      (
        AssetType.bankDeposit,
        '15000',
        HoldingSchedule(
          type: ScheduleType.recurringDeposit,
          startDate: '2026-01-01',
          annualRatePercent: 6.8,
          durationValue: 24,
        ),
      ),
      (
        AssetType.mutualFund,
        '',
        HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-04-05',
          contributionAmount: 15000,
        ),
      ),
      (
        null,
        '1200000',
        HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2026-04-05',
          emiAmount: 18500,
          durationValue: 84,
        ),
      ),
    ];

/// Opens [filled] with a new SIP amount typed and prices that fail to load.
Future<void> _openFilledIn(
  WidgetTester tester,
  (AssetType?, String, HoldingSchedule) filled, {
  required Size size,
  double textScale = 1,
  Locale locale = const Locale('en'),
  AppTheme theme = AppTheme.classic,
  Brightness brightness = Brightness.light,
}) async {
  final (AssetType? type, String amount, HoldingSchedule schedule) = filled;
  final bool sip = schedule.type == ScheduleType.sip;
  await _open(
    tester,
    type: type,
    amount: amount,
    units: sip ? 100 : 0,
    price: 250,
    symbol: sip ? 'NIFTYBEES.NS' : null,
    applied: schedule,
    repository: (_PriceServer()..online = false).repository,
    size: size,
    textScale: textScale,
    locale: locale,
    theme: theme,
    brightness: brightness,
  );
  if (!sip) return;
  await tester.enterText(find.byType(TextField).first, '20000');
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens without errors and with nothing invented', (
    WidgetTester tester,
  ) async {
    for (final (AssetType? type, String title, String date, List<String> fields)
        in <(AssetType?, String, String, List<String>)>[
          (
            AssetType.bankDeposit,
            'Deposit schedule',
            'Deposit date',
            <String>[
              'Deposit amount',
              'Interest (% p.a.)',
              'Duration (optional)',
            ],
          ),
          (
            AssetType.mutualFund,
            'SIP schedule',
            'SIP start date',
            <String>['SIP amount', 'Duration (optional)'],
          ),
          (
            null,
            'EMI repayment schedule',
            'As of',
            <String>['Outstanding principal', 'Monthly EMI', 'Time left'],
          ),
        ]) {
      await _open(tester, type: type);
      expect(find.text(title), findsOneWidget);
      expect(_picked(tester, date), 'Dec 9, 2026');
      for (final String field in fields) {
        expect(_typed(tester, field), isEmpty, reason: field);
      }
      expect(_errors(tester), isEmpty);
      expect(_value(tester), '—');
      expect(
        find.text('Complete the required fields with valid values.'),
        findsOneWidget,
      );
      expect(_canApply(tester), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    }
  });

  // Expected values in these three come from the calculator in the prototype.
  testWidgets('a Fixed Deposit is worth more with every detail typed', (
    WidgetTester tester,
  ) async {
    final _Sheet sheet = await _open(tester, type: AssetType.bankDeposit);
    await _pickDate(tester, 'Deposit date', '03/09/2026');
    await _enter(tester, 'Deposit amount', '400000');
    expect(_value(tester), '—');
    await _enter(tester, 'Interest (% p.a.)', '7.1');
    expect(_value(tester), '₹421,680');
    expect(find.text('₹400,000 + ₹21,680 interest'), findsOneWidget);
    expect(_figures(tester).keys, <String>['Interest so far', 'In 1 year']);
    await _enter(tester, 'Duration (optional)', '24');
    expect(_figures(tester), <String, String>{
      'Interest so far': '+₹21,680',
      'At maturity': '₹460,457',
    });

    await _tap(tester, _applyButton);
    expect(
      sheet.result!.schedule,
      const HoldingSchedule(
        type: ScheduleType.fixedDeposit,
        startDate: '2026-03-09',
        annualRatePercent: 7.1,
        durationValue: 24,
      ),
    );
    expect(sheet.result!.updatedAmountText, '400000');
  });

  testWidgets('a Recurring Deposit never takes over the lump sum', (
    WidgetTester tester,
  ) async {
    final _Sheet sheet = await _open(
      tester,
      type: AssetType.bankDeposit,
      amount: '500000',
    );
    expect(_typed(tester, 'Deposit amount'), '500000');
    await _tap(tester, find.text('Recurring (RD)'));
    expect(_typed(tester, 'Installment'), isEmpty);

    await _pickDate(tester, 'First deposit date', '01/01/2026');
    await _enter(tester, 'Installment', '15000');
    await _enter(tester, 'Duration', '2');
    await _tap(tester, find.text('months'));
    await _tap(tester, find.text('years').last);
    await _enter(tester, 'Interest (% p.a.)', '6.8');
    expect(_value(tester), '₹185,954');
    expect(_figures(tester), <String, String>{
      'Deposited so far': '₹180,000',
      'Interest so far': '+₹5,954',
      'Next deposit': 'Jan 1, 2027',
      'At maturity': '₹386,487',
    });

    await _tap(tester, find.text('Fixed deposit (FD)'));
    expect(_typed(tester, 'Deposit amount'), '500000');
    await _tap(tester, find.text('Recurring (RD)'));
    expect(_typed(tester, 'Installment'), '15000');

    await _pick(tester, 'Frequency', 'Quarterly');
    await _pick(tester, 'Compounding', 'Simple');
    await _tap(tester, _applyButton);
    expect(
      sheet.result!.schedule,
      const HoldingSchedule(
        type: ScheduleType.recurringDeposit,
        startDate: '2026-01-01',
        annualRatePercent: 6.8,
        durationValue: 2,
        durationUnit: DurationUnit.years,
        compounding: CompoundingFrequency.simple,
        frequency: ScheduleFrequency.quarterly,
      ),
    );
    expect(sheet.result!.updatedAmountText, '15000');
  });

  testWidgets('a loan shows what is left to repay and what it costs', (
    WidgetTester tester,
  ) async {
    final _Sheet sheet = await _open(tester, amount: '1200000');
    await _pickDate(tester, 'As of', '04/05/2026');
    await _enter(tester, 'Monthly EMI', '18500');
    await _enter(tester, 'Time left', '84');
    expect(_value(tester), '₹1,111,306');
    expect(find.text('₹88,694 principal repaid'), findsOneWidget);
    expect(_figures(tester), <String, String>{
      'Interest rate': '7.66% p.a.',
      'Principal repaid': '₹88,694',
      'Next EMI': 'Jan 5, 2027',
    });

    await _tap(tester, _applyButton);
    expect(
      sheet.result!.schedule,
      const HoldingSchedule(
        type: ScheduleType.loanEmi,
        startDate: '2026-04-05',
        emiAmount: 18500,
        durationValue: 84,
      ),
    );
    expect(sheet.result!.updatedAmountText, '1200000');
  });

  testWidgets('a wrong value is explained once, under its own field', (
    WidgetTester tester,
  ) async {
    // A holding may be worth zero, but nothing is wrong before anyone types.
    await _open(tester, type: AssetType.bankDeposit, amount: '0');
    expect(_typed(tester, 'Deposit amount'), isEmpty);
    await _enter(tester, 'Deposit amount', '400000');
    await _enter(tester, 'Interest (% p.a.)', '7.1');
    expect(_canApply(tester), isTrue);

    for (final (String field, String wrong, String message, String right)
        in <(String, String, String, String)>[
          ('Deposit amount', '0', 'Enter an amount greater than 0', '400000'),
          (
            'Deposit amount',
            '1234567890123456789012345',
            'This number can’t be saved exactly. Enter fewer digits.',
            '400000',
          ),
          (
            'Interest (% p.a.)',
            '100.5',
            'Enter an interest rate between 0% and 100% p.a.',
            '0',
          ),
          (
            'Duration (optional)',
            '0',
            'Enter a duration greater than 0',
            '1200',
          ),
          (
            'Duration (optional)',
            '1201',
            'Duration cannot exceed 100 years (1,200 months).',
            '',
          ),
        ]) {
      await _enter(tester, field, wrong);
      expect(_errors(tester), <String>[message]);
      expect(find.text(message), findsOneWidget);
      expect(_value(tester), '—');
      expect(_canApply(tester), isFalse);
      await _enter(tester, field, right);
      expect(_errors(tester), isEmpty, reason: '$field $right');
      expect(_canApply(tester), isTrue);
    }

    await _enter(tester, 'Duration (optional)', '101');
    expect(_errors(tester), isEmpty);
    await _tap(tester, find.text('months'));
    await _tap(tester, find.text('years').last);
    expect(_errors(tester), <String>[
      'Duration cannot exceed 100 years (1,200 months).',
    ]);
  });

  testWidgets('an EMI is not judged while it is still being typed', (
    WidgetTester tester,
  ) async {
    const String tooLow = 'This EMI is too low to repay the loan in that time.';
    await _open(tester, amount: '1000000');
    await _enter(tester, 'Time left', '60');
    await _enter(tester, 'Monthly EMI', '5');
    await tester.pump(const Duration(milliseconds: 500));
    await _enter(tester, 'Monthly EMI', '5000');
    await tester.pump(const Duration(milliseconds: 500));
    expect(_errors(tester), isEmpty);
    expect(_value(tester), '—');
    expect(_canApply(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 250));
    expect(_errors(tester), <String>[tooLow]);

    // A message on screen does not flicker while it is being put right.
    await _enter(tester, 'Monthly EMI', '500');
    expect(_errors(tester), <String>[tooLow]);
    await _enter(tester, 'Monthly EMI', '20000');
    expect(_errors(tester), isEmpty);
    expect(_canApply(tester), isTrue);

    await _enter(tester, 'Monthly EMI', '900000');
    expect(_errors(tester), isEmpty);
    await tester.showKeyboard(
      find.descendant(
        of: _field('Time left'),
        matching: find.byType(TextField),
      ),
    );
    await tester.pump();
    expect(_errors(tester), <String>[
      'This EMI is too high for that time. Check both.',
    ]);
    expect(_canApply(tester), isFalse);
  });
  testWidgets('EMI and interest rate are converted into each other', (
    WidgetTester tester,
  ) async {
    final Finder swap = find.byKey(
      const ValueKey<String>('toggle-loan-input-mode'),
    );
    final _Sheet sheet = await _open(
      tester,
      amount: '1200000',
      applied: const HoldingSchedule(
        type: ScheduleType.loanEmi,
        startDate: '2026-04-05',
        emiAmount: 18500,
        durationValue: 84,
      ),
    );
    await _tap(tester, swap);
    expect(_typed(tester, 'Interest (% p.a.)'), '7.66');
    expect(_figures(tester).keys, contains('Monthly EMI'));
    // Only looking at the rate leaves the EMI as it was, not at 18,500.84.
    await _tap(tester, swap);
    expect(_typed(tester, 'Monthly EMI'), '18500');

    await _tap(tester, swap);
    await _enter(tester, 'Interest (% p.a.)', '9');
    await _tap(tester, swap);
    expect(_typed(tester, 'Monthly EMI'), '19306.9');
    await _tap(tester, swap);
    expect(_typed(tester, 'Interest (% p.a.)'), '9');
    await _tap(tester, _applyButton);
    expect(
      sheet.result!.schedule,
      const HoldingSchedule(
        type: ScheduleType.loanEmi,
        startDate: '2026-04-05',
        loanInputMode: LoanInputMode.rate,
        annualRatePercent: 9,
        durationValue: 84,
      ),
    );

    // Without interest the exact EMI is 83.333…, which would not quite repay
    // the loan if it were rounded down.
    await _open(
      tester,
      currency: 'USD',
      amount: '1000',
      applied: const HoldingSchedule(
        type: ScheduleType.loanEmi,
        startDate: '2026-06-05',
        loanInputMode: LoanInputMode.rate,
        annualRatePercent: 0,
        durationValue: 12,
      ),
    );
    await _tap(tester, swap);
    expect(_typed(tester, 'Monthly EMI'), '83.34');
    expect(_canApply(tester), isTrue);
  });

  testWidgets('what cannot be converted is left for the user to fill in', (
    WidgetTester tester,
  ) async {
    final Finder swap = find.byKey(
      const ValueKey<String>('toggle-loan-input-mode'),
    );
    await _open(tester, amount: '1000000');
    await _enter(tester, 'Time left', '60');
    await _enter(tester, 'Monthly EMI', '5000');
    await _tap(tester, swap);
    expect(_typed(tester, 'Interest (% p.a.)'), isEmpty);
    expect(_errors(tester), isEmpty);

    await _enter(tester, 'Interest (% p.a.)', '8.5');
    await _enter(tester, 'Time left', '');
    await _tap(tester, swap);
    expect(_typed(tester, 'Monthly EMI'), isEmpty);
    expect(tester.testTextInput.isVisible, isFalse);
  });
  group('what a SIP bought before today', () {
    const HoldingSchedule started = HoldingSchedule(
      type: ScheduleType.sip,
      startDate: '2026-10-05',
      contributionAmount: 15000,
    );
    const List<SipLot> paid = <SipLot>[
      SipLot(
        date: '2026-10-05',
        investedAmount: 15000,
        executionPrice: 200,
        units: 75,
        priceDate: '2026-10-05',
      ),
      SipLot(
        date: '2026-11-05',
        investedAmount: 15000,
        executionPrice: 250,
        units: 60,
        priceDate: '2026-11-05',
      ),
      SipLot(
        date: '2026-12-05',
        investedAmount: 15000,
        executionPrice: 300,
        units: 50,
        priceDate: '2026-12-05',
      ),
    ];
    final Finder byTotal = find.text('Total units');
    final Finder byInstallment = find.text('Each installment');
    final Finder addOne = find.text('Add installment');
    final Finder addAll = find.text('Add all 3 as scheduled');
    final Finder save = find.text('Save');

    final Finder beforeSip = find.text(
      'Units from before this SIP. Use 0 if you had none.',
    );

    /// What is said about scheduled installments that are not on the list.
    String? missing(WidgetTester tester) => tester
        .widgetList<Text>(
          find.textContaining('is not on the list', skipOffstage: false),
        )
        .firstOrNull
        ?.data;

    Future<_Sheet> openSip(
      WidgetTester tester, {
      HoldingSchedule? applied,
      double units = 0,
      double price = 300,
      DateTime? asOf,
      AssetRepository? repository,
    }) => _open(
      tester,
      type: AssetType.mutualFund,
      units: units,
      price: price,
      applied: applied,
      asOf: asOf,
      symbol: repository == null ? null : 'NIFTYBEES.NS',
      repository: repository,
    );

    /// A new SIP that began on 5 October.
    Future<_Sheet> openNew(
      WidgetTester tester, {
      double units = 0,
      AssetRepository? repository,
    }) async {
      final _Sheet sheet = await openSip(
        tester,
        units: units,
        repository: repository,
      );
      await _enter(tester, 'SIP amount', '15000');
      await _pickDate(tester, 'SIP start date', '10/05/2026');
      return sheet;
    }

    testWidgets('has to be entered before the SIP can be applied', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openSip(tester);
      await _enter(tester, 'SIP amount', '15000');
      // One that starts today has no past. Its first 50 units are bought now.
      expect(_pastBy(tester), isNull);
      expect(_value(tester), '₹15,000');
      expect(_canApply(tester), isTrue);

      await _pickDate(tester, 'SIP start date', '10/05/2026');
      expect(_pastBy(tester), 'Total units');
      expect(_typed(tester, 'Total units held'), isEmpty);
      expect(
        find.text(
          'Enter all units you hold today, including every installment up to '
          'Dec 5, 2026. Later ones are added automatically.',
        ),
        findsOneWidget,
      );
      expect(_errors(tester), isEmpty);
      expect(_canApply(tester), isFalse);
      await _tap(tester, byInstallment);
      expect(_canApply(tester), isFalse);

      await _tap(tester, byTotal);
      await _enter(tester, 'Total units held', '412.35');
      expect(_value(tester), '₹123,705');
      expect(_figures(tester), <String, String>{'Next SIP': 'Jan 5, 2027'});
      await _tap(tester, _applyButton);
      expect(sheet.result!.updatedUnitsText, '412.35');
      expect(
        sheet.result!.schedule,
        started.copyWith(
          reconciledDate: '2026-12-09',
          listedThrough: '2026-12-09',
        ),
      );
    });

    testWidgets('can be listed, each installment at the price of its day', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openNew(
        tester,
        repository: _PriceServer().repository,
      );
      await _tap(tester, byInstallment);

      // The first one is suggested as the schedule has it.
      await _tap(tester, addOne);
      expect(_picked(tester, 'Date'), 'Oct 5, 2026');
      expect(_typed(tester, 'Amount'), '15000');
      await _tap(tester, save);
      // The second was a day early and larger, and the third never happened.
      await _tap(tester, addOne);
      expect(_picked(tester, 'Date'), 'Nov 5, 2026');
      await _pickDate(tester, 'Date', '11/04/2026');
      await _enter(tester, 'Amount', '25000');
      await _tap(tester, save);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_rows(tester), <String>[
        'Nov 4, 2026 | 100 units at ₹250.00 | ₹25,000',
        'Oct 5, 2026 | 75 units at ₹200.00 | ₹15,000',
      ]);
      expect(_figures(tester)['Invested'], '₹40,000');
      expect(
        missing(tester),
        'The installment of Dec 5, 2026 is not on the list, '
        'so it does not count.',
      );
      // The early one was that of November, so the next is that of December.
      await _tap(tester, addOne);
      expect(_picked(tester, 'Date'), 'Dec 5, 2026');
      await _tap(tester, find.text('Cancel'));
      // 175 units, now worth 500 each.
      expect(_value(tester), '₹87,500');

      await _tap(tester, _applyButton);
      expect(sheet.result!.updatedUnitsText, isNull);
      expect(
        sheet.result!.schedule,
        started.copyWith(
          listedThrough: '2026-12-09',
          sipLots: <SipLot>[
            paid.first,
            const SipLot(
              date: '2026-11-04',
              investedAmount: 25000,
              executionPrice: 250,
              units: 100,
              priceDate: '2026-11-05',
            ),
          ],
        ),
      );
    });

    testWidgets('can be added as scheduled at once, and then put right', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openNew(tester);
      await _tap(tester, byInstallment);
      await _tap(tester, addAll);
      expect(_rows(tester), <String>[
        'Dec 5, 2026 | ≈ 50 units at ₹300.00 | ₹15,000',
        'Nov 5, 2026 | ≈ 50 units at ₹300.00 | ₹15,000',
        'Oct 5, 2026 | ≈ 50 units at ₹300.00 | ₹15,000',
      ]);
      await _tap(tester, _row('2026-11-05'));
      await _enter(tester, 'Amount', '20000');
      await _tap(tester, save);
      await _tap(tester, _row('2026-12-05'));
      await _tap(tester, find.text('Remove'));
      expect(_figures(tester)['Invested'], '₹35,000');

      await _tap(tester, find.text('Remove all'));
      expect(_rows(tester), isEmpty);
      expect(_canApply(tester), isFalse);
      await _tap(tester, find.text('Undo'));
      expect(_figures(tester)['Invested'], '₹35,000');
      await _tap(tester, _applyButton);
      expect(sheet.result!.schedule!.sipLots, const <SipLot>[
        SipLot.unpriced(date: '2026-10-05', investedAmount: 15000),
        SipLot.unpriced(date: '2026-11-05', investedAmount: 20000),
      ]);
    });

    testWidgets('has one installment a day, of some amount', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openSip(tester, applied: started);
      expect(_pastBy(tester), 'Each installment');
      final List<String> before = _rows(tester);
      expect(before, hasLength(3));
      await _tap(tester, _row('2026-11-05'));
      await _pickDate(tester, 'Date', '10/05/2026');
      await _tap(tester, save);
      expect(find.text('This date is already on the list.'), findsOneWidget);
      await _pickDate(tester, 'Date', '10/06/2026');
      await _enter(tester, 'Amount', '0');
      await _tap(tester, save);
      expect(find.text('Enter an amount greater than 0'), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(_rows(tester), before);

      // Nothing has changed, so nothing is asked on the way out.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(sheet.closed, isTrue);
    });

    testWidgets('may be part of the units entered before', (
      WidgetTester tester,
    ) async {
      for (final Future<_Sheet> Function() open in <Future<_Sheet> Function()>[
        () => openNew(tester, units: 120),
        // Applied as if it began today, and put right a moment later.
        () async {
          final _Sheet sheet = await openSip(
            tester,
            units: 120,
            applied: const HoldingSchedule(
              type: ScheduleType.sip,
              startDate: '2026-12-09',
              contributionAmount: 15000,
            ),
          );
          await _pickDate(tester, 'SIP start date', '10/05/2026');
          return sheet;
        },
      ]) {
        final _Sheet sheet = await open();
        expect(_typed(tester, 'Total units held'), '120');
        expect(_value(tester), '₹36,000');
        expect(_canApply(tester), isTrue);

        // A list may repeat some of those 120 units, so they are asked for
        // again.
        await _tap(tester, byInstallment);
        expect(_typed(tester, 'Existing units'), isEmpty);
        // Nothing is listed yet, but these must not be all of the 120.
        expect(beforeSip, findsOneWidget);
        await _enter(tester, 'Existing units', '20');
        await _tap(tester, addAll);
        expect(_value(tester), '₹51,000');
        await _tap(tester, _row('2026-12-05'));
        await _tap(tester, find.text('Remove'));
        expect(
          missing(tester),
          'The installment of Dec 5, 2026 is not on the list, '
          'so it does not count.',
          reason: 'units from before the SIP cannot be from its last month',
        );
        await _tap(tester, addOne);
        await _tap(tester, save);
        await _tap(tester, _applyButton);
        expect(sheet.result!.updatedUnitsText, '20');
        expect(sheet.result!.schedule!.reconciledDate, isNull);
        expect(sheet.result!.schedule!.sipLots, hasLength(3));
      }
    });

    testWidgets('stays as it is whatever the terms become', (
      WidgetTester tester,
    ) async {
      // As 1.9.0 left it: every installment recorded, and nobody asked.
      final HoldingSchedule saved = started.copyWith(sipLots: paid);
      for (final (String what, Future<void> Function() change)
          in <(String, Future<void> Function())>[
            ('nothing', () async {}),
            (
              'an earlier start',
              () => _pickDate(tester, 'SIP start date', '04/10/2026'),
            ),
            (
              'a start still to come',
              () => _pickDate(tester, 'SIP start date', '01/20/2027'),
            ),
            ('a frequency', () => _pick(tester, 'Frequency', 'Quarterly')),
            ('an amount', () => _enter(tester, 'SIP amount', '20000')),
            ('a duration', () => _enter(tester, 'Duration (optional)', '1')),
          ]) {
        final _Sheet sheet = await openSip(tester, applied: saved, units: 20);
        expect(_typed(tester, 'Existing units'), '20', reason: what);
        await change();
        expect(_figures(tester)['Invested'], '₹45,000', reason: what);
        // 20 + 75 + 60 + 50 units.
        expect(_value(tester), '₹61,500', reason: what);
        await _tap(tester, _applyButton);
        final HoldingSchedule applied = sheet.result!.schedule!;
        expect(applied.sipLots, paid, reason: what);
        expect(applied.listedThrough, '2026-12-09', reason: what);
      }
    });

    testWidgets('keeps the old amount when a SIP is raised, twice', (
      WidgetTester tester,
    ) async {
      List<double> amounts(HoldingSchedule schedule) => <double>[
        for (final SipLot lot in schedule.sipLots) lot.investedAmount,
      ];
      final _Sheet first = await openSip(tester, applied: started);
      await _enter(tester, 'SIP amount', '20000');
      await _tap(tester, _applyButton);
      final HoldingSchedule raised = first.result!.schedule!;
      expect(raised.contributionAmount, 20000);
      expect(amounts(raised), <double>[15000, 15000, 15000]);

      // Two months later there are two more, at the new amount.
      final _Sheet second = await openSip(
        tester,
        applied: raised,
        asOf: DateTime.utc(2027, 2, 10),
      );
      await _enter(tester, 'SIP amount', '25000');
      expect(_figures(tester)['Invested'], '₹85,000');
      await _tap(tester, _applyButton);
      expect(second.result!.schedule!.contributionAmount, 25000);
      expect(amounts(second.result!.schedule!), <double>[
        15000,
        15000,
        15000,
        20000,
        20000,
      ]);
    });

    testWidgets('can be listed again when the amount was a mistake', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openSip(
        tester,
        applied: started.copyWith(
          contributionAmount: 1500,
          sipLots: <SipLot>[
            for (final SipLot lot in paid) lot.withAmount(1500),
          ],
        ),
      );
      await _enter(tester, 'SIP amount', '15000');
      expect(_figures(tester)['Invested'], '₹4,500');
      await _tap(tester, find.text('Remove all'));
      await _tap(tester, addAll);
      expect(_figures(tester)['Invested'], '₹45,000');
      // The prices were known, so nothing had to be looked up again.
      await _tap(tester, _applyButton);
      expect(sheet.result!.schedule!.sipLots, paid);
    });

    testWidgets('is a total that grows with every installment after it', (
      WidgetTester tester,
    ) async {
      const HoldingSchedule corrected = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-04-05',
        contributionAmount: 15000,
        reconciledDate: '2026-10-20',
      );
      final _Sheet untouched = await openSip(
        tester,
        applied: corrected,
        units: 712.7,
      );
      expect(_pastBy(tester), 'Total units');
      // November and December added 50 units each.
      expect(_typed(tester, 'Total units held'), '812.7');
      expect(_value(tester), '₹243,810');
      await _pick(tester, 'Frequency', 'Quarterly');
      await _pickDate(tester, 'SIP start date', '03/01/2026');
      await _enter(tester, 'SIP amount', '20000');
      expect(_value(tester), '₹243,810');
      await _tap(tester, _applyButton);
      expect(untouched.result!.updatedUnitsText, isNull);
      final HoldingSchedule kept = untouched.result!.schedule!;
      expect(kept.reconciledDate, '2026-10-20');
      expect(
        kept.sipLots.map((SipLot lot) => (lot.date, lot.investedAmount)),
        <(String, double)>[('2026-11-05', 15000), ('2026-12-05', 15000)],
      );

      // Another total says it all, up to today.
      final _Sheet replaced = await openSip(
        tester,
        applied: kept,
        units: 712.7,
      );
      expect(_typed(tester, 'Total units held'), '812.7');
      await _enter(tester, 'Total units held', '800');
      expect(_value(tester), '₹240,000');
      await _tap(tester, _applyButton);
      expect(replaced.result!.updatedUnitsText, '800');
      expect(replaced.result!.schedule!.reconciledDate, '2026-12-09');
    });

    testWidgets('is a total that follows prices as they come in', (
      WidgetTester tester,
    ) async {
      final _PriceServer server = _PriceServer()..hold();
      final _Sheet sheet = await openSip(
        tester,
        applied: const HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-04-05',
          contributionAmount: 15000,
          reconciledDate: '2026-10-20',
        ),
        units: 412.35,
        repository: server.repository,
      );
      // Two installments of 50 units each, going by the latest price.
      expect(_typed(tester, 'Total units held'), '512.35');
      server.answer();
      await tester.pumpAndSettle();
      // They turn out to be 60 and 37.5 units, now worth 500 each.
      expect(_typed(tester, 'Total units held'), '509.85');
      expect(_value(tester), '₹254,925');

      // An empty field is not the same as one left alone.
      await _enter(tester, 'Total units held', '');
      expect(_canApply(tester), isFalse);
      await _enter(tester, 'Total units held', '509.85');
      await _tap(tester, _applyButton);
      expect(sheet.result!.updatedUnitsText, isNull);
      expect(sheet.result!.schedule!.reconciledDate, '2026-10-20');
    });

    testWidgets('is a total only if the user knows it', (
      WidgetTester tester,
    ) async {
      await openNew(tester);
      await _tap(tester, byInstallment);
      await _tap(tester, addAll);
      expect(_canApply(tester), isTrue);
      // The sum of the list is an estimate while prices are missing. Applied as
      // a total, it would stay wrong for good.
      await _tap(tester, byTotal);
      expect(_typed(tester, 'Total units held'), isEmpty);
      expect(_canApply(tester), isFalse);
      await _tap(tester, byInstallment);
      expect(_rows(tester), hasLength(3));
      expect(_canApply(tester), isTrue);
    });

    testWidgets('can go from a list to a total and back', (
      WidgetTester tester,
    ) async {
      // Counted twice by 1.9.0: the 185 units are what the SIP had bought.
      final _Sheet asTotal = await openSip(
        tester,
        applied: started.copyWith(sipLots: paid),
        units: 185,
      );
      expect(_value(tester), '₹111,000');
      await _tap(tester, byTotal);
      expect(_typed(tester, 'Total units held'), isEmpty);
      await _enter(tester, 'Total units held', '185');
      expect(_value(tester), '₹55,500');
      await _tap(tester, _applyButton);

      final _Sheet asList = await openSip(
        tester,
        applied: asTotal.result!.schedule,
        units: 185,
      );
      expect(_typed(tester, 'Total units held'), '185');
      await _tap(tester, byInstallment);
      expect(_rows(tester), hasLength(3));
      await _enter(tester, 'Existing units', '0');
      expect(_value(tester), '₹55,500');
      expect(_figures(tester)['Invested'], '₹45,000');
      await _tap(tester, _applyButton);
      expect(asList.result!.updatedUnitsText, '0');
      expect(asList.result!.schedule!.reconciledDate, isNull);
      expect(asList.result!.schedule!.sipLots, paid);
    });

    testWidgets('can be filled in from the start when a total becomes a list', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openSip(
        tester,
        applied: const HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-04-05',
          contributionAmount: 15000,
          reconciledDate: '2026-10-20',
        ),
        units: 350,
      );
      await _enter(tester, 'SIP amount', '20000');
      await _tap(tester, byInstallment);
      // All that is known is what came after the total.
      expect(_rows(tester), hasLength(2));
      expect(_typed(tester, 'Existing units'), isEmpty);
      expect(
        find.text(
          'Units from before the oldest listed installment. '
          'Use 0 if you had none.',
        ),
        findsOneWidget,
      );
      const String elsewhere =
          'The installment of Oct 5, 2026 is not on the list. If you paid it, '
          'add it or include its units in the existing units.';
      expect(missing(tester), elsewhere);
      await _enter(tester, 'Existing units', '350');
      expect(_value(tester), '₹135,000');
      expect(missing(tester), elsewhere);
      await _tap(tester, addOne);
      expect(_picked(tester, 'Date'), 'Oct 5, 2026');
      await _tap(tester, find.text('Cancel'));

      // Those 350 units were what the missing installments had bought.
      await _tap(tester, find.text('Add all 7 as scheduled'));
      expect(missing(tester), isNull);
      expect(find.textContaining('as scheduled'), findsNothing);
      expect(beforeSip, findsOneWidget);
      expect(_typed(tester, 'Existing units'), isEmpty);
      expect(_canApply(tester), isFalse);
      await _enter(tester, 'Existing units', '0');
      // Seven of 20,000, and the two of 15,000 that were there.
      expect(_figures(tester)['Invested'], '₹170,000');
      await _tap(tester, _applyButton);
      expect(sheet.result!.updatedUnitsText, '0');
      expect(sheet.result!.schedule!.sipLots, hasLength(9));
    });

    testWidgets(
      'has other units asked for again when it reaches further back',
      (WidgetTester tester) async {
        await openSip(
          tester,
          applied: started.copyWith(sipLots: paid),
          units: 20,
        );
        expect(_typed(tester, 'Existing units'), '20');
        await _tap(tester, _row('2026-10-05'));
        await _pickDate(tester, 'Date', '10/03/2026');
        await _tap(tester, save);
        expect(
          _typed(tester, 'Existing units'),
          '20',
          reason: 'the same installment on another day',
        );

        // An older one may have bought some of those 20 units.
        await _tap(tester, addOne);
        await _pickDate(tester, 'Date', '09/05/2026');
        await _tap(tester, save);
        expect(_typed(tester, 'Existing units'), isEmpty);
        expect(_canApply(tester), isFalse);
        await _tap(tester, _row('2026-09-05'));
        await _tap(tester, find.text('Remove'));
        expect(_typed(tester, 'Existing units'), '20');

        // It makes no difference that the list was empty in between.
        await _pickDate(tester, 'SIP start date', '04/05/2026');
        await _tap(tester, find.text('Remove all'));
        expect(_typed(tester, 'Existing units'), '20');
        await _tap(tester, find.text('Add all 9 as scheduled'));
        expect(_typed(tester, 'Existing units'), isEmpty);
        await _enter(tester, 'Existing units', '5');
        expect(_canApply(tester), isTrue);
      },
    );

    testWidgets('leaves out days that a wrong clock put on record', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openSip(
        tester,
        applied: started.copyWith(
          sipLots: <SipLot>[
            ...paid,
            const SipLot(
              date: '2027-01-05',
              investedAmount: 15000,
              executionPrice: 300,
              units: 50,
              isHistorical: false,
            ),
          ],
        ),
      );
      expect(_rows(tester), hasLength(3));
      await _enter(tester, 'SIP amount', '20000');
      await _tap(tester, _applyButton);
      expect(
        ScheduleCalculator.evaluateSip(
          existingUnits: 0,
          currentPrice: 300,
          schedule: sheet.result!.schedule!,
          asOf: DateTime.utc(2027, 1, 5),
        ).principalOrInvested,
        3 * 15000 + 20000,
      );
    });

    testWidgets('is folded up while it is long', (WidgetTester tester) async {
      await openSip(
        tester,
        applied: const HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-01-05',
          frequency: ScheduleFrequency.weekly,
          contributionAmount: 1000,
        ),
      );
      // The newest come first: Mondays, back from 7 December.
      expect(_rows(tester), hasLength(5));
      expect(_row('2026-12-07'), findsOneWidget);
      expect(_figures(tester)['Invested'], '₹49,000');
      await _tap(tester, find.text('Show all 49'));
      expect(find.text('Show all 49'), findsNothing);
      await tester.scrollUntilVisible(_row('2026-01-05'), 300);
      expect(_row('2026-01-05'), findsOneWidget);
    });
  });
  group('past prices', () {
    const HoldingSchedule sip = HoldingSchedule(
      type: ScheduleType.sip,
      startDate: '2026-10-05',
      contributionAmount: 15000,
    );
    final Finder loading = find.text('Getting past prices…');
    final Finder unavailable = find.text(
      'Past prices unavailable. Using the latest price for now.',
    );
    late _PriceServer server;
    setUp(() => server = _PriceServer());

    Future<_Sheet> openSip(
      WidgetTester tester, {
      HoldingSchedule? applied,
      double units = 0,
      double? price = 300,
    }) => _open(
      tester,
      type: AssetType.mutualFund,
      symbol: 'NIFTYBEES.NS',
      units: units,
      price: price,
      applied: applied,
      repository: server.repository,
    );
    Future<void> listAll(WidgetTester tester, int count) async {
      await _tap(tester, find.text('Each installment'));
      await _tap(tester, find.text('Add all $count as scheduled'));
    }

    testWidgets('load by themselves, and only once', (
      WidgetTester tester,
    ) async {
      final _Sheet sheet = await openSip(tester);
      await _enter(tester, 'SIP amount', '15000');
      await _pickDate(tester, 'SIP start date', '10/05/2026');
      server.hold();
      await listAll(tester, 3);
      await tester.pump(const Duration(seconds: 1));
      expect(server.requests, <String>['2026-10-05']);
      expect(loading, findsOneWidget);
      expect(_value(tester), '₹45,000');
      server.answer();
      await tester.pumpAndSettle();
      expect(loading, findsNothing);
      // 75, 60 and 37.5 units, now worth 500 each.
      expect(_value(tester), '₹86,250');

      // Another amount on a day already priced needs no request.
      await _tap(tester, _row('2026-11-05'));
      await _enter(tester, 'Amount', '30000');
      await _tap(tester, find.text('Save'));
      await tester.pump(const Duration(seconds: 1));
      expect(_value(tester), '₹116,250');
      expect(server.requests, hasLength(1));

      // An earlier day does.
      await _tap(tester, find.text('Add installment'));
      await _pickDate(tester, 'Date', '09/05/2026');
      await _enter(tester, 'Amount', '15000');
      await _tap(tester, find.text('Save'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(server.requests, <String>['2026-10-05', '2026-09-05']);
      expect(_value(tester), '₹191,250');

      await _tap(tester, _applyButton);
      final HoldingSchedule schedule = sheet.result!.schedule!;
      expect(schedule.sipLots.map((SipLot lot) => lot.units), <double>[
        150,
        75,
        120,
        37.5,
      ]);
      expect(schedule.sipLots.every((SipLot lot) => lot.isHistorical), isTrue);
      expect(sheet.result!.resolvedLatestPrice, 500);
      expect(sheet.result!.resolvedAssetName, 'Nifty 50 BeES');
    });

    testWidgets('that arrive late still serve what was listed since', (
      WidgetTester tester,
    ) async {
      server.hold();
      final _Sheet sheet = await openSip(tester);
      await _enter(tester, 'SIP amount', '15000');
      await _pickDate(tester, 'SIP start date', '10/05/2026');
      await listAll(tester, 3);
      await tester.pump(const Duration(milliseconds: 650));
      expect(loading, findsOneWidget);
      await _tap(tester, find.text('Add installment'));
      await _pickDate(tester, 'Date', '08/05/2026');
      await _tap(tester, find.text('Save'));
      await tester.pump(const Duration(seconds: 2));
      expect(server.requests, hasLength(1), reason: 'one at a time');

      // August needs prices that the running request did not ask for.
      server.answer();
      await tester.pumpAndSettle();
      expect(loading, findsNothing);
      expect(server.requests, <String>['2026-10-05', '2026-08-05']);
      await _tap(tester, _applyButton);
      expect(sheet.result!.schedule!.sipLots, hasLength(4));
      expect(
        sheet.result!.schedule!.sipLots.map((SipLot l) => l.investedAmount),
        everyElement(15000),
      );
    });

    testWidgets('that cannot load are replaced by the latest one', (
      WidgetTester tester,
    ) async {
      server.online = false;
      await openSip(tester, applied: sip);
      expect(unavailable, findsOneWidget);
      expect(
        tester.getBottomLeft(unavailable).dy,
        lessThan(tester.getTopLeft(_row('2026-12-05')).dy),
        reason: 'a long list must not hide it',
      );
      expect(_value(tester), '₹45,000');
      expect(_canApply(tester), isTrue);

      server.online = true;
      await _tap(tester, find.text('Retry'));
      expect(unavailable, findsNothing);
      expect(_value(tester), '₹86,250');

      server.online = false;
      final _Sheet offline = await openSip(tester, applied: sip);
      await _tap(tester, _applyButton);
      expect(offline.result!.schedule!.sipLots, const <SipLot>[
        SipLot.unpriced(date: '2026-10-05', investedAmount: 15000),
        SipLot.unpriced(date: '2026-11-05', investedAmount: 15000),
        SipLot.unpriced(date: '2026-12-05', investedAmount: 15000),
      ]);
    });

    testWidgets('are not looked up when none are needed', (
      WidgetTester tester,
    ) async {
      // A first installment today, and then units that include the past.
      final _Sheet sheet = await openSip(tester, units: 120);
      await _enter(tester, 'SIP amount', '15000');
      await tester.pump(const Duration(seconds: 1));
      await _pickDate(tester, 'SIP start date', '10/05/2026');
      expect(_pastBy(tester), 'Total units');
      await tester.pump(const Duration(seconds: 1));
      expect(server.requests, isEmpty);
      expect(unavailable, findsNothing);
      // The editor must not take its old price for a new one.
      await _tap(tester, _applyButton);
      expect(sheet.result!.resolvedLatestPrice, isNull);
    });

    testWidgets('hold up Apply for three seconds at most', (
      WidgetTester tester,
    ) async {
      server.hold();
      final _Sheet slow = await openSip(tester, applied: sip);
      await tester.tap(_applyButton);
      await tester.pump(const Duration(milliseconds: 2900));
      expect(
        find.descendant(
          of: _applyButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(slow.closed, isFalse);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(slow.closed, isTrue);
      await tester.pumpAndSettle();
      expect(
        slow.result!.schedule!.sipLots.map((SipLot lot) => lot.isPriced),
        <bool>[false, false, false],
      );
      server.answer();
      await tester.pump();

      server.hold();
      final _Sheet quick = await openSip(tester, applied: sip);
      await tester.tap(_applyButton);
      await tester.pump(const Duration(milliseconds: 500));
      server.answer();
      await tester.pumpAndSettle();
      expect(
        quick.result!.schedule!.sipLots.map((SipLot lot) => lot.isPriced),
        <bool>[true, true, true],
      );
    });
  });
  group('leaving', () {
    const HoldingSchedule deposit = HoldingSchedule(
      type: ScheduleType.fixedDeposit,
      startDate: '2024-06-09',
      annualRatePercent: 7.25,
      durationValue: 24,
    );
    final Finder question = find.text('Discard changes?');
    final Finder stop = find.byKey(
      const ValueKey<String>('stop-schedule-button'),
    );
    Future<void> systemBack(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    testWidgets('without a change just leaves', (WidgetTester tester) async {
      final _Sheet blank = await _open(tester, type: AssetType.bankDeposit);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(blank.closed, isTrue);
      expect(blank.result, isNull);

      // Prices that arrived by themselves are not the user's doing, and an
      // amount typed back to what it was is no change.
      final _PriceServer server = _PriceServer();
      const HoldingSchedule sip = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-10-05',
        contributionAmount: 15000,
      );
      final _Sheet priced = await _open(
        tester,
        type: AssetType.mutualFund,
        symbol: 'NIFTYBEES.NS',
        price: 300,
        applied: sip,
        repository: server.repository,
      );
      expect(server.requests, hasLength(1));
      expect(_value(tester), '₹86,250');
      await _enter(tester, 'SIP amount', '1500');
      await _enter(tester, 'SIP amount', '15000');
      await systemBack(tester);
      expect(question, findsNothing);
      expect(priced.closed, isTrue);
      expect(priced.result, isNull);
    });

    testWidgets('with changes asks first', (WidgetTester tester) async {
      final _Sheet sheet = await _open(tester, type: AssetType.bankDeposit);
      await _enter(tester, 'Interest (% p.a.)', '7');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(question, findsOneWidget);
      expect(find.text('This schedule has not been applied.'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(_typed(tester, 'Interest (% p.a.)'), '7');

      await systemBack(tester);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(sheet.closed, isTrue);
      expect(sheet.result, isNull);
    });

    testWidgets('while Apply waits for prices still applies', (
      WidgetTester tester,
    ) async {
      final _PriceServer server = _PriceServer()..hold();
      final _Sheet sheet = await _open(
        tester,
        type: AssetType.mutualFund,
        symbol: 'NIFTYBEES.NS',
        price: 300,
        applied: const HoldingSchedule(
          type: ScheduleType.sip,
          startDate: '2026-10-05',
          contributionAmount: 15000,
        ),
        repository: server.repository,
      );
      await tester.tap(_applyButton);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      expect(question, findsOneWidget);
      server.answer();
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      expect(
        sheet.result!.schedule!.sipLots.map((SipLot lot) => lot.isPriced),
        <bool>[true, true, true],
      );
    });

    testWidgets('by stopping the schedule keeps edits out of it', (
      WidgetTester tester,
    ) async {
      await _open(tester, type: AssetType.bankDeposit, amount: '500000');
      expect(stop, findsNothing);

      final _Sheet sheet = await _open(
        tester,
        type: AssetType.bankDeposit,
        amount: '500000',
        applied: deposit,
      );
      await _enter(tester, 'Deposit amount', '900000');
      expect(find.text('Stop schedule, keep today’s value'), findsOneWidget);
      await _tap(tester, stop);
      expect(question, findsNothing);
      expect(sheet.result!.stopped, isTrue);
    });
  });

  testWidgets('a matured deposit is renewed with what it paid out', (
    WidgetTester tester,
  ) async {
    const HoldingSchedule deposit = HoldingSchedule(
      type: ScheduleType.fixedDeposit,
      startDate: '2024-06-09',
      annualRatePercent: 7.25,
      durationValue: 24,
    );
    final _Sheet sheet = await _open(
      tester,
      type: AssetType.bankDeposit,
      amount: '500000',
      applied: deposit,
    );
    // What the bank prints for 24 months at 7.25%, compounded quarterly.
    expect(_figures(tester)['At maturity'], '₹577,270');
    await _tap(tester, find.text('Renew from Jun 9, 2026'));
    expect(_typed(tester, 'Deposit amount'), '577269.77');
    expect(_picked(tester, 'Deposit date'), 'Jun 9, 2026');
    expect(find.textContaining('Renew from'), findsNothing);

    await _tap(tester, _applyButton);
    expect(
      sheet.result!.schedule,
      const HoldingSchedule(
        type: ScheduleType.fixedDeposit,
        startDate: '2026-06-09',
        annualRatePercent: 7.25,
        durationValue: 24,
      ),
    );
    expect(sheet.result!.updatedAmountText, '577269.77');
  });
  group('the curve', () {
    testWidgets('names the two ends of what it shows', (
      WidgetTester tester,
    ) async {
      Future<List<String>> ends(
        AssetType? type,
        HoldingSchedule schedule, {
        double units = 0,
      }) async {
        await _open(
          tester,
          type: type,
          amount: '400000',
          price: 250,
          units: units,
          applied: schedule,
        );
        return _curveEnds(tester);
      }

      const HoldingSchedule deposit = HoldingSchedule(
        type: ScheduleType.fixedDeposit,
        startDate: '2026-03-09',
        annualRatePercent: 7.1,
        durationValue: 24,
      );
      expect(await ends(AssetType.bankDeposit, deposit), <String>[
        'Mar 9, 2026',
        'Mar 9, 2028',
      ]);
      expect(
        await ends(
          AssetType.bankDeposit,
          const HoldingSchedule(
            type: ScheduleType.fixedDeposit,
            startDate: '2026-03-09',
            annualRatePercent: 7.1,
          ),
        ),
        <String>['Mar 9, 2026', 'In 1 year'],
      );
      expect(
        await ends(
          null,
          const HoldingSchedule(
            type: ScheduleType.loanEmi,
            startDate: '2026-04-05',
            emiAmount: 18500,
            durationValue: 24,
          ),
        ),
        <String>['Apr 5, 2026', 'Apr 5, 2028'],
      );

      const HoldingSchedule sip = HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-08-05',
        contributionAmount: 15000,
      );
      expect(await ends(AssetType.stock, sip), <String>[
        'Aug 5, 2026',
        'Today',
      ]);
      // Only November and December are counted, so August is not on the curve.
      expect(
        await ends(
          AssetType.stock,
          sip.copyWith(reconciledDate: '2026-10-20'),
          units: 100,
        ),
        <String>['Nov 5, 2026', 'Today'],
      );
      // One installment makes no curve.
      expect(
        await ends(
          AssetType.stock,
          const HoldingSchedule(
            type: ScheduleType.sip,
            startDate: '2026-12-05',
            contributionAmount: 15000,
          ),
        ),
        isEmpty,
      );
    });

    testWidgets('runs in reading direction with today on its line', (
      WidgetTester tester,
    ) async {
      for (final (Locale locale, bool rightToLeft) in <(Locale, bool)>[
        (const Locale('en'), false),
        (const Locale('ar'), true),
      ]) {
        // The last installment lifts the value above the line between the two
        // due dates around it, so a marker at the value itself would be off.
        await _open(
          tester,
          type: AssetType.bankDeposit,
          amount: '15000',
          locale: locale,
          applied: const HoldingSchedule(
            type: ScheduleType.recurringDeposit,
            startDate: '2026-08-01',
            annualRatePercent: 6.8,
            durationValue: 8,
          ),
        );
        final ({List<Offset> line, Offset today}) curve = _drawnCurve(tester);
        expect(
          curve.line.first.dx > curve.line.last.dx,
          rightToLeft,
          reason: '$locale',
        );
        expect(curve.line.first.dy, greaterThan(curve.line.last.dy));
        expect(
          curve.line
              .map((Offset point) => (point - curve.today).distance)
              .reduce(math.min),
          lessThan(0.3),
          reason: '$locale',
        );
      }
    });
  });
  group('looks and access', () {
    /// The outlined part of a field, without the hint below it.
    Rect box(WidgetTester tester, String label) => tester.getRect(
      find
          .descendant(
            of: find.byWidgetPredicate(
              (Widget widget) =>
                  widget is LabeledTextField && widget.label == label ||
                  widget is PickerField && widget.label == label,
            ),
            matching: find.byWidgetPredicate(
              (Widget widget) => widget is InputDecorator || widget is InkWell,
            ),
          )
          .first,
    );

    testWidgets('fields side by side are level in every theme style', (
      WidgetTester tester,
    ) async {
      const List<List<(String, String)>> pairs = <List<(String, String)>>[
        <(String, String)>[
          ('Deposit amount', 'Deposit date'),
          ('Interest (% p.a.)', 'Duration (optional)'),
        ],
        <(String, String)>[
          ('Installment', 'Frequency'),
          ('First deposit date', 'Duration'),
          ('Interest (% p.a.)', 'Compounding'),
        ],
        <(String, String)>[
          ('SIP amount', 'Frequency'),
          ('SIP start date', 'Duration (optional)'),
        ],
        <(String, String)>[('Outstanding principal', 'As of')],
      ];
      for (final AppTheme theme in AppTheme.values) {
        for (final double textScale in <double>[1, 1.25]) {
          for (final (int i, (AssetType?, String, HoldingSchedule) filled)
              in _filledIn.indexed) {
            await _openFilledIn(
              tester,
              filled,
              size: const Size(360, 720),
              textScale: textScale,
              theme: theme,
            );
            for (final (String first, String second) in pairs[i]) {
              final Rect left = box(tester, first);
              final Rect right = box(tester, second);
              final String reason = '$first / $second, $theme, $textScale';
              expect(left.top, right.top, reason: reason);
              expect(left.height, right.height, reason: reason);
              expect(left.right, lessThan(right.left), reason: reason);
              for (final (String label, Rect box) in <(String, Rect)>[
                (first, left),
                (second, right),
              ]) {
                final Rect above = tester.getRect(find.text(label));
                expect(above.left, box.left, reason: reason);
                expect(above.bottom, lessThan(box.top), reason: reason);
              }
            }
          }
          expect(box(tester, 'Monthly EMI').top, box(tester, 'Time left').top);
        }
      }
    });

    testWidgets('value, Apply and any field fit above the keyboard', (
      WidgetTester tester,
    ) async {
      for (final double textScale in <double>[1, 1.5]) {
        for (final (AssetType?, String, HoldingSchedule) filled in _filledIn) {
          await _openFilledIn(
            tester,
            filled,
            size: const Size(360, 640),
            textScale: textScale,
          );
          tester.view.padding = const FakeViewPadding(top: 24);
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          await tester.pumpAndSettle();
          final String reason = '${filled.$3.type} at $textScale';
          final double top = tester.getRect(find.byType(AppBar)).bottom;
          final double bottom = tester
              .getRect(find.byType(HoldingEditorFooter))
              .top;
          final Rect value = tester.getRect(_valueText);
          final Rect apply = tester.getRect(_applyButton);
          expect(value.top, greaterThanOrEqualTo(bottom), reason: reason);
          expect(apply.top, greaterThanOrEqualTo(value.bottom), reason: reason);
          expect(apply.bottom, lessThanOrEqualTo(640 - 280), reason: reason);

          final int fields = tester.widgetList(find.byType(TextField)).length;
          for (int i = 0; i < fields; i++) {
            final Finder field = find.byType(TextField).at(i);
            await tester.showKeyboard(field);
            await tester.pumpAndSettle();
            await tester.ensureVisible(field);
            await tester.pumpAndSettle();
            final Rect box = tester.getRect(
              find.descendant(of: field, matching: find.byType(EditableText)),
            );
            expect(box.top, greaterThanOrEqualTo(top), reason: '$reason, $i');
            expect(
              box.bottom,
              lessThanOrEqualTo(bottom),
              reason: '$reason, $i',
            );
          }
          tester.view.viewInsets = FakeViewPadding.zero;
        }
      }
    });

    testWidgets('held sideways, what is typed and every field can be seen', (
      WidgetTester tester,
    ) async {
      for (final (AssetType?, String, HoldingSchedule) filled in _filledIn) {
        await _openFilledIn(tester, filled, size: const Size(792, 360));
        // Three navigation buttons take up the right side of the screen.
        tester.view.padding = const FakeViewPadding(top: 31, right: 44);
        await tester.pumpAndSettle();
        final int fields = tester.widgetList(find.byType(TextField)).length;
        for (int i = 0; i < fields; i++) {
          final String reason = '${filled.$3.type}, field $i';
          final Finder field = find.byType(TextField).at(i);
          await tester.ensureVisible(field);
          await tester.pumpAndSettle();
          expect(
            tester.getRect(field).right,
            lessThan(792 - 44),
            reason: reason,
          );

          await tester.tap(field);
          tester.view.viewInsets = const FakeViewPadding(bottom: 200);
          await tester.pumpAndSettle();
          final Finder input = find.descendant(
            of: field,
            matching: find.byType(EditableText),
          );
          final Rect box = tester.getRect(input);
          expect(input.hitTestable(), findsOne, reason: reason);
          expect(
            box.top,
            greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
            reason: reason,
          );
          expect(box.bottom, lessThanOrEqualTo(360 - 200), reason: reason);
          expect(_applyButton.hitTestable(), findsNothing, reason: reason);

          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
          expect(_applyButton.hitTestable(), findsOne, reason: reason);
        }
      }
    });

    testWidgets('held sideways, an amount can be typed into the dialog', (
      WidgetTester tester,
    ) async {
      await _openFilledIn(tester, _filledIn[2], size: const Size(792, 360));
      tester.view.padding = const FakeViewPadding(top: 31, right: 44);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        _row('2026-12-05'),
        50,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, _row('2026-12-05'));
      final Finder field = find.descendant(
        of: _field('Amount'),
        matching: find.byType(TextField),
      );
      for (final double keyboard in <double>[200, 0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        final String reason = 'keyboard of $keyboard';
        final Rect box = tester.getRect(field);
        final Rect visible = tester.getRect(
          find.ancestor(
            of: field,
            matching: find.byType(SingleChildScrollView),
          ),
        );
        expect(visible.bottom, lessThanOrEqualTo(360 - keyboard));
        expect(box.top, greaterThanOrEqualTo(visible.top), reason: reason);
        expect(box.bottom, lessThanOrEqualTo(visible.bottom), reason: reason);
      }

      // The buttons make room for it, but are still in reach.
      await _enter(tester, 'Amount', '20000');
      await _tap(tester, find.text('Save'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(_rows(tester).join(), contains('₹20,000'));
    });

    testWidgets('a message under the field being typed in is not covered', (
      WidgetTester tester,
    ) async {
      await _open(tester, amount: '1000000', size: _smallPhoneInTestFont);
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      for (final (String field, String text, String message)
          in <(String, String, String)>[
            ('Time left', '0', 'Enter a duration greater than 0'),
            ('Time left', '60', ''),
            (
              'Monthly EMI',
              '5000',
              'This EMI is too low to repay the loan in that time.',
            ),
          ]) {
        await _enter(tester, field, text);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        if (message.isEmpty) continue;
        expect(
          tester.getRect(find.text(message)).bottom,
          lessThanOrEqualTo(
            tester.getRect(find.byType(HoldingEditorFooter)).top,
          ),
          reason: message,
        );
      }
    });

    testWidgets('a long message is shown in full', (WidgetTester tester) async {
      const Locale german = Locale('de');
      await _open(
        tester,
        amount: '1000000',
        size: _smallPhoneInTestFont,
        locale: german,
        applied: const HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2026-06-05',
          emiAmount: 5000,
          durationValue: 60,
        ),
      );
      final RenderParagraph message = tester.renderObject<RenderParagraph>(
        find.text(
          const AppLocalizations(german)
              .text('This EMI is too low to repay the loan in that time.'),
        ),
      );
      expect(message.didExceedMaxLines, isFalse);
    });

    testWidgets('nothing overflows in long or right-to-left languages', (
      WidgetTester tester,
    ) async {
      for (final Locale locale in const <Locale>[Locale('de'), Locale('ar')]) {
        for (final double textScale in <double>[1, 1.5]) {
          for (final (AssetType?, String, HoldingSchedule) filled
              in _filledIn) {
            await _openFilledIn(
              tester,
              filled,
              size: const Size(360, 640),
              textScale: textScale,
              locale: locale,
              theme: AppTheme.liquidGlass,
              brightness: Brightness.dark,
            );
            if (filled.$3.type == ScheduleType.sip) {
              await tester.scrollUntilVisible(
                _row('2026-08-05'),
                100,
                scrollable: find.byType(Scrollable).first,
              );
              await _tap(tester, _row('2026-08-05'));
              expect(find.byType(AlertDialog), findsOneWidget);
            }
            expect(
              tester.takeException(),
              isNull,
              reason: '$locale ${filled.$3.type} at $textScale',
            );
          }
        }
      }
    });

    testWidgets('Next goes to the next number that is needed', (
      WidgetTester tester,
    ) async {
      bool focused(String label) => tester
          .widget<EditableText>(
            find.descendant(
              of: _field(label),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus;
      TextInputAction? action(String label) => tester
          .widget<TextField>(
            find.descendant(
              of: _field(label),
              matching: find.byType(TextField),
            ),
          )
          .textInputAction;

      await _open(tester, type: AssetType.bankDeposit);
      await _enter(tester, 'Deposit amount', '400000');
      expect(action('Deposit amount'), TextInputAction.next);
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(focused('Interest (% p.a.)'), isTrue);
      expect(action('Interest (% p.a.)'), TextInputAction.done);
      await _enter(tester, 'Interest (% p.a.)', '7.1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('choosing something puts the keyboard away', (
      WidgetTester tester,
    ) async {
      await _open(tester, type: AssetType.bankDeposit);
      expect(tester.testTextInput.isVisible, isFalse);
      for (final Future<void> Function() choose in <Future<void> Function()>[
        () => _pickDate(tester, 'Deposit date', '03/09/2026'),
        () => _pick(tester, 'Compounding', 'Monthly'),
        () async {
          await _tap(tester, find.text('months'));
          await _tap(tester, find.text('years').last);
        },
        () => _tap(tester, find.text('Recurring (RD)')),
      ]) {
        await tester.showKeyboard(find.byType(TextField).last);
        expect(tester.testTextInput.isVisible, isTrue);
        await choose();
        expect(tester.testTextInput.isVisible, isFalse);
      }
    });

    testWidgets('screen readers hear every label with its choice', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await _open(tester, type: AssetType.bankDeposit);
      expect(
        tester.getSemantics(find.text('Fixed deposit (FD)')),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(find.text('Recurring (RD)')),
        isSemantics(isSelected: false),
      );
      expect(
        tester.getSemantics(find.text('Quarterly')),
        isSemantics(
          label: 'Compounding\nQuarterly',
          isButton: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });
  });
  group('in the asset editor', () {
    late _PriceServer server;
    late _App app;
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'base_currency': 'INR',
      });
      final SettingsRepository settings = SettingsRepository(
        await SharedPreferences.getInstance(),
      );
      addTearDown(settings.dispose);
      server = _PriceServer();
      app = _App(settings, server.repository);
    });

    Future<void> openEditor(WidgetTester tester, {required int id}) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(411, 1400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        AppScope(
          container: app,
          child: MaterialApp(
            key: UniqueKey(),
            theme: buildTheme(brightness: Brightness.light),
            home: AssetEditScreen(portfolioId: 1, assetId: id),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openSchedule(WidgetTester tester) =>
        _tap(tester, find.byKey(const ValueKey<String>('schedule-entry-tile')));
    Future<void> save(WidgetTester tester) => _tap(
      tester,
      find.descendant(
        of: find.byType(HoldingEditorFooter),
        matching: find.byType(FilledButton),
      ),
    );

    // Two installments behind us, whatever day this runs.
    final DateTime now = DateTime.now();
    final String first = formatIsoDate(DateTime(now.year, now.month - 1, 1));
    final String second = formatIsoDate(DateTime(now.year, now.month, 1));
    String typedDate(String iso) {
      final DateTime date = parseIsoDate(iso)!;
      return '${date.month}/${date.day}/${date.year}';
    }

    AssetEntity fund({required double amount, List<SipLot>? lots}) =>
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'Index fund',
          currency: 'INR',
          symbol: 'NIFTYBEES.NS',
          quantity: 0,
          lastPrice: 300,
          schedule: HoldingSchedule(
            type: ScheduleType.sip,
            startDate: first,
            contributionAmount: amount,
            sipLots: lots ?? const <SipLot>[],
          ),
          createdAt: 0,
          updatedAt: 0,
        );

    testWidgets('a saved SIP keeps what was paid through every raise', (
      WidgetTester tester,
    ) async {
      server.online = false;
      server.assets.stored = fund(amount: 15000);
      for (final String raised in <String>['20000', '25000']) {
        await openEditor(tester, id: 1);
        await openSchedule(tester);
        await _enter(tester, 'SIP amount', raised);
        await _tap(tester, _applyButton);
        await save(tester);
        final HoldingSchedule stored = server.assets.stored!.schedule!;
        expect(stored.contributionAmount, double.parse(raised));
        expect(
          stored.sipLots.map((SipLot lot) => (lot.date, lot.investedAmount)),
          <(String, double)>[(first, 15000), (second, 15000)],
        );
      }
    });

    testWidgets('the units asked for in the sheet replace the ones there', (
      WidgetTester tester,
    ) async {
      server.online = false;
      server.assets.stored = AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.mutualFund,
        name: 'Index fund',
        currency: 'INR',
        symbol: 'NIFTYBEES.NS',
        quantity: 100,
        lastPrice: 300,
        createdAt: 0,
        updatedAt: 0,
      );
      await openEditor(tester, id: 1);
      await openSchedule(tester);
      await _enter(tester, 'SIP amount', '15000');
      await _pickDate(tester, 'SIP start date', typedDate(first));
      await _enter(tester, 'Total units held', '140');
      await _tap(tester, _applyButton);
      expect(_typed(tester, 'Existing units'), '140');
      expect(_value(tester), '₹42,000');

      // On second thoughts, 40 of them and two installments of 50 units each.
      await openSchedule(tester);
      expect(_typed(tester, 'Total units held'), '140');
      await _tap(tester, find.text('Each installment'));
      await _tap(tester, find.text('Add all 2 as scheduled'));
      await _enter(tester, 'Existing units', '40');
      await _tap(tester, _applyButton);
      expect(_typed(tester, 'Existing units'), '40');
      expect(server.assets.stored!.schedule, isNull);
      await save(tester);
      expect(server.assets.stored!.quantity, 40);
      expect(server.assets.stored!.schedule!.sipLots, hasLength(2));
      expect(server.assets.stored!.value, 42000);
    });

    testWidgets('a SIP added after stopping one is a new one', (
      WidgetTester tester,
    ) async {
      server.online = false;
      Future<void> chooseType(String type) async {
        await _tap(tester, find.byType(DropdownSelector<AssetType>));
        await _tap(tester, find.widgetWithText(ListTile, type));
      }

      for (final (String how, Future<void> Function() stop)
          in <(String, Future<void> Function())>[
            (
              'the button',
              () async {
                await openSchedule(tester);
                await _tap(
                  tester,
                  find.text('Stop schedule, keep today’s value'),
                );
              },
            ),
            (
              'a type without SIPs',
              () async {
                await chooseType('Cash');
                await chooseType('Mutual fund / ETF');
              },
            ),
          ]) {
        server.assets.stored = fund(amount: 15000);
        await openEditor(tester, id: 1);
        await stop();
        await openSchedule(tester);
        await _enter(tester, 'SIP amount', '10000');
        await _tap(tester, _applyButton);

        await openSchedule(tester);
        await _pickDate(tester, 'SIP start date', typedDate(first));
        // The two installments of 50 units are nothing but units now.
        expect(_pastBy(tester), 'Total units', reason: how);
        expect(_typed(tester, 'Total units held'), '100', reason: how);
        await _tap(tester, find.text('Each installment'));
        expect(_rows(tester), isEmpty, reason: how);
        expect(_typed(tester, 'Existing units'), isEmpty, reason: how);
      }
    });

    testWidgets('the amount asked for in the sheet replaces the one there', (
      WidgetTester tester,
    ) async {
      server.assets.stored = const AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.bankDeposit,
        name: 'Holiday deposit',
        currency: 'INR',
        manualValue: 500000,
        createdAt: 0,
        updatedAt: 0,
      );
      await openEditor(tester, id: 1);
      final Finder amount = find.byWidgetPredicate(
        (Widget widget) => widget is LabeledTextField && widget.prominent,
      );
      await tester.showKeyboard(amount);
      await openSchedule(tester);
      await _tap(tester, find.text('Recurring (RD)'));
      await _enter(tester, 'Installment', '15000');
      await _enter(tester, 'Duration', '24');
      await _enter(tester, 'Interest (% p.a.)', '6.8');
      await _tap(tester, _applyButton);
      expect(tester.widget<LabeledTextField>(amount).controller.text, '15000');
      expect(tester.testTextInput.isVisible, isFalse);
      await save(tester);
      expect(server.assets.stored!.manualValue, 15000);
      expect(
        server.assets.stored!.schedule!.type,
        ScheduleType.recurringDeposit,
      );
    });
  });
}
