import 'package:flutter/foundation.dart'
    show FlutterMemoryAllocations, ObjectCreated, ObjectDisposed, ObjectEvent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:okanzo/data/local/entity/portfolio_snapshot_entity.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/domain/model/net_worth_trend.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/main.dart';
import 'package:okanzo/ui/components/donut_chart.dart';
import 'package:okanzo/ui/components/net_worth_trend_card.dart';
import 'package:okanzo/ui/home/holding_group_list.dart';
import 'package:okanzo/ui/lock/lock_screen.dart';
import 'package:okanzo/ui/theme/motion.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/app_lock_coordinator.dart';
import 'package:okanzo/util/biometric_authenticator.dart';

import 'helpers/fake_biometric_authenticator.dart';

Widget _wrap(Widget child, {TextDirection textDirection = TextDirection.ltr}) {
  return MaterialApp(
    localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
      AppLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    theme: buildTheme(brightness: Brightness.light),
    home: Directionality(
      textDirection: textDirection,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets(
    'DirectionalAxisTransition slides along reading axis in LTR and RTL, and skips travel when reducedMotion is true',
    (WidgetTester tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      for (final bool reduced in <bool>[false, true]) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        for (final TextDirection dir in <TextDirection>[
          TextDirection.ltr,
          TextDirection.rtl,
        ]) {
          int index = 0;
          late StateSetter setOuterState;
          await tester.pumpWidget(
            _wrap(
              StatefulBuilder(
                key: ValueKey<String>('axis-$reduced-$dir'),
                builder: (BuildContext context, StateSetter setState) {
                  setOuterState = setState;
                  return Center(
                    child: DirectionalAxisTransition(
                      index: index,
                      child: const SizedBox(
                        key: ValueKey<String>('axis-box'),
                        width: 120,
                        height: 40,
                      ),
                    ),
                  );
                },
              ),
              textDirection: dir,
            ),
          );
          await tester.pumpAndSettle();
          final Finder box = find.byKey(const ValueKey<String>('axis-box'));
          final Offset settled = tester.getTopLeft(box);

          setOuterState(() => index = 1);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          final Offset midForward = tester.getTopLeft(box);

          if (reduced) {
            expect(midForward.dx, closeTo(settled.dx, 0.01));
            expect(midForward.dy, closeTo(settled.dy, 0.01));
          } else {
            if (dir == TextDirection.ltr) {
              expect(midForward.dx, greaterThan(settled.dx + 0.5));
            } else {
              expect(midForward.dx, lessThan(settled.dx - 0.5));
            }
            expect(midForward.dy, greaterThan(settled.dy + 0.3));
          }
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(box), settled);
        }
      }
    },
  );

  testWidgets(
    'BalanceVeilSwitch animates numeric changes and reveals, but snaps immediately when privacy masking turns on',
    (WidgetTester tester) async {
      String label = '\$1,000';
      bool masked = false;
      late StateSetter setOuterState;

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              setOuterState = setState;
              return BalanceVeilSwitch(
                valueKey: label,
                masked: masked,
                child: Text(label, key: const ValueKey<String>('val')),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      double fadeOpacity() => tester
          .widget<FadeTransition>(
            find.descendant(
              of: find.byType(BalanceVeilSwitch),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value;

      // Numeric change animates smoothly.
      setOuterState(() => label = '\$1,250');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(fadeOpacity(), allOf(greaterThan(0), lessThan(1)));

      // Turning privacy masking ON mid-fade snaps immediately to opacity 1.
      setOuterState(() {
        masked = true;
        label = '\$ ••••';
      });
      await tester.pump();
      expect(fadeOpacity(), 1.0);

      // Turning privacy masking OFF animates a calm reveal.
      setOuterState(() {
        masked = false;
        label = '\$1,250';
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(fadeOpacity(), allOf(greaterThan(0), lessThan(1)));
      await tester.pumpAndSettle();
      expect(fadeOpacity(), 1.0);
    },
  );

  testWidgets(
    'NetWorthTrendCard range bar slides thumb across ranges and respects reducedMotion',
    (WidgetTester tester) async {
      final List<PortfolioSnapshotEntity> raw = <PortfolioSnapshotEntity>[
        for (int i = 0; i < 6; i++)
          PortfolioSnapshotEntity(
            portfolioId: 1,
            snapshotDate: '2026-${(6 + i).toString().padLeft(2, '0')}-01',
            netWorth: 10000 + i * 1200,
            totalAssets: 14000 + i * 1200,
            totalLiabilities: 4000,
            baseCurrency: 'USD',
            updatedAt: 0,
          ),
      ];
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      for (final bool reduced in <bool>[false, true]) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        TrendRange range = TrendRange.threeMonths;
        late StateSetter setOuterState;
        await tester.pumpWidget(
          _wrap(
            StatefulBuilder(
              key: ValueKey<bool>(reduced),
              builder: (BuildContext context, StateSetter setState) {
                setOuterState = setState;
                final TrendSeries series = buildTrendSeries(
                  snapshots: raw,
                  range: range,
                  displayCurrency: 'USD',
                  converter: const CurrencyConverter.empty(),
                );
                return SingleChildScrollView(
                  child: NetWorthTrendCard(
                    series: series,
                    hideBalances: false,
                    simpleNetWorth: false,
                    showBreakdownSeries: false,
                    now: DateTime(2026, 12, 1),
                    onRangeChanged: (TrendRange next) =>
                        setOuterState(() => range = next),
                    onToggleBreakdownSeries: () {},
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final Finder thumb = find.byKey(
          const ValueKey<String>('trend-range-thumb'),
        );
        final double startLeft = tester.getRect(thumb).left;

        await tester.tap(find.byKey(const ValueKey<String>('trend-range-All')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final double midLeft = tester.getRect(thumb).left;
        await tester.pumpAndSettle();
        final double endLeft = tester.getRect(thumb).left;

        expect(endLeft, greaterThan(startLeft + 40));
        if (reduced) {
          expect(midLeft, closeTo(endLeft, 1.0));
        } else {
          expect(
            midLeft,
            allOf(greaterThan(startLeft + 4), lessThan(endLeft - 4)),
          );
        }
      }
    },
  );

  testWidgets(
    'DonutChart blooms and settles selection smoothly with zero idle tickers',
    (WidgetTester tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      for (final bool reduced in <bool>[false, true]) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        int? selected;
        late StateSetter setOuterState;
        await tester.pumpWidget(
          _wrap(
            StatefulBuilder(
              key: ValueKey<bool>(reduced),
              builder: (BuildContext context, StateSetter setState) {
                setOuterState = setState;
                return Center(
                  child: DonutChart(
                    slices: const <PieSlice>[
                      PieSlice('Stock', 70, Color(0xFF355D46)),
                      PieSlice('Cash', 30, Color(0xFF546C76)),
                    ],
                    selectedIndex: selected,
                    onSelect: (int? next) =>
                        setOuterState(() => selected = next),
                    child: const Text('Total'),
                  ),
                );
              },
            ),
          ),
        );

        dynamic painter() => tester
            .widget<CustomPaint>(
              find.descendant(
                of: find.byType(DonutChart),
                matching: find.byType(CustomPaint),
              ),
            )
            .painter;

        await tester.pump(const Duration(milliseconds: 80));
        if (reduced) {
          expect(painter().sweepProgress as double, 1.0);
          expect(tester.binding.hasScheduledFrame, isFalse);
        } else {
          expect(
            painter().sweepProgress as double,
            allOf(greaterThan(0.0), lessThan(1.0)),
          );
          expect(tester.binding.hasScheduledFrame, isTrue);
        }
        await tester.pumpAndSettle();
        expect(painter().sweepProgress as double, 1.0);
        expect(tester.binding.hasScheduledFrame, isFalse);

        setOuterState(() => selected = 0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        if (reduced) {
          expect(painter().selectionT as double, 1.0);
        } else {
          expect(
            painter().selectionT as double,
            allOf(greaterThan(0.0), lessThan(1.0)),
          );
          expect(tester.binding.hasScheduledFrame, isTrue);
        }
        await tester.pumpAndSettle();
        expect(painter().selectionT as double, 1.0);
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(find.text('Total'), findsOneWidget);
      }
    },
  );

  testWidgets(
    'AppLockGate preserves LockScreen state while parting on unlock, replays shake on identical failures, and locks immediately',
    (WidgetTester tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      final FakeBiometricAuthenticator auth = FakeBiometricAuthenticator()
        ..result = BiometricResult.failed;
      final AppLockCoordinator coordinator = AppLockCoordinator(
        authenticator: auth,
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildTheme(brightness: Brightness.light),
          home: AppLockGate(
            appLockEnabled: true,
            coordinator: coordinator,
            child: const Scaffold(body: Text('Unlocked home')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LockScreen), findsOneWidget);
      expect(find.text('Authentication failed'), findsOneWidget);

      // A repeated identical failure must replay the vault shake.
      await tester.tap(find.text('Unlock'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pumpAndSettle();

      // Unlocking must preserve LockScreen State (no entry opacity dip) while
      // the gate's FadeTransition parts smoothly over the revealed shell.
      final State stateBefore = tester.state(find.byType(LockScreen));
      coordinator.markUnlocked();
      await tester.pump();
      final State stateAfter = tester.state(find.byType(LockScreen));
      expect(identical(stateBefore, stateAfter), isTrue);
      final Opacity lockContentOpacity = tester.widget<Opacity>(
        find.descendant(
          of: find.byType(LockScreen),
          matching: find.byType(Opacity),
        ),
      );
      expect(lockContentOpacity.opacity, 1.0);

      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('Unlocked home'), findsOneWidget);
      final FadeTransition gateFade = tester.widget<FadeTransition>(
        find.descendant(
          of: find.byType(AppLockGate),
          matching: find.ancestor(
            of: find.byType(LockScreen),
            matching: find.byType(FadeTransition),
          ),
        ),
      );
      expect(gateFade.opacity.value, allOf(greaterThan(0.0), lessThan(1.0)));

      await tester.pumpAndSettle();
      expect(find.byType(LockScreen), findsNothing);

      // Re-locking must conceal the shell immediately on the very next frame.
      coordinator.lock();
      await tester.pump();
      expect(find.byType(LockScreen), findsOneWidget);
    },
  );

  testWidgets(
    'MotionStaggerItem allocates zero leaked CurvedAnimations across repeated parent rebuilds',
    (WidgetTester tester) async {
      int tick = 0;
      late StateSetter setOuterState;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              setOuterState = setState;
              return MotionStaggerItem(index: 1, child: Text('Row $tick'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      int created = 0;
      int disposed = 0;
      void listener(ObjectEvent event) {
        if (event is ObjectCreated && event.object is CurvedAnimation) {
          created++;
        } else if (event is ObjectDisposed && event.object is CurvedAnimation) {
          disposed++;
        }
      }

      FlutterMemoryAllocations.instance.addListener(listener);
      addTearDown(
        () => FlutterMemoryAllocations.instance.removeListener(listener),
      );

      for (int i = 1; i <= 50; i++) {
        setOuterState(() => tick = i);
        await tester.pump();
      }
      expect(created, 0);
      expect(created - disposed, 0);
    },
  );

  testWidgets(
    'HoldingGroupList keys MotionStaggerItem by stable id so newly inserted rows animate themselves',
    (WidgetTester tester) async {
      List<({int id, String name})> rows = <({int id, String name})>[
        (id: 2, name: 'Existing'),
      ];
      late StateSetter setOuterState;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              setOuterState = setState;
              return HoldingGroupList<({int id, String name})>(
                items: rows,
                keyOf: (item) => item.id,
                name: (item) => item.name,
                value: (_) => 100,
                priced: (_) => true,
                sort: HoldingSort.custom,
                onSort: (_) {},
                onReordered: (_) async {},
                itemBuilder: (item) => Text(item.name),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final State existingState = tester.state(
        find.byKey(const ValueKey<Object>(2)),
      );

      setOuterState(() {
        rows = <({int id, String name})>[
          (id: 1, name: 'Inserted First'),
          (id: 2, name: 'Existing'),
        ];
      });
      await tester.pump();
      expect(
        identical(
          existingState,
          tester.state(find.byKey(const ValueKey<Object>(2))),
        ),
        isTrue,
      );
      expect(find.byKey(const ValueKey<Object>(1)), findsOneWidget);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'NetWorthTrendCard value-only updates do not replay curve draw animation',
    (WidgetTester tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: false);
      double latestValue = 16000;
      late StateSetter setOuterState;

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              setOuterState = setState;
              final List<PortfolioSnapshotEntity> raw =
                  <PortfolioSnapshotEntity>[
                    PortfolioSnapshotEntity(
                      portfolioId: 1,
                      snapshotDate: '2026-10-01',
                      netWorth: 12000,
                      totalAssets: 16000,
                      totalLiabilities: 4000,
                      baseCurrency: 'USD',
                      updatedAt: 0,
                    ),
                    PortfolioSnapshotEntity(
                      portfolioId: 1,
                      snapshotDate: '2026-11-01',
                      netWorth: latestValue,
                      totalAssets: latestValue + 4000,
                      totalLiabilities: 4000,
                      baseCurrency: 'USD',
                      updatedAt: 0,
                    ),
                  ];
              final TrendSeries series = buildTrendSeries(
                snapshots: raw,
                range: TrendRange.threeMonths,
                displayCurrency: 'USD',
                converter: const CurrencyConverter.empty(),
              );
              return SingleChildScrollView(
                child: NetWorthTrendCard(
                  series: series,
                  portfolioId: 1,
                  hideBalances: false,
                  simpleNetWorth: false,
                  showBreakdownSeries: false,
                  now: DateTime(2026, 12, 1),
                  onRangeChanged: (_) {},
                  onToggleBreakdownSeries: () {},
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Routine quote update changes today's value only -> repaints statically.
      setOuterState(() => latestValue = 17500);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets(
    'MotionDialogEntrance scales and fades in normally, and renders immediately under reducedMotion',
    (WidgetTester tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      for (final bool reduced in <bool>[false, true]) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        await tester.pumpWidget(
          _wrap(
            MotionDialogEntrance(
              key: ValueKey<bool>(reduced),
              child: const AlertDialog(title: Text('Saved')),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 40));
        final Finder fade = find.descendant(
          of: find.byType(MotionDialogEntrance),
          matching: find.byType(FadeTransition),
        );
        if (reduced) {
          expect(fade, findsNothing);
        } else {
          final double opacity = tester
              .widget<FadeTransition>(fade)
              .opacity
              .value;
          expect(opacity, allOf(greaterThan(0.4), lessThan(1.0)));
        }
        await tester.pumpAndSettle();
        expect(find.text('Saved'), findsOneWidget);
      }
    },
  );
}
