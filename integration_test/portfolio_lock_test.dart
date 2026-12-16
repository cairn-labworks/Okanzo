import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/ui/portfolio/portfolio_screen.dart';
import 'package:okanzo/ui/theme/theme.dart';

import 'canvas_holding_test.dart' show tap;
import 'helpers/device_test_cleanup.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'portfolio lock toggles with one click, blocks deletion, and preserves edits on Android',
    (WidgetTester tester) async {
      final AppContainer container = await AppContainer.create();
      final settings = container.settingsRepository;
      final String tag = 'LockTest ${DateTime.now().millisecondsSinceEpoch}';
      final int firstId = await container.portfolioRepository.create(
        '$tag Main',
      );
      final int targetId = await container.portfolioRepository.create(
        '$tag Vault',
      );
      final int? previousSelection = settings.current.selectedPortfolioId;
      final bool wasHidden = settings.current.hideBalances;
      final String currency = settings.current.baseCurrency;

      Future<void> waitFor(Finder finder, {bool present = true}) async {
        for (int attempt = 0; attempt < 100; attempt++) {
          if (finder.evaluate().isNotEmpty == present) return;
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, present ? findsWidgets : findsNothing);
      }

      Finder cardFor(String name) =>
          find.ancestor(of: find.text(name), matching: find.byType(Card));

      try {
        await settings.setHideBalances(false);
        await settings.setSelectedPortfolioId(firstId);

        await tester.pumpWidget(
          AppScope(
            container: container,
            child: MaterialApp(
              theme: buildTheme(brightness: Brightness.light),
              home: const PortfolioScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await waitFor(find.text('$tag Vault'));

        // Initially unlocked: no lock icon on the Vault card.
        expect(
          find.descendant(
            of: cardFor('$tag Vault'),
            matching: find.byIcon(Icons.lock_outline),
          ),
          findsNothing,
        );

        // Lock with one click from portfolio options (no password/PIN dialog).
        await tap(
          tester,
          find.descendant(
            of: cardFor('$tag Vault'),
            matching: find.byTooltip('More'),
          ),
        );
        await waitFor(find.text('Lock'));
        await tap(tester, find.text('Lock'));

        await waitFor(
          find.descendant(
            of: cardFor('$tag Vault'),
            matching: find.byIcon(Icons.lock_outline),
          ),
        );
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          (await container.portfolioRepository.getById(targetId))?.isLocked,
          isTrue,
        );

        // Repository refuses deletion while locked.
        expect(await container.portfolioRepository.delete(targetId), isFalse);
        expect(
          await container.portfolioRepository.getById(targetId),
          isNotNull,
        );

        // Editing holdings inside the locked portfolio still succeeds.
        final int assetId = await container.assetRepository.save(
          AssetEntity(
            portfolioId: targetId,
            type: AssetType.cash,
            name: 'Locked portfolio cash',
            manualValue: 5000,
            currency: currency,
            createdAt: 0,
            updatedAt: 0,
          ),
        );
        expect(await container.assetRepository.getById(assetId), isNotNull);

        // Options menu shows Unlock and disables Delete.
        await tap(
          tester,
          find.descendant(
            of: cardFor('$tag Vault'),
            matching: find.byTooltip('More'),
          ),
        );
        await waitFor(find.text('Unlock'));
        final PopupMenuItem<String> deleteItem = tester.widget(
          find.ancestor(
            of: find.text('Delete'),
            matching: find.byType(PopupMenuItem<String>),
          ),
        );
        expect(deleteItem.enabled, isFalse);

        // Unlock with one click removes the lock icon and re-enables Delete.
        await tap(tester, find.text('Unlock'));
        await waitFor(
          find.descendant(
            of: cardFor('$tag Vault'),
            matching: find.byIcon(Icons.lock_outline),
          ),
          present: false,
        );
        final PortfolioEntity? unlocked = await container.portfolioRepository
            .getById(targetId);
        expect(unlocked?.isLocked, isFalse);
      } finally {
        await runDeviceTestCleanup(<DeviceTestCleanupStep>[
          (
            'unmount screen',
            () async {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pumpAndSettle();
            },
          ),
          (
            'restore preferences',
            () async {
              await settings.setHideBalances(wasHidden);
              await settings.setSelectedPortfolioId(previousSelection);
            },
          ),
          (
            'delete temporary portfolios',
            () async {
              final PortfolioEntity? target = await container
                  .portfolioRepository
                  .getById(targetId);
              if (target != null) {
                if (target.isLocked) {
                  await container.portfolioRepository.setLocked(
                    targetId,
                    false,
                  );
                }
                expect(
                  await container.portfolioRepository.delete(targetId),
                  isTrue,
                );
              }
              expect(
                await container.portfolioRepository.delete(firstId),
                isTrue,
              );
            },
          ),
          ('close database', container.database.close),
        ]);
      }
    },
  );
}
