import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:okanzo/data/backup/backup_repository.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/remote/stock/stock_price_service.dart';
import 'package:okanzo/data/remote/stock/stock_search_service.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/fx_repository.dart';
import 'package:okanzo/data/repository/liability_repository.dart';
import 'package:okanzo/data/repository/portfolio_repository.dart';
import 'package:okanzo/data/repository/portfolio_snapshot_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/app_language.dart';
import 'package:okanzo/domain/model/app_theme.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/precious_metal.dart';
import 'package:okanzo/ui/asset/asset_edit_view_model.dart';
import 'package:okanzo/domain/model/release_notes.dart';
import 'package:okanzo/domain/model/stock_exchange.dart';
import 'package:okanzo/domain/model/theme_mode.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/main.dart' as app;
import 'package:okanzo/ui/asset/asset_edit_screen.dart';
import 'package:okanzo/ui/asset/stock_exchange_field.dart';
import 'package:okanzo/ui/components/donut_chart.dart';
import 'package:okanzo/ui/asset/stock_search_field.dart';
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/components/holding_editor_chrome.dart';
import 'package:okanzo/ui/components/holding_create_screen.dart';
import 'package:okanzo/ui/components/holding_saved_summary_screen.dart';
import 'package:okanzo/ui/components/okanzo_brand.dart';
import 'package:okanzo/ui/components/drag_reorder_column.dart';
import 'package:okanzo/ui/components/type_icons.dart';
import 'package:okanzo/ui/components/ui_components.dart';
import 'package:okanzo/ui/components/whats_new_dialog.dart';
import 'package:okanzo/ui/home/home_screen.dart';
import 'package:okanzo/ui/home/category_groups.dart';
import 'package:okanzo/ui/home/holding_group_list.dart';
import 'package:okanzo/ui/home/add_holding_button.dart';
import 'package:okanzo/ui/home/net_worth_card.dart';
import 'package:okanzo/ui/liability/liability_edit_screen.dart';
import 'package:okanzo/ui/lock/lock_screen.dart';
import 'package:okanzo/ui/navigation/app_shell.dart';
import 'package:okanzo/ui/portfolio/portfolio_screen.dart';
import 'package:okanzo/ui/settings/settings_screen.dart';
import 'package:okanzo/ui/settings/settings_view_model.dart';
import 'package:okanzo/ui/statistics/statistics_screen.dart';
import 'package:okanzo/ui/theme/app_material.dart';
import 'package:okanzo/ui/theme/app_style.dart';
import 'package:okanzo/ui/theme/colors.dart';
import 'package:okanzo/ui/theme/theme.dart';
import 'package:okanzo/util/result.dart';
import 'package:okanzo/util/currency_util.dart';
import 'package:okanzo/util/screenshot_protection.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:okanzo/util/app_lock_coordinator.dart';
import 'package:okanzo/util/backup_file_picker.dart';
import 'package:okanzo/util/biometric_authenticator.dart';

import 'helpers/fake_biometric_authenticator.dart';
import 'helpers/fake_snapshot_repository.dart';

class _Assets extends Fake implements AssetRepository {
  AssetEntity? existing;
  AssetEntity? saved;
  int? deleted;
  List<int>? lastOrder;
  List<AssetEntity> items = const <AssetEntity>[];
  int quoteFetches = 0;
  int portfolioRefreshes = 0;
  PriceRefreshResult refreshResult = const PriceRefreshResult(
    total: 2,
    updated: 2,
    failed: 0,
  );
  Future<PriceRefreshResult>? pendingPortfolioRefresh;
  Future<Result<StockQuote>>? pendingQuote;
  Future<Result<double>>? pendingMetalPrice;

  @override
  Future<PriceRefreshResult> refreshAllPrices(int portfolioId) async {
    portfolioRefreshes++;
    return pendingPortfolioRefresh == null
        ? refreshResult
        : await pendingPortfolioRefresh!;
  }

  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<AssetEntity>>.value(items);

  @override
  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async => items;

  @override
  Future<AssetEntity?> getById(int id) async => existing;

  @override
  Future<int> save(AssetEntity asset) async {
    saved = asset;
    return asset.id == 0 ? 1 : asset.id;
  }

  @override
  Future<void> delete(int id) async => deleted = id;

  @override
  Future<void> updateOrder(List<int> ids) async =>
      lastOrder = List<int>.of(ids);

  @override
  Future<Result<StockQuote>> fetchQuote(
    String symbol, {
    required String currency,
    bool isCrypto = false,
  }) async {
    quoteFetches++;
    return pendingQuote == null
        ? Result<StockQuote>.offline()
        : await pendingQuote!;
  }

  @override
  Future<Result<double>> fetchMetalPrice(
    PreciousMetal metal,
    String purity, {
    required String currency,
  }) async =>
      await (pendingMetalPrice ?? Future.value(Result<double>.offline()));

  @override
  Future<Result<SipPriceResolution>> resolveSipSchedule({
    required String symbol,
    required String currency,
    required HoldingSchedule schedule,
    bool isCrypto = false,
    double? fallbackPrice,
    DateTime? asOf,
    HistoricalPriceSeries? prefetchedHistory,
  }) async => Result<SipPriceResolution>.offline();
}

class _Liabilities extends Fake implements LiabilityRepository {
  LiabilityEntity? existing;
  LiabilityEntity? saved;
  int? deleted;
  List<int>? lastOrder;
  List<LiabilityEntity> items = const <LiabilityEntity>[];

  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream<List<LiabilityEntity>>.value(items);

  @override
  Future<List<LiabilityEntity>> getForPortfolio(int portfolioId) async => items;

  @override
  Future<LiabilityEntity?> getById(int id) async => existing;

  @override
  Future<int> save(LiabilityEntity liability) async {
    saved = liability;
    return liability.id == 0 ? 1 : liability.id;
  }

  @override
  Future<void> delete(int id) async => deleted = id;

  @override
  Future<void> updateOrder(List<int> ids) async =>
      lastOrder = List<int>.of(ids);
}

class _Portfolios extends Fake implements PortfolioRepository {
  List<PortfolioEntity> items = const <PortfolioEntity>[
    PortfolioEntity(
      id: 1,
      name: 'Personal',
      isDefault: true,
      createdAt: 0,
      updatedAt: 0,
    ),
  ];

  @override
  Future<int> ensureDefaultPortfolio([
    String defaultName = 'My Portfolio',
  ]) async => 1;

  @override
  Stream<List<PortfolioEntity>> observeAll() =>
      Stream<List<PortfolioEntity>>.value(items);
}

class _Rates extends Fake implements FxRepository {
  int refreshes = 0;
  CurrencyConverter rates = const CurrencyConverter.empty();

  @override
  Stream<CurrencyConverter> get converter =>
      Stream<CurrencyConverter>.value(rates);

  @override
  Future<Result<void>> ensureFreshRates([int maxAgeMillis = 0]) async =>
      Result<void>.success(null);

  @override
  Future<int?> latestTimestamp() async => null;

  @override
  Future<Result<void>> refreshRates() async {
    refreshes++;
    return Result<void>.success(null);
  }
}

class _Backups extends Fake implements BackupRepository {
  List<int>? exportedIds;
  String? exportPassword;

  @override
  Future<Uint8List> export(List<int> portfolioIds, String password) async {
    exportedIds = List<int>.of(portfolioIds);
    exportPassword = password;
    return Uint8List.fromList(<int>[1, 2, 3]);
  }
}

class _BackupPicker extends Fake implements BackupFilePicker {
  @override
  Future<Uri?> saveFile({
    required String dialogTitle,
    required String fileName,
    required Uint8List bytes,
  }) async => Uri.parse('memory:okanzo-backup.okanzo');
}

class _Search extends Fake implements StockSearchService {
  List<StockSearchResult> matches = <StockSearchResult>[];

  @override
  Future<Result<List<StockSearchResult>>> search(
    String query, {
    required StockSearchType type,
  }) async => Result<List<StockSearchResult>>.success(matches);
}

class _FailingAppearanceRepository extends SettingsRepository {
  _FailingAppearanceRepository(super.preferences);

  @override
  Future<void> setAppearanceMode(AppThemeMode mode) async {
    throw StateError('Storage unavailable');
  }
}

class _FailingThemeRepository extends SettingsRepository {
  _FailingThemeRepository(super.preferences);

  @override
  Future<void> setAppTheme(AppTheme theme) async {
    throw StateError('Storage unavailable');
  }
}

class _DelayedThemeRepository extends SettingsRepository {
  _DelayedThemeRepository(super.preferences);

  final Completer<void> releaseThemeSave = Completer<void>();

  @override
  Future<void> setAppTheme(AppTheme theme) async {
    await releaseThemeSave.future;
    await super.setAppTheme(theme);
  }
}

class _RejectingScreenshotPreferences extends Fake
    implements SharedPreferences {
  _RejectingScreenshotPreferences({required this.throwOnWrite});

  final bool throwOnWrite;
  bool? cachedValue;
  int reloads = 0;

  @override
  String? getString(String key) => key == 'base_currency' ? 'USD' : null;

  @override
  bool? getBool(String key) => key == 'block_screenshots' ? cachedValue : null;

  @override
  int? getInt(String key) => null;

  @override
  List<String>? getStringList(String key) => null;

  @override
  Future<bool> setBool(String key, bool value) async {
    cachedValue = value;
    if (throwOnWrite) throw StateError('Storage unavailable');
    return false;
  }

  @override
  Future<void> reload() async {
    reloads++;
    cachedValue = null;
  }
}

class _Container extends Fake implements AppContainer {
  _Container(this.settingsRepository);

  @override
  final SettingsRepository settingsRepository;
  @override
  DateTime Function() get clock => DateTime.now;
  final FakeBiometricAuthenticator authenticator = FakeBiometricAuthenticator();
  @override
  late final AppLockCoordinator appLock = AppLockCoordinator(
    authenticator: authenticator,
  );
  @override
  final _Assets assetRepository = _Assets();
  @override
  final _Search stockSearchService = _Search();
  @override
  final _Liabilities liabilityRepository = _Liabilities();
  @override
  final _Portfolios portfolioRepository = _Portfolios();
  @override
  final _Rates fxRepository = _Rates();
  @override
  final PortfolioSnapshotRepository snapshotRepository =
      FakeSnapshotRepository();
  @override
  final _Backups backupRepository = _Backups();
  @override
  final _BackupPicker backupFilePicker = _BackupPicker();
}

Widget _app(
  _Container container,
  Widget page, {
  Locale locale = const Locale('en'),
  double textScale = 1,
  Brightness brightness = Brightness.light,
  AppTheme appTheme = AppTheme.classic,
}) => AppScope(
  container: container,
  child: MaterialApp(
    theme: buildTheme(brightness: brightness, appTheme: appTheme),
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
          onPressed: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => page)),
          child: const Text('Open'),
        ),
      ),
    ),
  ),
);

Finder _field(String label) => find.byWidgetPredicate(
  (Widget widget) =>
      widget is OptionalCustomNameField && widget.label == label ||
      (widget is LabeledTextField && widget.showLabel && widget.label == label),
);

Finder _marketTrigger() => find.byWidgetPredicate(
  (Widget widget) =>
      widget.key == const ValueKey<String>('market-search-trigger') ||
      widget.key == const ValueKey<String>('selected-market-holding'),
);

Finder get _dialogSearchInput => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);

Future<void> _openMarketSearch(WidgetTester tester) async {
  await _tap(tester, _marketTrigger());
}

Future<void> _enterManualTicker(WidgetTester tester, String value) async {
  await _openMarketSearch(tester);
  await tester.enterText(_dialogSearchInput, value);
  await tester.pump();
  await _tap(tester, find.byKey(const ValueKey<String>('use-manual-ticker')));
}

Finder _textField(String label) =>
    find.descendant(of: _field(label), matching: find.byType(TextField));
Finder get _customNameToggle =>
    find.byKey(const ValueKey<String>('custom-name-toggle'));
Finder get _saveButton => find.descendant(
  of: find.byType(HoldingEditorFooter),
  matching: find.byType(FilledButton),
);

EditableText _editableField(WidgetTester tester, String label) =>
    tester.widget<EditableText>(
      find.descendant(of: _field(label), matching: find.byType(EditableText)),
    );

Future<void> _tap(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  if (find
      .ancestor(of: target, matching: find.byType(Scrollable))
      .evaluate()
      .isNotEmpty) {
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.3);
  } else {
    await tester.ensureVisible(target);
  }
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late _Container container;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SettingsRepository settings = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);
    container = _Container(settings);
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(_app(container, page));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('Valuables total mode hides fields and preserves custom inputs', (
    WidgetTester tester,
  ) async {
    container.assetRepository.existing = AssetEntity.fromMap({
      'id': 42,
      'portfolioId': 1,
      'type': 'METALS',
      'name': 'Family gold',
      'currency': 'USD',
      'metal': 'gold',
      'purity': '22K',
      'quantity': 2.5,
      'pricePerUnit': 80.25,
      'lastPrice': 100.0,
      'manualValue': 500.75,
      'customPrice': 1,
      'useTotalValue': 0,
      'createdAt': 0,
      'updatedAt': 0,
    });
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 42));
    await _tap(tester, find.text('Total value'));
    expect(_field('Weight (grams)'), findsNothing);
    expect(_field('Price per gram'), findsNothing);
    expect(_editableField(tester, 'Total value').controller.text, '500.75');
    await tester.enterText(_textField('Total value'), '600.5');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('By weight'));
    expect(_editableField(tester, 'Weight (grams)').controller.text, '2.5');
    expect(_editableField(tester, 'Price per gram').controller.text, '80.25');
    await tester.enterText(_textField('Price per gram'), '-2');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(_saveButton).onPressed, isNull);
    await _tap(tester, find.text('Total value'));
    await _tap(tester, _saveButton);
    expect(container.assetRepository.saved!.value, 600.5);
    expect(container.assetRepository.saved!.toMap()['useTotalValue'], 1);
    expect(tester.takeException(), isNull);
  });

  test('typing a custom metal rate cancels an in-flight quote', () async {
    container.assetRepository.existing = AssetEntity.fromMap({
      'id': 42,
      'portfolioId': 1,
      'type': 'METALS',
      'name': 'Gold',
      'currency': 'USD',
      'metal': 'gold',
      'purity': '22K',
      'quantity': 2.5,
      'lastPrice': 100.0,
      'createdAt': 0,
      'updatedAt': 0,
    });
    final viewModel = AssetEditViewModel(
      assetRepository: container.assetRepository,
      settingsRepository: container.settingsRepository,
      portfolioId: 1,
      assetId: 42,
    );
    addTearDown(viewModel.dispose);
    await Future<void>.delayed(Duration.zero);
    final pending = Completer<Result<double>>();
    container.assetRepository.pendingMetalPrice = pending.future;
    final fetch = viewModel.fetchMetalPrice();
    viewModel.onPricePerUnitChange('2.5');
    pending.complete(Result<double>.success(1000));
    await fetch;
    expect(viewModel.form.estimatedValue, 6.25);
    expect(viewModel.form.isFetchingPrice, isFalse);
    expect(viewModel.form.toEntity().toMap()['customPrice'], 1);
  });

  testWidgets('accepted quotes populate a focused unedited metal rate', (
    WidgetTester tester,
  ) async {
    final quote = Completer<Result<double>>();
    container.assetRepository.pendingMetalPrice = quote.future;
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    await _tap(tester, find.byType(DropdownSelector<AssetType>));
    await _tap(tester, find.widgetWithText(ListTile, 'Valuables'));
    await _tap(tester, find.widgetWithText(ListTile, 'Gold'));
    await _tap(tester, find.widgetWithText(ListTile, '22K'));
    await _tap(tester, _field('Price per gram'));
    expect(_editableField(tester, 'Price per gram').focusNode.hasFocus, isTrue);
    quote.complete(Result<double>.success(80.25));
    await tester.pumpAndSettle();
    expect(_editableField(tester, 'Price per gram').controller.text, '80.25');
    expect(_editableField(tester, 'Price per gram').focusNode.hasFocus, isTrue);
  });

  testWidgets('choosing Metals opens the picker and saves fractional silver', (
    WidgetTester tester,
  ) async {
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    await _tap(tester, find.text('Stock'));
    await _tap(tester, find.text('Valuables'));
    expect(
      find.widgetWithText(AlertDialog, 'Choose a precious item'),
      findsOneWidget,
    );
    expect(find.text('Gold'), findsOneWidget);
    expect(find.text('Silver'), findsOneWidget);
    expect(find.text('Platinum'), findsOneWidget);
    expect(find.text('Palladium'), findsOneWidget);
    container.assetRepository.pendingMetalPrice = Future.value(
      Result<double>.success(0.8),
    );
    await _tap(tester, find.text('Silver'));
    expect(find.text('Choose fineness'), findsOneWidget);
    await _tap(tester, find.text('925'));
    await tester.enterText(
      find.widgetWithText(TextField, 'e.g. Silver coins'),
      'Silver coins',
    );
    await _tap(tester, _field('Weight (grams)'));
    final weight = _textField('Weight (grams)');
    await tester.enterText(weight, '12.5');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Save asset'));
    final saved = container.assetRepository.saved!;
    expect(saved.metal, PreciousMetal.silver);
    expect(saved.purity, '925');
    expect(saved.value, 10.0);
  });

  testWidgets('offline Valuables save a custom fractional rate', (
    WidgetTester tester,
  ) async {
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    await _tap(tester, find.text('Stock'));
    await _tap(tester, find.text('Valuables'));
    await _tap(tester, find.text('Platinum'));
    await _tap(tester, find.text('950'));
    await tester.enterText(
      find.widgetWithText(TextField, 'e.g. Platinum ring'),
      'Platinum ring',
    );
    final weight = _textField('Weight (grams)');
    await _tap(tester, _field('Weight (grams)'));
    await tester.enterText(weight, '3.2');
    await tester.enterText(_textField('Price per gram'), '12.75');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Save asset'));
    final saved = container.assetRepository.saved!;
    expect(saved.quantity, 3.2);
    expect(saved.lastPrice, isNull);
    expect(saved.isPriced, isTrue);
    expect(saved.value, closeTo(40.8, 1e-8));
  });

  testWidgets(
    'Metals groups existing Gold with Silver and keeps individual icons',
    (WidgetTester tester) async {
      container.assetRepository.items = const [
        AssetEntity(
          id: 21,
          portfolioId: 1,
          type: AssetType.gold,
          name: 'Family jewellery',
          currency: 'USD',
          quantity: 2,
          pricePerUnit: 75,
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 22,
          portfolioId: 1,
          type: AssetType.metals,
          metal: PreciousMetal.silver,
          purity: '925',
          name: 'Silver coins',
          currency: 'USD',
          quantity: 12.5,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );
      await _tap(tester, find.text('Valuables'));
      expect(find.text('Family jewellery'), findsOneWidget);
      expect(find.text('Silver · 925'), findsOneWidget);
      expect(find.byIcon(metalIcon(PreciousMetal.gold)), findsOneWidget);
      expect(find.byIcon(metalIcon(PreciousMetal.silver)), findsOneWidget);
      expect(find.text('Price pending'), findsOneWidget);
    },
  );

  void seedHoldings() {
    container.assetRepository.items = const <AssetEntity>[
      AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.cash,
        name: 'Savings',
        currency: 'USD',
        manualValue: 12345,
        createdAt: 0,
        updatedAt: 0,
      ),
      AssetEntity(
        id: 2,
        portfolioId: 1,
        type: AssetType.gold,
        name: 'Gold',
        currency: 'USD',
        quantity: 2,
        pricePerUnit: 100,
        createdAt: 0,
        updatedAt: 0,
      ),
    ];
    container.liabilityRepository.items = const <LiabilityEntity>[
      LiabilityEntity(
        id: 1,
        portfolioId: 1,
        type: LiabilityType.loan,
        name: 'Home loan',
        currency: 'USD',
        amount: 4200,
        createdAt: 0,
        updatedAt: 0,
      ),
    ];
  }

  testWidgets('a completed save closes an open discard prompt and its editor', (
    tester,
  ) async {
    final Completer<Result<StockQuote>> quote = Completer<Result<StockQuote>>();
    container.assetRepository.pendingQuote = quote.future;
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    await _enterManualTicker(tester, 'AAPL');
    await tester.enterText(_textField('Quantity'), '2');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(_saveButton);
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Discard changes?'), findsOneWidget);
    quote.complete(Result<StockQuote>.offline());
    await tester.pumpAndSettle();
    expect(container.assetRepository.saved?.symbol, 'AAPL');
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(AssetEditScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Canvas add morph keeps the list still and navigation behind blur',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );
      seedHoldings();
      await open(tester, const AppShell());
      await _tap(tester, find.text('Cash'));
      final ScrollableState list = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final Rect before = tester.getRect(find.text('Savings'));
      final Rect button = tester.getRect(
        find.byKey(const ValueKey<String>('add-holding')),
      );
      expect(before.bottom, lessThan(button.top));
      final Color color = Theme.of(
        tester.element(find.byType(AddHoldingButton)),
      ).colorScheme.primary;
      await tester.tap(find.byKey(const ValueKey<String>('add-holding')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.getRect(find.text('Savings')), before);
      await tester.pumpAndSettle();
      final Material expanded = tester.widget<Material>(
        find.byKey(const ValueKey<String>('expanded-add-holding')),
      );
      expect(expanded.color, color);
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(find.text('An asset').hitTestable(), findsOneWidget);
      expect(find.text('A liability').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.getRect(find.text('Savings')), before);
      await tester.tap(find.byKey(const ValueKey<String>('add-holding')));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      final Rect rotated = tester.getRect(
        find.byKey(const ValueKey<String>('expanded-add-holding')),
      );
      expect(rotated.top, greaterThanOrEqualTo(0));
      expect(rotated.bottom, lessThanOrEqualTo(390));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Canvas holding opens details before editing and confirms deletion',
    (tester) async {
      seedHoldings();
      int? editor;
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, id) => editor = id,
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );
      await _tap(tester, find.text('Cash'));
      await _tap(tester, find.text('Savings'));
      expect(editor, isNull);
      expect(find.text('ASSET / CASH'), findsOneWidget);
      expect(find.text('Portfolio'), findsOneWidget);
      expect(find.text('Delete asset'), findsOneWidget);
      await _tap(tester, find.text('Edit asset'));
      expect(editor, 1);
      await _tap(tester, find.text('Savings'));
      await _tap(tester, find.text('Delete asset'));
      expect(container.assetRepository.deleted, isNull);
      expect(find.text('DELETE ASSET'), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(container.assetRepository.deleted, isNull);
      await _tap(tester, find.text('Savings'));
      await _tap(tester, find.text('Delete asset'));
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Delete'));
      expect(container.assetRepository.deleted, 1);
    },
  );

  test(
    'Canvas sort compares converted values and never overwrites custom order',
    () {
      final List<int> original = <int>[1, 2, 3];
      HoldingGroupList<int> list(HoldingSort sort) => HoldingGroupList<int>(
        items: original,
        keyOf: (id) => id,
        name: (id) => <String>['Zulu', 'Alpha', 'Pending'][id - 1],
        value: (id) => <double>[100, 200, 0][id - 1],
        priced: (id) => id != 3,
        sort: sort,
        onSort: (_) {},
        onReordered: (_) async {},
        itemBuilder: (_) => const SizedBox(),
      );
      expect(list(HoldingSort.nameAscending).sorted, <int>[2, 3, 1]);
      expect(list(HoldingSort.valueDescending).sorted, <int>[2, 1, 3]);
      expect(list(HoldingSort.valueAscending).sorted, <int>[1, 2, 3]);
      expect(list(HoldingSort.custom).sorted, <int>[1, 2, 3]);
      expect(original, <int>[1, 2, 3]);
    },
  );

  testWidgets('Canvas names count graphemes and Back protects a dirty draft', (
    tester,
  ) async {
    await open(
      tester,
      const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
    );
    final FilledButton emptySave = tester.widget(_saveButton);
    expect(emptySave.onPressed, isNull);
    final String family = '👨‍👩‍👧';
    await tester.enterText(_textField('Name'), family * 61);
    expect(_editableField(tester, 'Name').controller.text, family * 60);
    await tester.enterText(_textField('Outstanding amount'), '0');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(_saveButton).onPressed, isNotNull);
    await _tap(tester, find.byTooltip('Back'));
    expect(find.text('Discard changes?'), findsOneWidget);
    await _tap(tester, find.text('Keep editing'));
    expect(_editableField(tester, 'Name').controller.text, family * 60);
    await _tap(tester, find.byTooltip('Back'));
    await _tap(tester, find.text('Discard'));
    expect(container.liabilityRepository.saved, isNull);
    expect(find.byType(LiabilityEditScreen), findsNothing);
  });

  testWidgets(
    'Canvas selection fetches once and can reopen search without losing quantity',
    (tester) async {
      container.stockSearchService.matches = const <StockSearchResult>[
        StockSearchResult(
          symbol: 'MSFT',
          name: 'Microsoft',
          exchange: 'NASDAQ',
        ),
      ];
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
      await _openMarketSearch(tester);
      await tester.enterText(_dialogSearchInput, 'MSFT');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Microsoft'));
      expect(container.assetRepository.quoteFetches, 1);
      expect(
        find.byKey(const ValueKey<String>('selected-market-holding')),
        findsOneWidget,
      );
      await tester.enterText(_textField('Quantity'), '2');
      await _openMarketSearch(tester);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_dialogSearchInput).controller?.text,
        'MSFT',
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(ListTile, 'Microsoft'),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.widgetWithText(TextButton, 'Close'));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(_editableField(tester, 'Quantity').controller.text, '2');
      expect(_textField('Custom name (optional)'), findsNothing);
      await _tap(tester, _customNameToggle);
      expect(
        tester
            .widget<TextField>(_textField('Custom name (optional)'))
            .decoration
            ?.hintText,
        'Microsoft',
      );
      expect(
        _editableField(tester, 'Custom name (optional)').focusNode.hasFocus,
        isTrue,
      );
      await tester.enterText(_textField('Custom name (optional)'), 'x' * 61);
      expect(
        _editableField(tester, 'Custom name (optional)').controller.text,
        'x' * 60,
      );
      expect(
        find.descendant(
          of: find.byType(HoldingEditorFooter),
          matching: find.byType(HoldingPortfolioLabel),
        ),
        findsNothing,
      );
      await _tap(tester, _saveButton);
      expect(container.assetRepository.quoteFetches, 1);
      expect(container.assetRepository.saved?.quantity, 2);
      expect(container.assetRepository.saved?.customName, 'x' * 60);
    },
  );

  for (final (AssetType type, String symbol) in <(AssetType, String)>[
    (AssetType.stock, 'AAPL'),
    (AssetType.mutualFund, 'VOO'),
    (AssetType.crypto, 'BTC-USD'),
  ]) {
    testWidgets(
      '${type.name} suggestions follow search and selection immediately fetches price',
      (WidgetTester tester) async {
        final String company = 'Selected ${type.displayName}';
        final Completer<Result<StockQuote>> quote =
            Completer<Result<StockQuote>>();
        container.assetRepository.pendingQuote = quote.future;
        container.stockSearchService.matches = <StockSearchResult>[
          StockSearchResult(symbol: symbol, name: company, exchange: 'NASDAQ'),
        ];
        await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
        if (type != AssetType.stock) {
          await _tap(tester, find.byType(DropdownSelector<AssetType>));
          await _tap(tester, find.widgetWithText(ListTile, type.displayName));
        }
        await _openMarketSearch(tester);
        final Finder dialog = find.byType(AlertDialog);
        final String expectedTitle = switch (type) {
          AssetType.crypto => 'Choose coin or ticker',
          AssetType.mutualFund => 'Choose fund or ticker',
          _ => 'Choose company or ticker',
        };
        expect(
          find.descendant(of: dialog, matching: find.text(expectedTitle)),
          findsOneWidget,
        );
        await tester.enterText(_dialogSearchInput, symbol);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        final Finder suggestion = find.descendant(
          of: dialog,
          matching: find.widgetWithText(ListTile, company),
        );
        expect(
          tester.getRect(suggestion).top,
          greaterThan(tester.getRect(_dialogSearchInput).bottom),
        );
        await tester.ensureVisible(suggestion);
        await tester.pumpAndSettle();
        await tester.tap(suggestion);
        await tester.pump();
        expect(container.assetRepository.quoteFetches, 1);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(AlertDialog), findsNothing);
        expect(_editableField(tester, 'Quantity').controller.text, isEmpty);
        expect(
          tester
              .widget<TextButton>(
                find.widgetWithText(TextButton, 'Fetch latest price'),
              )
              .onPressed,
          isNull,
        );
        quote.complete(
          Result<StockQuote>.success(
            StockQuote(
              symbol: symbol,
              price: 125.75,
              currency: 'USD',
              name: company,
            ),
          ),
        );
        await tester.pumpAndSettle();
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        expect(
          find.text('0 × ${CurrencyUtil.format(125.75, 'USD')}'),
          findsOneWidget,
        );
        await _tap(tester, _textField('Quantity'));
        await tester.enterText(_textField('Quantity'), '2');
        await _tap(tester, _saveButton);
        expect(container.assetRepository.saved?.type, type);
        expect(container.assetRepository.saved?.symbol, symbol);
        expect(container.assetRepository.saved?.lastPrice, 125.75);
        expect(container.assetRepository.quoteFetches, 1);
      },
    );
  }

  for (final double textScale in <double>[1, 1.5]) {
    testWidgets(
      'selected stock leaves space above Quantity at $textScale text scale',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 792);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const String company = 'International Business Machines Corporation';
        container.stockSearchService.matches = const <StockSearchResult>[
          StockSearchResult(symbol: 'IBM', name: company, exchange: 'NYSE'),
        ];
        await tester.pumpWidget(
          _app(
            container,
            const AssetEditScreen(portfolioId: 1, assetId: 0),
            textScale: textScale,
            appTheme: AppTheme.midnight,
            brightness: Brightness.dark,
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await _openMarketSearch(tester);
        await tester.enterText(_dialogSearchInput, 'IBM');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        await _tap(
          tester,
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(company),
          ),
        );
        final Finder selection = find.byKey(
          const ValueKey<String>('selected-market-holding'),
        );
        await Scrollable.ensureVisible(
          tester.element(_field('Quantity')),
          alignment: 1,
        );
        await tester.pumpAndSettle();
        final Rect card = tester.getRect(selection);
        expect(
          tester
              .getRect(
                find.descendant(of: selection, matching: find.text(company)),
              )
              .bottom,
          lessThanOrEqualTo(card.bottom),
        );
        expect(
          tester.getRect(_field('Quantity')).top - card.bottom,
          greaterThanOrEqualTo(12),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final bool liability in <bool>[false, true]) {
    testWidgets(
      '${liability ? 'liability' : 'asset'} amount hint matches the cursor height',
      (WidgetTester tester) async {
        await open(
          tester,
          liability
              ? const LiabilityEditScreen(portfolioId: 1, liabilityId: 0)
              : const AssetEditScreen(portfolioId: 1, assetId: 0),
        );
        if (!liability) {
          await _tap(tester, find.byType(DropdownSelector<AssetType>));
          await _tap(tester, find.widgetWithText(ListTile, 'Cash'));
        }
        final Finder field = _field(liability ? 'Outstanding amount' : 'Value');
        await _tap(
          tester,
          find.descendant(of: field, matching: find.byType(TextField)),
        );
        final EditableTextState input = tester.state<EditableTextState>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        final Rect hint = tester.getRect(
          find.descendant(of: field, matching: find.text('0.00')),
        );
        final Rect cursor = input.renderEditable.getLocalRectForCaret(
          const TextPosition(offset: 0),
        );
        expect(hint.height, closeTo(cursor.height, 2));
      },
    );
  }

  for (final AssetType selectedType in <AssetType>[
    AssetType.crypto,
    AssetType.mutualFund,
  ]) {
    testWidgets(
      'selected ${selectedType.displayName} stays on one line beside Currency',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 792);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
        await _tap(tester, find.byType(DropdownSelector<AssetType>));
        await _tap(
          tester,
          find.widgetWithText(ListTile, selectedType.displayName),
        );
        FocusManager.instance.primaryFocus?.unfocus();
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        final Rect type = tester.getRect(
          find.descendant(
            of: find.byType(DropdownSelector<AssetType>),
            matching: find.text(selectedType.displayName),
          ),
        );
        final Rect currency = tester.getRect(
          find.descendant(
            of: find.byType(CurrencySelector),
            matching: find.text('USD'),
          ),
        );
        expect(type.height, currency.height);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final bool liability in <bool>[false, true]) {
    testWidgets(
      '${liability ? 'liability' : 'asset'} Type uses a searchable currency-style picker',
      (WidgetTester tester) async {
        await open(
          tester,
          liability
              ? const LiabilityEditScreen(portfolioId: 1, liabilityId: 0)
              : const AssetEditScreen(portfolioId: 1, assetId: 0),
        );
        final Finder selector = liability
            ? find.byType(DropdownSelector<LiabilityType>)
            : find.byType(DropdownSelector<AssetType>);
        final String initial = liability ? 'Loan' : 'Stock';
        final String choice = liability ? 'Mortgage' : 'Cash';
        final String subtitleQuery = liability
            ? 'property borrowing'
            : 'money on hand';
        await _tap(tester, selector);
        final Finder dialog = find.byType(AlertDialog);
        final ColorScheme colors = Theme.of(tester.element(dialog)).colorScheme;
        expect(
          tester.widget<AlertDialog>(dialog).backgroundColor,
          colors.surface,
        );
        expect(
          find.descendant(
            of: dialog,
            matching: find.text(liability ? 'WHAT YOU OWE' : 'WHAT YOU OWN'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dialog, matching: find.text('Choose a type')),
          findsOneWidget,
        );
        final Finder search = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        expect(
          tester.widget<TextField>(search).decoration?.border,
          isA<OutlineInputBorder>(),
        );
        final Finder selectedTileFinder = find.descendant(
          of: dialog,
          matching: find.widgetWithText(ListTile, initial),
        );
        final ListTile selectedTile = tester.widget<ListTile>(
          selectedTileFinder,
        );
        expect(selectedTile.selected, isTrue);
        expect(selectedTile.selectedTileColor, colors.primaryContainer);
        expect(selectedTile.trailing, isNotNull);
        final Finder listView = find.descendant(
          of: dialog,
          matching: find.byType(ListView),
        );
        final Finder listMaterial = find
            .ancestor(of: listView, matching: find.byType(Material))
            .first;
        expect(
          tester.widget<Material>(listMaterial).clipBehavior,
          Clip.hardEdge,
        );
        final RenderBox inkCanvas =
            Material.of(tester.element(selectedTileFinder)) as RenderBox;
        final Rect inkRect =
            inkCanvas.localToGlobal(Offset.zero) & inkCanvas.size;
        expect(
          inkRect.top,
          greaterThanOrEqualTo(tester.getRect(search).bottom),
        );
        expect(
          inkRect.bottom,
          lessThanOrEqualTo(
            tester.getRect(find.widgetWithText(TextButton, 'Close')).top,
          ),
        );
        await tester.drag(listView, const Offset(0, -90));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(listMaterial).top,
          greaterThanOrEqualTo(tester.getRect(search).bottom),
        );
        await tester.enterText(search, 'zzz-no-match');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: dialog,
            matching: find.text('No matching options.'),
          ),
          findsOneWidget,
        );
        await tester.enterText(search, subtitleQuery);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: dialog,
            matching: find.widgetWithText(ListTile, choice),
          ),
          findsOneWidget,
        );
        await tester.enterText(search, ' ${choice.toUpperCase()} ');
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: dialog, matching: find.byType(ListTile)),
          findsOneWidget,
        );
        await _tap(tester, find.widgetWithText(TextButton, 'Close'));
        expect(
          liability
              ? tester
                    .widget<DropdownSelector<LiabilityType>>(selector)
                    .selected
                    .displayName
              : tester
                    .widget<DropdownSelector<AssetType>>(selector)
                    .selected
                    .displayName,
          initial,
        );
        await _tap(tester, selector);
        await tester.enterText(search, choice);
        await tester.pumpAndSettle();
        await _tap(
          tester,
          find.descendant(
            of: dialog,
            matching: find.widgetWithText(ListTile, choice),
          ),
        );
        expect(dialog, findsNothing);
        expect(
          liability
              ? tester
                    .widget<DropdownSelector<LiabilityType>>(selector)
                    .selected
                    .displayName
              : tester
                    .widget<DropdownSelector<AssetType>>(selector)
                    .selected
                    .displayName,
          choice,
        );
        await _tap(tester, find.byType(CurrencySelector));
        final Finder currencyDialog = find.byType(AlertDialog);
        expect(
          find.descendant(
            of: currencyDialog,
            matching: find.text('HOLDING CURRENCY'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: currencyDialog,
            matching: find.text('Choose currency'),
          ),
          findsOneWidget,
        );
        final Finder currencyList = find.descendant(
          of: currencyDialog,
          matching: find.byType(ListView),
        );
        final Finder currencyMaterial = find
            .ancestor(of: currencyList, matching: find.byType(Material))
            .first;
        final Finder currencySearch = find.descendant(
          of: currencyDialog,
          matching: find.byType(TextField),
        );
        await tester.drag(currencyList, const Offset(0, -120));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Material>(currencyMaterial).clipBehavior,
          Clip.hardEdge,
        );
        expect(
          tester.getRect(currencyMaterial).top,
          greaterThanOrEqualTo(tester.getRect(currencySearch).bottom),
        );
        await _tap(tester, find.widgetWithText(TextButton, 'Close'));
      },
    );
  }

  for (final (AppTheme, Brightness) appearance in <(AppTheme, Brightness)>[
    (AppTheme.classic, Brightness.light),
    (AppTheme.classic, Brightness.dark),
    (AppTheme.midnight, Brightness.dark),
  ]) {
    testWidgets('all destinations use precision styling in $appearance', (
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      seedHoldings();
      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );
      await tester.pumpWidget(
        _app(
          container,
          const AppShell(),
          appTheme: appearance.$1,
          brightness: appearance.$2,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(NetWorthCard), findsOneWidget);
      expect(find.text('\$8,345'), findsOneWidget);
      final ThemeData theme = Theme.of(tester.element(find.byType(AppShell)));
      expect(theme.brightness, appearance.$2);
      expect(theme.cardTheme.color, theme.colorScheme.surfaceContainerLow);
      await tester.tap(find.text('Statistics'));
      await tester.pumpAndSettle();
      expect(find.byType(StatisticsScreen), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      await tester.tap(find.text('Portfolios'));
      await tester.pumpAndSettle();
      expect(find.byType(PortfolioScreen), findsOneWidget);
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Hide balances'));
      await tester.pumpAndSettle();
      expect(find.text('\$8,345'), findsNothing);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(find.byType(ListTile), findsNWidgets(5));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the shell retains tablet navigation', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    seedHoldings();
    await container.settingsRepository.setBaseCurrency('USD');
    await container.settingsRepository.setLastSeenVersion(
      AppReleaseNotes.currentVersion,
    );
    await open(tester, const AppShell());
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.text('Statistics'));
    await tester.pumpAndSettle();
    expect(find.byType(StatisticsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final bool reducedMotion in <bool>[false, true]) {
    testWidgets('Motion pass: main tabs settle without remounting Home '
        '(reduced motion: $reducedMotion)', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reducedMotion);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      seedHoldings();
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );
      await open(tester, const AppShell());
      final Element home = tester.element(find.byType(HomeScreen));

      await tester.tap(find.text('Statistics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final Finder overview = find.text('Overview');
      final double movingTop = tester.getTopLeft(overview).dy;
      expect(find.byType(HomeScreen), findsNothing);
      await tester.pumpAndSettle();
      final double settledTop = tester.getTopLeft(overview).dy;
      if (reducedMotion) {
        expect(movingTop, closeTo(settledTop, 0.01));
      } else {
        expect(movingTop, greaterThan(settledTop + 0.5));
      }

      // Selecting the current destination again shouldn't replay its entrance.
      await tester.tap(find.text('Statistics'));
      await tester.pump();
      expect(tester.getTopLeft(overview).dy, closeTo(settledTop, 0.01));
      await tester.tap(find.text('Portfolios'));
      await tester.pump();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(HomeScreen)), same(home));
    });
  }

  testWidgets('Motion pass: Android Settings opens and closes promptly', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(430, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    seedHoldings();
    await container.settingsRepository.setLastSeenVersion(
      AppReleaseNotes.currentVersion,
    );
    await open(tester, const AppShell());
    await tester.tap(find.byTooltip('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    final Finder settings = find.byType(SettingsScreen);
    final Animation<double> routeAnimation = ModalRoute.of(
      tester.element(settings),
    )!.animation!;
    expect(routeAnimation.value, allOf(greaterThan(0), lessThan(1)));
    await tester.pump(const Duration(milliseconds: 160));
    expect(routeAnimation.isCompleted, isTrue);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(settings, findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  for (final bool reducedMotion in <bool>[false, true]) {
    testWidgets(
      'home category disclosure respects reduced motion: $reducedMotion',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducedMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        seedHoldings();
        await open(
          tester,
          HomeScreen(
            onOpenAssetEditor: (_, _) {},
            onOpenLiabilityEditor: (_, _) {},
            onManagePortfolios: () {},
            onOpenSettings: () {},
          ),
        );
        final Finder panel = find.byKey(
          const ValueKey<String>('home-category-panel'),
        );
        final double closedHeight = tester.getSize(panel).height;
        await tester.tap(find.text('Cash'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final double openingHeight = tester.getSize(panel).height;
        await tester.pumpAndSettle();
        final double openHeight = tester.getSize(panel).height;
        expect(openHeight, greaterThan(closedHeight));
        expect(find.text('Savings').hitTestable(), findsOneWidget);
        if (reducedMotion) {
          expect(openingHeight, openHeight);
        } else {
          expect(
            openingHeight,
            allOf(greaterThan(closedHeight), lessThan(openHeight)),
          );
        }
        await tester.tap(find.text('Cash'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.text('Savings').hitTestable(), findsNothing);
        if (reducedMotion) {
          expect(tester.getSize(panel).height, closedHeight);
        } else {
          expect(tester.getSize(panel).height, greaterThan(closedHeight));
        }
        await tester.pumpAndSettle();
        expect(tester.getSize(panel).height, closedHeight);
      },
    );

    testWidgets(
      'custom name disclosure respects reduced motion: $reducedMotion',
      (WidgetTester tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducedMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final TextEditingController controller = TextEditingController();
        addTearDown(controller.dispose);
        final Finder field = find.byType(OptionalCustomNameField);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  OptionalCustomNameField(
                    controller: controller,
                    label: 'Custom name',
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        final double closedHeight = tester.getSize(field).height;
        await tester.tap(_customNameToggle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final double openingHeight = tester.getSize(field).height;
        await tester.pumpAndSettle();
        final double openHeight = tester.getSize(field).height;
        expect(openHeight, greaterThan(closedHeight));
        if (reducedMotion) {
          expect(openingHeight, openHeight);
        } else {
          expect(
            openingHeight,
            allOf(greaterThan(closedHeight), lessThan(openHeight)),
          );
        }
        final Finder input = find.byType(EditableText);
        expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
        await tester.enterText(input, 'My shares');
        await _tap(tester, _customNameToggle);
        expect(find.byType(EditableText), findsNothing);
        await _tap(tester, _customNameToggle);
        expect(tester.widget<EditableText>(input).controller.text, 'My shares');
      },
    );

    testWidgets(
      'statistics legend selection respects reduced motion: $reducedMotion',
      (WidgetTester tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducedMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        seedHoldings();
        await open(tester, const StatisticsScreen());
        final Finder row = find.widgetWithText(InkWell, 'Liabilities').first;
        await tester.scrollUntilVisible(
          row,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        final Finder highlight = find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (Widget widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).borderRadius != null,
          ),
        );
        double highlightAlpha() =>
            (tester.widget<DecoratedBox>(highlight).decoration as BoxDecoration)
                .color!
                .a;

        expect(
          highlight,
          findsOneWidget,
          reason: 'the legend row shows its selection',
        );
        final double unselected = highlightAlpha();
        await tester.tap(row);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final double selecting = highlightAlpha();
        expect(find.text('Net worth'), findsNothing);
        await tester.pumpAndSettle();
        final double selected = highlightAlpha();
        expect(selected, greaterThan(unselected));
        if (reducedMotion) {
          expect(selecting, selected);
        } else {
          expect(selecting, allOf(greaterThan(unselected), lessThan(selected)));
        }
        await _tap(tester, row);
        expect(highlightAlpha(), unselected);
        expect(find.text('Net worth'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Quiet overview has an unboxed headline, one panel and persistent category expansion',
    (WidgetTester tester) async {
      seedHoldings();
      await container.settingsRepository.setBaseCurrency('USD');
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );
      expect(
        find.descendant(
          of: find.byType(NetWorthCard),
          matching: find.byType(Card),
        ),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('home-category-panel')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('home-assets-tab')),
          matching: find.text('Assets'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('home-liabilities-tab')),
          matching: find.text('Liabilities'),
        ),
        findsOneWidget,
      );
      expect(find.text('Loan'), findsNothing);
      final Text headline = tester.widget<Text>(
        find.byKey(const ValueKey<String>('net-worth-headline')),
      );
      expect(headline.style?.fontSize, 42);
      expect(headline.style?.fontWeight, FontWeight.w500);
      await _tap(tester, find.text('Cash'));
      expect(find.text('Savings'), findsOneWidget);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('home-liabilities-tab')),
      );
      expect(find.text('Loan'), findsOneWidget);
      expect(find.text('Savings'), findsNothing);
      await _tap(tester, find.byKey(const ValueKey<String>('home-assets-tab')));
      expect(find.text('Savings'), findsOneWidget);
      await _tap(tester, find.byTooltip('Hide balances'));
      expect(find.text('\$8,345'), findsNothing);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('net-worth-headline')),
            )
            .data,
        CurrencyUtil.masked('USD'),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('home-assets-tab')),
          matching: find.text('Assets'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'home tab labels stay plural and count-free for empty, single and multiple categories',
    (WidgetTester tester) async {
      for (final int count in <int>[0, 1, 3]) {
        container.assetRepository.items = <AssetEntity>[
          for (int i = 0; i < count; i++)
            AssetEntity(
              id: i + 1,
              portfolioId: 1,
              type: AssetType.values[i],
              name: 'Asset $i',
              currency: 'USD',
              quantity: 1,
              lastPrice: 100,
              pricePerUnit: 100,
              manualValue: 100,
              createdAt: 0,
              updatedAt: 0,
            ),
        ];
        container.liabilityRepository.items = <LiabilityEntity>[
          for (int i = 0; i < count; i++)
            LiabilityEntity(
              id: i + 1,
              portfolioId: 1,
              type: LiabilityType.values[i],
              name: 'Liability $i',
              currency: 'USD',
              amount: 100,
              createdAt: 0,
              updatedAt: 0,
            ),
        ];
        await open(
          tester,
          HomeScreen(
            onOpenAssetEditor: (_, _) {},
            onOpenLiabilityEditor: (_, _) {},
            onManagePortfolios: () {},
            onOpenSettings: () {},
          ),
        );
        for (final (String key, String text) tab in <(String, String)>[
          ('home-assets-tab', 'Assets'),
          ('home-liabilities-tab', 'Liabilities'),
        ]) {
          final Finder label = find.descendant(
            of: find.byKey(ValueKey<String>(tab.$1)),
            matching: find.byType(Text),
          );
          expect(tester.widget<Text>(label).data, tab.$2);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'Quiet overview shows each empty state and selects the section when adding',
    (WidgetTester tester) async {
      final List<String> editors = <String>[];
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) => editors.add('asset'),
          onOpenLiabilityEditor: (_, _) => editors.add('liability'),
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );
      expect(find.text('No assets yet'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('home-assets-tab')),
          matching: find.text('Assets'),
        ),
        findsOneWidget,
      );
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('home-liabilities-tab')),
      );
      expect(find.text('No liabilities'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey<String>('add-holding')));
      await _tap(tester, find.text('An asset'));
      expect(editors, <String>['asset']);
      expect(find.text('No assets yet'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey<String>('add-holding')));
      await _tap(tester, find.text('A liability'));
      expect(editors, <String>['asset', 'liability']);
      expect(find.text('No liabilities'), findsOneWidget);
    },
  );

  testWidgets(
    'Quiet overview retains category drag ordering and per-category holding reorder callbacks',
    (WidgetTester tester) async {
      seedHoldings();
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      final Finder assetReorder = find.byType(
        DragReorderColumn<AssetCategoryGroup>,
      );
      final categories = tester.widget<DragReorderColumn<AssetCategoryGroup>>(
        assetReorder,
      );
      final reorderedCategories = categories.items.reversed.toList();
      categories.onReordered(reorderedCategories);
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('cat_order_asset_1'),
        reorderedCategories
            .map((category) => category.type.storageName)
            .join(','),
      );
      await _tap(tester, find.text('Cash'));
      final items = tester.widget<HoldingGroupList<AssetLine>>(
        find.byType(HoldingGroupList<AssetLine>),
      );
      items.onReordered(items.items);
      await tester.pumpAndSettle();
      expect(container.assetRepository.lastOrder, <int>[1]);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('home-liabilities-tab')),
      );
      final liabilities = tester
          .widget<DragReorderColumn<LiabilityCategoryGroup>>(
            find.byType(DragReorderColumn<LiabilityCategoryGroup>),
          );
      liabilities.onReordered(liabilities.items);
      await tester.pumpAndSettle();
      expect(prefs.getString('cat_order_liability_1'), 'LOAN');
      await _tap(tester, find.text('Loan'));
      final loans = tester.widget<HoldingGroupList<LiabilityLine>>(
        find.byType(HoldingGroupList<LiabilityLine>),
      );
      loans.onReordered(loans.items);
      await tester.pumpAndSettle();
      expect(container.liabilityRepository.lastOrder, <int>[1]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'holding rows stay clean and explicit arrangement persists item order',
    (WidgetTester tester) async {
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'First cash',
          currency: 'USD',
          manualValue: 100,
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Second cash',
          currency: 'USD',
          manualValue: 200,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );
      await _tap(tester, find.text('Cash'));
      expect(find.byTooltip('Move up'), findsNothing);
      expect(find.byIcon(Icons.drag_indicator), findsNothing);
      await _tap(tester, find.byTooltip('Sort or arrange'));
      await _tap(tester, find.text('Arrange manually'));
      await _tap(tester, find.byTooltip('Move up').last);
      expect(container.assetRepository.lastOrder, <int>[2, 1]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final AppTheme style in <AppTheme>[
    AppTheme.sculpted,
    AppTheme.liquidGlass,
  ]) {
    testWidgets(
      '$style category drag feedback stays opaque outside its panel',
      (WidgetTester tester) async {
        container.assetRepository.items = const <AssetEntity>[
          AssetEntity(
            id: 1,
            portfolioId: 1,
            type: AssetType.cash,
            name: 'Cash reserve',
            currency: 'USD',
            manualValue: 100,
            createdAt: 0,
            updatedAt: 0,
          ),
          AssetEntity(
            id: 2,
            portfolioId: 1,
            type: AssetType.stock,
            name: 'Shares',
            currency: 'USD',
            quantity: 1,
            lastPrice: 100,
            symbol: 'AAPL',
            createdAt: 0,
            updatedAt: 0,
          ),
        ];
        await tester.pumpWidget(
          _app(
            container,
            HomeScreen(
              onOpenAssetEditor: (_, _) {},
              onOpenLiabilityEditor: (_, _) {},
              onManagePortfolios: () {},
              onOpenSettings: () {},
            ),
            appTheme: style,
          ),
        );
        await _tap(tester, find.text('Open'));
        final TestGesture gesture = await tester.startGesture(
          tester.getCenter(find.text('Cash')),
        );
        try {
          await tester.pump(const Duration(milliseconds: 600));
          await gesture.moveBy(const Offset(0, 40));
          await tester.pump(const Duration(milliseconds: 200));
          final Material proxy = tester.widget<Material>(
            find.byWidgetPredicate(
              (Widget widget) => widget is Material && widget.elevation == 8,
            ),
          );
          expect(proxy.color, isNotNull);
          expect(proxy.color!.a, 1);
        } finally {
          await gesture.up();
          await tester.pumpAndSettle();
        }
      },
    );
  }

  testWidgets(
    'expanded categories can be reordered by long-pressing their header',
    (WidgetTester tester) async {
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.stock,
          name: 'Shares',
          currency: 'USD',
          quantity: 1,
          lastPrice: 100,
          symbol: 'AAPL',
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'First cash',
          currency: 'USD',
          manualValue: 100,
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 3,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Second cash',
          currency: 'USD',
          manualValue: 200,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );
      await _tap(tester, find.text('Cash'));
      final bounds = tester.getRect(find.text('Stock'));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Cash')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(bounds.center + Offset(0, bounds.height / 4));
      await tester.pump(const Duration(milliseconds: 500));
      await gesture.up();
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cat_order_asset_1'), 'CASH,STOCK');
      expect(
        tester.getRect(find.text('Cash')).top,
        lessThan(tester.getRect(find.text('Stock')).top),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dashboard, charts, portfolios, lock and release notes support large RTL text',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      seedHoldings();
      await container.settingsRepository.setBaseCurrency('USD');
      for (final Widget page in <Widget>[
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
        const StatisticsScreen(),
        const PortfolioScreen(),
        LockScreen(onUnlock: () async {}),
        WhatsNewDialog(releaseNotes: AppReleaseNotes.current),
      ]) {
        await tester.pumpWidget(
          _app(
            container,
            page,
            locale: const Locale('ar'),
            textScale: 2,
            appTheme: AppTheme.midnight,
            brightness: Brightness.dark,
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '${page.runtimeType}');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('settings start with five categories and keep every control', (
    WidgetTester tester,
  ) async {
    await open(tester, SettingsScreen(onClose: () {}));
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.byType(ListTile), findsNWidgets(5));
    expect(find.byType(Switch), findsNothing);
    expect(find.text('App language'), findsNothing);
    final Map<String, List<String>> categories = <String, List<String>>{
      'Appearance': <String>['App language', 'Theme'],
      'Currency': <String>['Base currency', 'Simple net worth'],
      'Security': <String>['App lock', 'Block screenshots'],
      'Data': <String>[
        'Exchange rates',
        'Export portfolios',
        'Import portfolios',
      ],
      'About': <String>['Okanzo', "What's new", 'Privacy policy'],
    };
    for (final MapEntry<String, List<String>> category in categories.entries) {
      await _tap(tester, find.text(category.key));
      for (final String title in category.value) {
        expect(find.text(title), findsOneWidget);
      }
      await _tap(tester, find.byTooltip('Back'));
      for (final String title in category.value) {
        expect(find.text(title), findsNothing);
      }
    }
    expect(tester.takeException(), isNull);
  });

  for (final Locale locale in <Locale>[
    const Locale('en'),
    const Locale('es'),
  ]) {
    testWidgets(
      'Okanzo app information is separate from release highlights in $locale',
      (WidgetTester tester) async {
        await container.settingsRepository.setLastSeenVersion('1.2.5');
        final strings = AppLocalizations(locale);
        await tester.pumpWidget(
          _app(container, SettingsScreen(onClose: () {}), locale: locale),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await _tap(tester, find.text(strings.text('About')));
        await _tap(tester, find.text('Okanzo'));
        expect(find.byType(OkanzoAboutDialog), findsOneWidget);
        expect(find.byType(WhatsNewDialog), findsNothing);
        final OkanzoAboutDialog information = tester.widget<OkanzoAboutDialog>(
          find.byType(OkanzoAboutDialog),
        );
        expect(information.version, AppReleaseNotes.currentVersion);
        expect(
          find.byKey(const ValueKey<String>('about-brand-mark')),
          findsOneWidget,
        );
        expect(
          find.byIcon(Icons.account_balance_wallet_outlined),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(OkanzoAboutDialog),
            matching: find.textContaining('MIT'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(OkanzoAboutDialog),
            matching: find.text(
              strings.text('Private by design. Stored on your device.'),
            ),
          ),
          findsOneWidget,
        );
        expect(container.settingsRepository.current.lastSeenVersion, '1.2.5');
        await tester.tap(
          find.text(
            MaterialLocalizations.of(
              tester.element(find.byType(OkanzoAboutDialog)),
            ).closeButtonLabel,
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, find.text(strings.text("What's new")));
        expect(find.byType(WhatsNewDialog), findsOneWidget);
        expect(find.byType(OkanzoAboutDialog), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('whats-new-brand-mark')),
          findsOneWidget,
        );
        await _tap(tester, find.text(strings.text('Got it')));
        expect(
          container.settingsRepository.current.lastSeenVersion,
          AppReleaseNotes.currentVersion,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Midnight settings match the descriptive drill-in layout', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      _app(
        container,
        SettingsScreen(onClose: () {}),
        appTheme: AppTheme.midnight,
        brightness: Brightness.dark,
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('Language, theme & colour'), findsOneWidget);
    expect(
      find.text('Private by design. Stored on your device.'),
      findsOneWidget,
    );
    expect(tester.widget<AppBar>(find.byType(AppBar)).title, isNull);
    expect(
      tester.getRect(find.byType(PageHeading)).top,
      greaterThan(tester.getRect(find.byTooltip('Back')).bottom),
    );
    await _tap(tester, find.text('Currency'));
    expect(find.text('Base currency'), findsOneWidget);
    expect(find.text('Language, theme & colour'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Language, theme & colour'), findsOneWidget);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets(
    'Canvas asset layout keeps selected market holding editable and Save pinned',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      container.assetRepository.existing = const AssetEntity(
        id: 1,
        portfolioId: 1,
        type: AssetType.stock,
        name: 'Apple shares',
        currency: 'USD',
        quantity: 12,
        symbol: 'AAPL',
        lastPrice: 322,
        createdAt: 0,
        updatedAt: 0,
      );

      await tester.pumpWidget(
        _app(
          container,
          const AssetEditScreen(portfolioId: 1, assetId: 1),
          appTheme: AppTheme.midnight,
          brightness: Brightness.dark,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(PickerChip), findsNWidgets(3));
      expect(find.text('US exchange'), findsOneWidget);
      expect(find.byType(DropdownMenu<Object>), findsNothing);
      expect(find.byType(DropdownMenu<AssetType>), findsNothing);
      final Text amount = tester.widget<Text>(
        find.descendant(
          of: find.byType(HoldingEditorFooter),
          matching: find.text(CurrencyUtil.format(3864, 'USD')),
        ),
      );
      expect(amount.style?.fontSize, 26);
      expect(
        tester.getRect(find.byType(PageHeading)).top,
        greaterThan(tester.getRect(find.byTooltip('Back')).bottom),
      );
      expect(
        find.byKey(const ValueKey<String>('selected-market-holding')),
        findsOneWidget,
      );
      expect(
        tester
            .getRect(
              find.byKey(const ValueKey<String>('selected-market-holding')),
            )
            .top,
        lessThan(tester.getRect(_field('Quantity')).top),
      );
      expect(
        tester
            .getRect(
              find.byKey(const ValueKey<String>('selected-market-holding')),
            )
            .left,
        tester.getRect(_field('Quantity')).left,
      );
      await _openMarketSearch(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      await _tap(tester, find.widgetWithText(TextButton, 'Close'));
      final Scaffold scaffold = tester.widget<Scaffold>(
        find.descendant(
          of: find.byType(AssetEditScreen),
          matching: find.byType(Scaffold),
        ),
      );
      expect(scaffold.bottomNavigationBar, isNotNull);
      expect(find.text('Save asset'), findsOneWidget);
      final Finder save = _saveButton;
      final Finder cancel = find.widgetWithText(OutlinedButton, 'Cancel');
      await tester.scrollUntilVisible(
        save,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(cancel, findsNothing);
      expect(save.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('holding kind tabs preserve both drafts and guard Back', (
    tester,
  ) async {
    Future<void> switchKind(String label) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      await _tap(tester, find.text(label));
    }

    await open(tester, const HoldingCreateScreen(portfolioId: 1, asset: true));
    await _enterManualTicker(tester, 'AAPL');
    await _tap(tester, _textField('Quantity'));
    await tester.enterText(_textField('Quantity'), '2');
    await switchKind('Liability / I owe');
    await tester.enterText(_textField('Outstanding amount'), '250.75');
    await _tap(tester, _textField('Name'));
    await tester.enterText(_textField('Name'), 'Example loan');
    await switchKind('Asset / I own');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('selected-market-holding')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('AAPL'), findsOneWidget);
    expect(_editableField(tester, 'Quantity').controller.text, '2');
    await switchKind('Liability / I owe');
    expect(
      _editableField(tester, 'Outstanding amount').controller.text,
      '250.75',
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byType(HoldingCreateScreen), findsOneWidget);
    expect(container.assetRepository.saved, isNull);
    expect(container.liabilityRepository.saved, isNull);
  });

  testWidgets(
    'asset footer shows 0-initialized aligned estimate, contextual hints, validation, and omits net worth preview',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await container.settingsRepository.setPreferredExchanges(<StockExchange>[
        StockExchange.us,
        StockExchange.bse,
      ]);
      seedHoldings();

      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));

      // Removed Current net worth / After this holding section & top Price pending
      expect(find.text('Current net worth'), findsNothing);
      expect(find.text('After this holding'), findsNothing);
      expect(find.text('Price pending'), findsNothing);

      // Pinned footer starts at $0 with aligned left stack and right amount
      final Finder footer = find.byType(HoldingEditorFooter);
      final Finder footerAmount = find.byKey(
        const ValueKey<String>('asset-estimated-value'),
      );
      final Finder pendingCaption = find.byKey(
        const ValueKey<String>('asset-valuation-pending-caption'),
      );
      expect(
        find.descendant(of: footer, matching: find.text('Estimated value')),
        findsOneWidget,
      );
      expect(tester.widget<Text>(footerAmount).data, '\$0');
      expect(
        tester.widget<Text>(pendingCaption).data,
        '0 × \$0 · price not fetched yet',
      );
      final Rect saveRect = tester.getRect(_saveButton);
      final Rect labelRect = tester.getRect(
        find.descendant(of: footer, matching: find.text('Estimated value')),
      );
      final Rect captionRect = tester.getRect(pendingCaption);
      final Rect amountRect = tester.getRect(footerAmount);
      expect(labelRect.left, closeTo(saveRect.left, 1));
      expect(amountRect.right, closeTo(saveRect.right, 1));
      final double copyCenterY = (labelRect.top + captionRect.bottom) / 2;
      expect(amountRect.center.dy, closeTo(copyCenterY, 2));

      // Contextual helper examples change with Exchange and Type
      expect(
        find.text('e.g. Stock, Cash, Valuables, Real estate'),
        findsOneWidget,
      );
      expect(find.text('e.g. INR, USD, EUR, GBP'), findsOneWidget);
      expect(find.text('e.g. Apple (AAPL) · NYSE / Nasdaq'), findsOneWidget);
      expect(find.text('Search Apple, or enter AAPL'), findsOneWidget);

      await _tap(tester, find.byType(StockExchangeField));
      await _tap(tester, find.text('BSE (India)').last);
      expect(
        find.text('Adds .BO automatically (e.g. RELIANCE.BO)'),
        findsOneWidget,
      );
      expect(
        find.text('Search Reliance, or enter RELIANCE.BO'),
        findsOneWidget,
      );

      // Market search sanitizes invalid chars & blocks invalid manual tickers
      await _openMarketSearch(tester);
      await tester.enterText(_dialogSearchInput, 'NoSuch Co!@#');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_dialogSearchInput).controller?.text,
        'NoSuch Co',
      );
      expect(
        find.byKey(const ValueKey<String>('use-manual-ticker')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('invalid-ticker-notice')),
        findsOneWidget,
      );
      await tester.enterText(_dialogSearchInput, '7203.T');
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('use-manual-ticker')),
        findsOneWidget,
      );
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('use-manual-ticker')),
      );

      // Quantity strips negatives/letters/extra dots, rejects 0, accepts 0.25
      await tester.enterText(_textField('Quantity'), '-12..34abc');
      await tester.pump();
      expect(_editableField(tester, 'Quantity').controller.text, '12.34');
      await tester.enterText(_textField('Quantity'), '0');
      await tester.pump();
      expect(
        find.text('Enter a positive number (decimals allowed, e.g. 0.25).'),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(_saveButton).onPressed, isNull);
      await tester.enterText(_textField('Quantity'), '0.25');
      await tester.pump();
      expect(tester.widget<FilledButton>(_saveButton).onPressed, isNotNull);

      // Liability editor also omits Current net worth / After this holding
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await open(
        tester,
        const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
      );
      expect(find.text('Current net worth'), findsNothing);
      expect(find.text('After this holding'), findsNothing);
      expect(find.text('e.g. Loan, Mortgage, Credit card'), findsOneWidget);
    },
  );

  testWidgets(
    'post-save glance is centered over the previous screen and supports Undo and Add another',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      seedHoldings();

      // 1. Add a Cash asset -> shows Asset added. + Undo addition deletes newly saved id
      await open(
        tester,
        const HoldingCreateScreen(portfolioId: 1, asset: true),
      );
      await _tap(tester, find.byType(DropdownSelector<AssetType>));
      await _tap(tester, find.text('Cash').last);
      await tester.enterText(_textField('Value'), '500');
      await tester.enterText(_textField('Name'), 'Emergency buffer');
      await _tap(tester, _saveButton);

      expect(find.byType(HoldingSavedSummaryScreen), findsOneWidget);
      expect(find.text('Asset added.'), findsOneWidget);
      expect(find.text('Emergency buffer'), findsOneWidget);
      expect(find.text('Personal'), findsOneWidget);
      expect(find.text('\$500'), findsOneWidget);
      expect(find.text('Undo this addition'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      expect(find.byType(HoldingEditorFooter), findsNothing);
      final Rect glance = tester.getRect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      expect(glance.center, const Offset(195, 422));
      expect(glance.width, lessThan(390));
      expect(glance.height, lessThan(844 * 0.85));

      await _tap(
        tester,
        find.byKey(const ValueKey<String>('undo-saved-holding')),
      );
      expect(find.byType(HoldingSavedSummaryScreen), findsNothing);
      expect(container.assetRepository.deleted, 1);

      // 2. Edit an existing asset -> shows Asset updated. + Undo update restores previousAsset, or Add another holding opens HoldingCreateScreen
      container.assetRepository.existing = const AssetEntity(
        id: 9,
        portfolioId: 1,
        type: AssetType.cash,
        name: 'Vault cash',
        currency: 'USD',
        manualValue: 300,
        createdAt: 0,
        updatedAt: 0,
      );
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 9));
      await tester.enterText(_textField('Value'), '750');
      await _tap(tester, _saveButton);

      expect(find.byType(HoldingSavedSummaryScreen), findsOneWidget);
      expect(find.text('Asset updated.'), findsOneWidget);
      expect(find.text('\$750'), findsOneWidget);
      expect(find.text('Undo this update'), findsOneWidget);

      await _tap(
        tester,
        find.byKey(const ValueKey<String>('undo-saved-holding')),
      );
      expect(container.assetRepository.saved?.manualValue, 300);
      expect(find.byType(HoldingSavedSummaryScreen), findsNothing);

      await _tap(tester, find.text('Open'));
      await tester.enterText(_textField('Value'), '750');
      await _tap(tester, _saveButton);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('add-another-holding')),
      );
      expect(find.text('What would you like to add?'), findsOneWidget);
      await _tap(tester, find.text('A liability'));
      expect(find.byType(HoldingCreateScreen), findsOneWidget);
      expect(find.text('Add liability'), findsOneWidget);
      await _tap(tester, find.byTooltip('Back'));
      expect(find.text('Open'), findsOneWidget);
      expect(find.byType(HoldingSavedSummaryScreen), findsNothing);
    },
  );

  testWidgets(
    'liability save glance keeps balances private at large text sizes',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await container.settingsRepository.setHideBalances(true);
      await tester.pumpWidget(
        _app(
          container,
          const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
          textScale: 1.5,
        ),
      );
      await _tap(tester, find.text('Open'));
      await _tap(tester, _textField('Outstanding amount'));
      await tester.enterText(_textField('Outstanding amount'), '271');
      await _tap(tester, _textField('Name'));
      await tester.enterText(_textField('Name'), 'Private loan');
      await _tap(tester, _saveButton);
      expect(find.text('Liability added.'), findsOneWidget);
      expect(find.text('Private loan'), findsOneWidget);
      expect(find.text(CurrencyUtil.masked('USD')), findsOneWidget);
      expect(find.text('\$271'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(HoldingSavedSummaryScreen), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    },
  );

  testWidgets(
    'one theme choice maps Dark to Midnight and omits Dynamic color and language subtitle',
    (WidgetTester tester) async {
      await open(tester, SettingsScreen(onClose: () {}));
      await _tap(tester, find.text('Appearance'));
      expect(find.text('Dynamic color'), findsNothing);
      expect(find.text('Use device language'), findsNothing);
      expect(find.text('App theme'), findsNothing);
      expect(find.text('Light / dark'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<AppThemeMode>(AppThemeMode.dark)),
      );
      await tester.pumpAndSettle();
      expect(container.settingsRepository.current.appTheme, AppTheme.midnight);
      expect(
        container.settingsRepository.current.appearanceMode,
        AppThemeMode.dark,
      );
      await tester.tap(
        find.byKey(const ValueKey<AppThemeMode>(AppThemeMode.light)),
      );
      await tester.pumpAndSettle();
      expect(
        container.settingsRepository.current.appearanceMode,
        AppThemeMode.light,
      );
    },
  );

  testWidgets('Sage Polish and Liquid Glass keep appearance mode independent', (
    tester,
  ) async {
    await container.settingsRepository.setAppearanceMode(AppThemeMode.dark);
    await open(tester, SettingsScreen(onClose: () {}));
    await _tap(tester, find.text('Appearance'));
    expect(find.text('Theme style'), findsOneWidget);
    for (final (AppTheme style, String label) in [
      (AppTheme.sculpted, 'Sculpted'),
      (AppTheme.liquidGlass, 'Liquid Glass'),
      (AppTheme.classic, 'Sage Polish'),
    ]) {
      await _tap(tester, find.text('Theme style'));
      final Finder choice = find.descendant(
        of: find.byType(Dialog),
        matching: find.text(label),
      );
      expect(choice, findsOneWidget);
      await _tap(tester, choice);
      expect(container.settingsRepository.current.themeStyle, style);
      expect(
        container.settingsRepository.current.appearanceMode,
        AppThemeMode.dark,
      );
      expect(find.text('Light or Midnight dark'), findsNothing);
    }
  });

  testWidgets(
    'OLED Dark uses a true black canvas and retains each theme style',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(420, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dispatcher = tester.binding.platformDispatcher;
      dispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      addTearDown(dispatcher.clearTextScaleFactorTestValue);
      final SettingsRepository settings = container.settingsRepository;
      await settings.setLastSeenVersion(AppReleaseNotes.currentVersion);
      await settings.setAppearanceMode(AppThemeMode.dark);
      await tester.pumpWidget(
        AppScope(container: container, child: const app.OkanzoApp()),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Settings'));
      await _tap(tester, find.text('Appearance'));
      dispatcher.textScaleFactorTestValue = 1.5;
      await tester.pumpAndSettle();
      final Finder oled = find.text('OLED Dark');
      expect(oled, findsOneWidget);
      await _tap(tester, oled);

      final Finder canvasGlows = find.descendant(
        of: find.byType(AppThemeBackground),
        matching: find.byWidgetPredicate(
          (Widget widget) => switch (widget) {
            DecoratedBox(
              decoration: BoxDecoration(gradient: RadialGradient()),
            ) =>
              true,
            _ => false,
          },
        ),
      );
      for (final (AppTheme style, Color accent) in [
        (AppTheme.classic, const Color(0xFFC1E1BD)),
        (AppTheme.sculpted, const Color(0xFFC7E4BE)),
        (AppTheme.liquidGlass, const Color(0xFFBCE1CA)),
      ]) {
        await settings.setAppTheme(style);
        await tester.pumpAndSettle();
        final ThemeData theme = Theme.of(tester.element(oled));
        expect(theme.brightness, Brightness.dark);
        expect(theme.scaffoldBackgroundColor, Colors.black);
        expect(theme.colorScheme.surface, Colors.black);
        expect(theme.colorScheme.primary, accent);
        expect(theme.cardTheme.color, isNot(Colors.black));
        expect(canvasGlows, findsNothing);
      }

      await _tap(tester, find.text('System'));
      expect(Theme.of(tester.element(oled)).brightness, Brightness.light);
      dispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(oled)).colorScheme.surface,
        const Color(0xFF152622),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('custom Settings dialogs lift above the OLED canvas', (
    WidgetTester tester,
  ) async {
    final SettingsRepository settings = container.settingsRepository;
    await settings.setLastSeenVersion(AppReleaseNotes.currentVersion);
    await settings.setAppearanceMode(AppThemeMode.dark);
    await tester.pumpWidget(
      AppScope(container: container, child: const app.OkanzoApp()),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('Settings'));
    await _tap(tester, find.text('Appearance'));

    Future<void> checkDialog(
      String trigger, {
      required Color background,
      required Color barrier,
    }) async {
      await _tap(tester, find.text(trigger));
      final Finder dialog = find.byType(AlertDialog);
      expect(tester.widget<AlertDialog>(dialog).backgroundColor, background);
      expect(ModalRoute.of(tester.element(dialog))!.barrierColor, barrier);
      Navigator.of(tester.element(dialog)).pop();
      await tester.pumpAndSettle();
    }

    await checkDialog(
      'Theme style',
      background: const Color(0xFF172220),
      barrier: const Color(0xAA10231B),
    );
    await _tap(tester, find.text('OLED Dark'));
    for (final (AppTheme style, Color surface) in [
      (AppTheme.classic, const Color(0xFF151817)),
      (AppTheme.sculpted, const Color(0xFF151817)),
      (AppTheme.liquidGlass, const Color(0xFF1C2723)),
    ]) {
      await settings.setAppTheme(style);
      await tester.pumpAndSettle();
      await checkDialog(
        'Theme style',
        background: style == AppTheme.liquidGlass
            ? surface.withValues(alpha: .90)
            : surface,
        barrier: const Color(0xAA000000),
      );
      await checkDialog(
        'App language',
        background: surface,
        barrier: const Color(0xAA000000),
      );
    }
  });

  for (final (AppTheme style, Locale locale, Brightness brightness)
      in <(AppTheme, Locale, Brightness)>[
        (AppTheme.sculpted, const Locale('de'), Brightness.light),
        (AppTheme.liquidGlass, const Locale('ar'), Brightness.dark),
      ]) {
    testWidgets('$style chooser supports narrow localized large text', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await container.settingsRepository.setAppTheme(style);
      final AppLocalizations strings = AppLocalizations(locale);
      await tester.pumpWidget(
        _app(
          container,
          SettingsScreen(onClose: () {}),
          locale: locale,
          textScale: 2,
          brightness: brightness,
          appTheme: style,
        ),
      );
      await _tap(tester, find.text('Open'));
      await _tap(tester, find.text(strings.text('Appearance')));
      await _tap(tester, find.text(strings.text('Theme style')));
      final AppTheme next = style == AppTheme.sculpted
          ? AppTheme.liquidGlass
          : AppTheme.sculpted;
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(strings.text(next.displayName)),
        ),
      );
      expect(container.settingsRepository.current.themeStyle, next);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('theme style save failure keeps the current choice visible', (
    WidgetTester tester,
  ) async {
    final failing = _FailingThemeRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(failing.dispose);
    await tester.pumpWidget(
      _app(_Container(failing), SettingsScreen(onClose: () {})),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Appearance'));
    expect(find.text('Theme style'), findsOneWidget);
    await _tap(tester, find.text('Theme style'));
    await _tap(
      tester,
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Liquid Glass'),
      ),
    );
    expect(find.textContaining("Couldn't save theme:"), findsOneWidget);
    expect(failing.current.themeStyle, AppTheme.classic);
  });

  for (final (AppTheme from, AppTheme to) in <(AppTheme, AppTheme)>[
    (AppTheme.classic, AppTheme.liquidGlass),
    (AppTheme.liquidGlass, AppTheme.sculpted),
  ]) {
    testWidgets('$from to $to after locking keeps the pushed draft', (
      WidgetTester tester,
    ) async {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString('app_theme', from.storageName);
      final settings = _DelayedThemeRepository(preferences);
      addTearDown(settings.dispose);
      final delayedContainer = _Container(settings);
      await settings.setLastSeenVersion(AppReleaseNotes.currentVersion);
      await tester.pumpWidget(
        AppScope(container: delayedContainer, child: const app.OkanzoApp()),
      );
      await tester.pumpAndSettle();
      const Key draftKey = ValueKey<String>('retained-theme-draft');
      unawaited(
        Navigator.of(tester.element(find.byType(HomeScreen))).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: TextField(key: draftKey)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(draftKey), 'Unsaved holding');
      final Future<void> save = settings.setAppTheme(to);
      try {
        delayedContainer.appLock.lock();
        await settings.setAppLockEnabled(true);
        await tester.pumpAndSettle();
        expect(find.byType(LockScreen), findsOneWidget);

        settings.releaseThemeSave.complete();
        await save;
        await tester.pumpAndSettle();
        expect(find.byType(LockScreen), findsOneWidget);
        delayedContainer.appLock.markUnlocked();
        await tester.pumpAndSettle();

        expect(find.byKey(draftKey), findsOneWidget);
        expect(find.text('Unsaved holding'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        if (!settings.releaseThemeSave.isCompleted) {
          settings.releaseThemeSave.complete();
        }
        await save;
      }
    });
  }

  for (final AppTheme style in <AppTheme>[
    AppTheme.sculpted,
    AppTheme.liquidGlass,
  ]) {
    testWidgets('$style hides the shell when app lock is enabled', (
      WidgetTester tester,
    ) async {
      await container.settingsRepository.setAppTheme(style);
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );
      await tester.pumpWidget(
        AppScope(container: container, child: const app.OkanzoApp()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('net-worth-headline')),
        findsOneWidget,
      );

      container.appLock.lock();
      await container.settingsRepository.setAppLockEnabled(true);
      await tester.pumpAndSettle();

      expect(find.byType(LockScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('net-worth-headline')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('$style remains selected as the actual app follows System', (
      WidgetTester tester,
    ) async {
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );
      await container.settingsRepository.setAppTheme(style);
      await container.settingsRepository.setAppearanceMode(AppThemeMode.system);
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.light;
      await tester.pumpWidget(
        AppScope(container: container, child: const app.OkanzoApp()),
      );
      await tester.pumpAndSettle();
      ThemeData currentTheme() =>
          Theme.of(tester.element(find.byType(HomeScreen)));
      expect(currentTheme().brightness, Brightness.light);
      expect(currentTheme().extension<AppStyle>()?.appTheme, style);
      expect(
        currentTheme().colorScheme.surface.computeLuminance(),
        lessThan(lightColors.surface.computeLuminance()),
      );

      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.dark;
      await tester.pumpAndSettle();
      expect(currentTheme().brightness, Brightness.dark);
      expect(currentTheme().extension<AppStyle>()?.appTheme, style);

      await container.settingsRepository.setAppearanceMode(AppThemeMode.light);
      await tester.pumpAndSettle();
      expect(currentTheme().brightness, Brightness.light);
      expect(currentTheme().extension<AppStyle>()?.appTheme, style);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'the actual app follows System with light and Midnight dark variants',
    (WidgetTester tester) async {
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );
      await container.settingsRepository.setAppearanceMode(AppThemeMode.system);
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.light;
      await tester.pumpWidget(
        AppScope(container: container, child: const app.OkanzoApp()),
      );
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(HomeScreen))).brightness,
        Brightness.light,
      );
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.dark;
      await tester.pumpAndSettle();
      final ThemeData dark = Theme.of(tester.element(find.byType(HomeScreen)));
      expect(dark.brightness, Brightness.dark);
      expect(dark.colorScheme.surface, const Color(0xFF172220));
      expect(dark.extension<AppStyle>(), AppStyle.midnight);
      await container.settingsRepository.setAppearanceMode(AppThemeMode.light);
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(HomeScreen))).brightness,
        Brightness.light,
      );
      await container.settingsRepository.setAppearanceMode(AppThemeMode.dark);
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.light;
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(HomeScreen))).extension<AppStyle>(),
        AppStyle.midnight,
      );
    },
  );

  testWidgets('theme save failures remain visible in the chooser', (
    WidgetTester tester,
  ) async {
    final failing = _FailingAppearanceRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(failing.dispose);
    await tester.pumpWidget(
      _app(_Container(failing), SettingsScreen(onClose: () {})),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Appearance'));
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey<AppThemeMode>(AppThemeMode.dark)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining("Couldn't save theme:"), findsOneWidget);
    expect(failing.current.appearanceMode, AppThemeMode.system);
  });

  for (final Locale locale in <Locale>[
    const Locale('en'),
    const Locale('ar'),
  ]) {
    testWidgets(
      'home amount columns align for short, long and hidden values in $locale',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await container.settingsRepository.setBaseCurrency('USD');
        container.assetRepository.items = const <AssetEntity>[
          AssetEntity(
            id: 1,
            portfolioId: 1,
            type: AssetType.stock,
            name: 'Shares',
            currency: 'USD',
            quantity: 12,
            lastPrice: 322,
            symbol: 'AAPL',
            createdAt: 0,
            updatedAt: 0,
          ),
          AssetEntity(
            id: 2,
            portfolioId: 1,
            type: AssetType.cash,
            name: 'Savings',
            currency: 'USD',
            manualValue: 1234567,
            createdAt: 0,
            updatedAt: 0,
          ),
          AssetEntity(
            id: 3,
            portfolioId: 1,
            type: AssetType.gold,
            name: 'Gold',
            currency: 'USD',
            quantity: 2,
            pricePerUnit: 100,
            createdAt: 0,
            updatedAt: 0,
          ),
        ];
        container.liabilityRepository.items = const <LiabilityEntity>[
          LiabilityEntity(
            id: 1,
            portfolioId: 1,
            type: LiabilityType.loan,
            name: 'Loan',
            currency: 'USD',
            amount: 4200,
            createdAt: 0,
            updatedAt: 0,
          ),
          LiabilityEntity(
            id: 2,
            portfolioId: 1,
            type: LiabilityType.creditCard,
            name: 'Card',
            currency: 'USD',
            amount: 50,
            createdAt: 0,
            updatedAt: 0,
          ),
        ];
        final strings = AppLocalizations(locale);
        await tester.pumpWidget(
          _app(
            container,
            HomeScreen(
              onOpenAssetEditor: (_, _) {},
              onOpenLiabilityEditor: (_, _) {},
              onManagePortfolios: () {},
              onOpenSettings: () {},
            ),
            locale: locale,
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        List<Text> amountWidgets() {
          final Set<String> labels = <String>{
            strings.text('Expand'),
            strings.text('Collapse'),
            strings.text('Drag to reorder'),
          };
          final Iterable<Element> icons = find
              .byWidgetPredicate(
                (Widget widget) =>
                    widget is Icon && labels.contains(widget.semanticLabel),
              )
              .evaluate();
          final List<Text> results = <Text>[];
          final Set<Row> seenRows = <Row>{};
          for (final Element iconElement in icons) {
            final Finder rowFinder = find.ancestor(
              of: find.byElementPredicate((Element e) => e == iconElement),
              matching: find.byType(Row),
            );
            if (rowFinder.evaluate().isEmpty) continue;
            final Row row = tester.widget<Row>(rowFinder.first);
            if (!seenRows.add(row)) continue;
            final Iterable<Text> texts = tester.widgetList<Text>(
              find.descendant(
                of: rowFinder.first,
                matching: find.byWidgetPredicate(
                  (Widget w) => w is Text && w.textAlign == TextAlign.end,
                ),
              ),
            );
            results.addAll(texts);
          }
          return results;
        }

        double? alignedEdge;
        void checkColumns() {
          final amounts = amountWidgets();
          expect(amounts.length, greaterThanOrEqualTo(2));
          final Rect first = tester.getRect(find.byWidget(amounts.first));
          alignedEdge ??= locale.languageCode == 'ar'
              ? first.left
              : first.right;
          for (final Text amount in amounts) {
            final Rect bounds = tester.getRect(find.byWidget(amount));
            expect(amount.textAlign, TextAlign.end);
            expect(
              locale.languageCode == 'ar' ? bounds.left : bounds.right,
              closeTo(alignedEdge!, 0.01),
            );
          }
        }

        checkColumns();
        await _tap(tester, find.text(strings.text('Cash')));
        checkColumns();
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('home-liabilities-tab')),
        );
        await _tap(tester, find.text(strings.text('Loan')));
        checkColumns();
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('home-assets-tab')),
        );
        checkColumns();
        await _tap(tester, find.byTooltip(strings.text('Hide balances')));
        await tester.pumpAndSettle();
        checkColumns();
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('home-liabilities-tab')),
        );
        checkColumns();
        await _tap(
          tester,
          find.byKey(const ValueKey<String>('home-liabilities-tab')),
        );
        checkColumns();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('data actions remain accessible inside their category', (
    WidgetTester tester,
  ) async {
    await open(tester, SettingsScreen(onClose: () {}));
    await _tap(tester, find.text('Data'));
    await _tap(tester, find.byTooltip('Refresh rates'));
    expect(container.fxRepository.refreshes, 1);
    expect(find.text('Exchange rates updated'), findsOneWidget);
    await _tap(tester, find.text('Export portfolios'));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('1 portfolio selected'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('Confirm password'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Import portfolios'))
          .onTap,
      isNotNull,
    );
  });

  testWidgets('quiet export dialog preserves edits when changing portfolios', (
    WidgetTester tester,
  ) async {
    container.portfolioRepository.items = const <PortfolioEntity>[
      PortfolioEntity(
        id: 1,
        name: 'Personal',
        isDefault: true,
        createdAt: 0,
        updatedAt: 0,
      ),
      PortfolioEntity(id: 2, name: 'Investments', createdAt: 0, updatedAt: 0),
      PortfolioEntity(id: 3, name: 'Long-term', createdAt: 0, updatedAt: 0),
    ];
    await open(tester, SettingsScreen(onClose: () {}));
    await _tap(tester, find.text('Data'));
    await _tap(tester, find.text('Export portfolios'));

    expect(find.text('All 3 portfolios'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    final Finder password = find.widgetWithText(TextField, 'Password');
    final Finder confirmation = find.widgetWithText(
      TextField,
      'Confirm password',
    );
    await tester.enterText(password, 'demo');
    await tester.enterText(confirmation, 'demo');
    await _tap(tester, find.text('Change'));
    await _tap(tester, find.widgetWithText(CheckboxListTile, 'Investments'));
    expect(find.text('2 portfolios selected'), findsOneWidget);
    await _tap(tester, find.text('Done'));
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(tester.widget<TextField>(password).controller!.text, 'demo');
    expect(tester.widget<TextField>(confirmation).controller!.text, 'demo');

    await _tap(tester, find.byTooltip('Show password').first);
    expect(tester.widget<TextField>(password).obscureText, isFalse);
    expect(tester.widget<TextField>(confirmation).obscureText, isFalse);
    await _tap(tester, find.widgetWithText(FilledButton, 'Export'));
    expect(container.backupRepository.exportedIds, <int>[1, 3]);
    expect(container.backupRepository.exportPassword, 'demo');
    expect(find.text('Exported 2 portfolio(s)'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('quiet export dialog validates collapsed selections', (
    WidgetTester tester,
  ) async {
    await open(tester, SettingsScreen(onClose: () {}));
    await _tap(tester, find.text('Data'));
    await _tap(tester, find.text('Export portfolios'));
    final Finder export = find.widgetWithText(FilledButton, 'Export');
    final Finder password = find.widgetWithText(TextField, 'Password');
    final Finder confirmation = find.widgetWithText(
      TextField,
      'Confirm password',
    );
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    await tester.enterText(password, 'abc');
    await tester.enterText(confirmation, 'abc');
    await tester.pumpAndSettle();
    expect(find.text('Use at least 4 characters'), findsOneWidget);
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    await tester.enterText(password, 'abcd');
    await tester.pumpAndSettle();
    expect(find.text("Passwords don't match"), findsOneWidget);
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    await tester.enterText(confirmation, 'abcd');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(export).onPressed, isNotNull);

    await _tap(tester, find.text('Change'));
    await _tap(tester, find.text('Clear all'));
    await _tap(tester, find.text('Done'));
    expect(find.text('0 portfolios selected'), findsOneWidget);
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    await _tap(tester, find.text('Change'));
    await _tap(tester, find.text('Select all'));
    await _tap(tester, find.text('Done'));
    expect(find.text('1 portfolio selected'), findsOneWidget);
    expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Cancel'));
    expect(container.backupRepository.exportedIds, isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (Locale locale, AppTheme appTheme, Brightness brightness)
      in <(Locale, AppTheme, Brightness)>[
        (const Locale('de'), AppTheme.classic, Brightness.light),
        (const Locale('ar'), AppTheme.midnight, Brightness.dark),
      ]) {
    testWidgets(
      'quiet export dialog keeps long selections and password accessible at large text in $locale',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        container.portfolioRepository.items = List<PortfolioEntity>.generate(
          12,
          (int index) => PortfolioEntity(
            id: index + 1,
            name: 'Long-term investments for family and retirement $index',
            isDefault: index == 0,
            createdAt: 0,
            updatedAt: 0,
          ),
        );
        final AppLocalizations strings = AppLocalizations(locale);
        await tester.pumpWidget(
          _app(
            container,
            SettingsScreen(onClose: () {}),
            locale: locale,
            textScale: 2,
            appTheme: appTheme,
            brightness: brightness,
          ),
        );
        await _tap(tester, find.text('Open'));
        await _tap(tester, find.text(strings.text('Data')));
        await _tap(tester, find.text(strings.text('Export portfolios')));
        await _tap(tester, find.text(strings.text('Change')));
        await _tap(
          tester,
          find.widgetWithText(
            CheckboxListTile,
            'Long-term investments for family and retirement 11',
          ),
        );
        await _tap(tester, find.text(strings.text('Done')));
        expect(find.byType(CheckboxListTile), findsNothing);
        expect(
          find.text(
            strings
                .text('{count} portfolios selected')
                .replaceAll('{count}', '11'),
          ),
          findsOneWidget,
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        final Finder password = find.widgetWithText(
          TextField,
          strings.text('Password'),
        );
        final Finder confirmation = find.widgetWithText(
          TextField,
          strings.text('Confirm password'),
        );
        expect(
          tester.widget<TextField>(password).textInputAction,
          TextInputAction.next,
        );
        await tester.enterText(password, 'demo');
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
        tester.testTextInput.enterText('demo');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(confirmation).controller!.text, 'demo');
        final Finder export = find.widgetWithText(
          FilledButton,
          strings.text('Export'),
        );
        await tester.ensureVisible(export);
        expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
        expect(
          Directionality.of(tester.element(find.byType(AlertDialog))),
          locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        );
        await _tap(
          tester,
          find.widgetWithText(OutlinedButton, strings.text('Cancel')),
        );
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('base currency and app lock remain persistent settings', (
    WidgetTester tester,
  ) async {
    container.authenticator.result = BiometricResult.success;
    await container.settingsRepository.setAppLockEnabled(true);
    await open(tester, SettingsScreen(onClose: () {}));
    await _tap(tester, find.text('Currency'));
    await _tap(tester, find.text('Base currency'));
    await tester.tap(find.text('EUR — Euro'));
    await tester.pumpAndSettle();
    expect(container.settingsRepository.current.baseCurrency, 'EUR');
    await _tap(tester, find.byTooltip('Back'));
    await _tap(tester, find.text('Security'));
    await _tap(tester, find.text('App lock'));
    expect(container.settingsRepository.current.appLockEnabled, isFalse);
    final SettingsRepository reopened = SettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(reopened.dispose);
    expect(reopened.current.baseCurrency, 'EUR');
    expect(reopened.current.appLockEnabled, isFalse);
  });

  for (final AssetType type in AssetType.values.where(
    (type) => type.isMarketLinked,
  )) {
    testWidgets(
      '${type.name} shows fetch without automatic-price helper text',
      (WidgetTester tester) async {
        await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
        tester
            .widget<DropdownSelector<AssetType>>(
              find.byType(DropdownSelector<AssetType>),
            )
            .onSelected(type);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          _field('Custom name (optional)'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Fetch latest price'), findsOneWidget);
        expect(
          find.text('Price is fetched automatically on save when online.'),
          findsNothing,
        );
        expect(find.text('Search Yahoo Finance'), findsNothing);
        expect(find.text('Uses fetched name if left blank'), findsNothing);
        expect(_textField('Custom name (optional)'), findsNothing);
        expect(
          find.descendant(
            of: _field('Custom name (optional)'),
            matching: find.byIcon(Icons.edit_outlined),
          ),
          findsOneWidget,
        );
        await _tap(tester, _customNameToggle);
        expect(
          find.descendant(
            of: _field('Custom name (optional)'),
            matching: find.byIcon(Icons.remove),
          ),
          findsOneWidget,
        );
        final TextField customNameField = tester.widget<TextField>(
          find.descendant(
            of: _field('Custom name (optional)'),
            matching: find.byType(TextField),
          ),
        );
        expect(customNameField.decoration?.hintText, type.nameExample);
        expect(customNameField.decoration?.helperText, isNull);
        expect(customNameField.style?.fontSize, 16);
      },
    );
  }

  testWidgets('asset and liability fields use readable label and input sizes', (
    WidgetTester tester,
  ) async {
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    final ColorScheme assetColors = Theme.of(
      tester.element(find.byType(AssetEditScreen)),
    ).colorScheme;
    final Material triggerBox = tester.widget<Material>(
      find.byKey(const ValueKey<String>('market-search-trigger')),
    );
    expect(
      (triggerBox.shape! as RoundedRectangleBorder).side.color,
      assetColors.outline,
    );
    final TextField quantityInput = tester.widget<TextField>(
      find.descendant(of: _field('Quantity'), matching: find.byType(TextField)),
    );
    expect(
      (quantityInput.decoration?.enabledBorder as OutlineInputBorder?)
          ?.borderSide
          .color,
      assetColors.outline,
    );
    expect(quantityInput.style?.fontSize, 16);
    await _openMarketSearch(tester);
    final TextField dialogInput = tester.widget<TextField>(_dialogSearchInput);
    expect(dialogInput.decoration?.hintText, 'e.g. Apple or AAPL');
    expect(dialogInput.style?.fontSize, 16);
    await _tap(tester, find.widgetWithText(TextButton, 'Close'));
    final ThemeData assetTheme = Theme.of(
      tester.element(find.byType(AssetEditScreen)),
    );
    final TextStyle? floatingLabel = WidgetStateProperty.resolveAs(
      assetTheme.inputDecorationTheme.floatingLabelStyle,
      const <WidgetState>{},
    );
    expect(floatingLabel!.fontSize! * 0.75, 14);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await open(
      tester,
      const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
    );
    final TextField liabilityName = tester.widget<TextField>(
      find.descendant(of: _field('Name'), matching: find.byType(TextField)),
    );
    expect(liabilityName.style?.fontSize, 16);
  });

  testWidgets('asset selectors and Next skip filled required fields', (
    WidgetTester tester,
  ) async {
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    await _tap(tester, find.byType(DropdownSelector<AssetType>));
    await _tap(tester, find.text('Cash').last);
    expect(_editableField(tester, 'Value').focusNode.hasFocus, isTrue);
    await tester.enterText(_textField('Value'), '100');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(_editableField(tester, 'Name').focusNode.hasFocus, isTrue);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _tap(tester, find.byType(CurrencySelector));
    await _tap(tester, find.text('EUR — Euro'));
    expect(_editableField(tester, 'Name').focusNode.hasFocus, isTrue);
    await tester.enterText(_textField('Name'), 'Savings');
    expect(
      tester.widget<TextField>(_textField('Name')).textInputAction,
      TextInputAction.done,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(container.assetRepository.saved, isNull);

    await _tap(tester, find.byType(DropdownSelector<AssetType>));
    await _tap(tester, find.text('Valuables').last);
    await _tap(tester, find.text('Gold'));
    await _tap(tester, find.text('22K'));
    expect(_editableField(tester, 'Name').controller.text, 'Savings');
    final weight = _textField('Weight (grams)');
    await _tap(tester, _field('Weight (grams)'));
    await tester.enterText(weight, '2');
    await tester.enterText(_textField('Price per gram'), '12.75');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(container.assetRepository.saved, isNull);
  });

  for (final bool selectListing in <bool>[false, true]) {
    testWidgets(
      '${selectListing ? 'selecting a listing' : 'submitting a ticker'} focuses quantity then dismisses without saving',
      (WidgetTester tester) async {
        container.stockSearchService.matches = const <StockSearchResult>[
          StockSearchResult(
            symbol: 'AAPL',
            name: 'Apple Inc.',
            exchange: 'NASDAQ',
          ),
        ];
        await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
        await _openMarketSearch(tester);
        await tester.enterText(_dialogSearchInput, 'AAPL');
        if (selectListing) {
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          await _tap(
            tester,
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Apple Inc.'),
            ),
          );
        } else {
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await tester.pumpAndSettle();
        }
        expect(_editableField(tester, 'Quantity').focusNode.hasFocus, isTrue);
        await tester.enterText(_textField('Quantity'), '5');
        expect(
          tester.widget<TextField>(_textField('Quantity')).textInputAction,
          TextInputAction.done,
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(container.assetRepository.saved, isNull);
        await tester.scrollUntilVisible(
          _field('Custom name (optional)'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(_textField('Custom name (optional)'), findsNothing);
        await _tap(tester, _customNameToggle);
        expect(
          _editableField(tester, 'Custom name (optional)').controller.text,
          isEmpty,
        );
      },
    );
  }

  for (final AssetType type in AssetType.values.where(
    (AssetType type) => type.isMarketLinked,
  )) {
    testWidgets('${type.displayName} focuses the picker before quantity', (
      WidgetTester tester,
    ) async {
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
      await _tap(tester, find.byType(DropdownSelector<AssetType>));
      await _tap(tester, find.widgetWithText(ListTile, type.displayName));
      final Finder market = find.byType(StockSearchField);
      final FocusNode pickerFocus = tester
          .widget<StockSearchField>(market)
          .focusNode!;
      expect(pickerFocus.hasPrimaryFocus, isTrue);
      expect(_editableField(tester, 'Quantity').focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: _dialogSearchInput,
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      await _tap(tester, find.widgetWithText(TextButton, 'Close'));
      expect(pickerFocus.hasPrimaryFocus, isTrue);

      await _tap(tester, find.byType(CurrencySelector));
      await _tap(tester, find.text('EUR — Euro'));
      expect(pickerFocus.hasPrimaryFocus, isTrue);
      await _openMarketSearch(tester);
      await tester.enterText(
        _dialogSearchInput,
        type == AssetType.crypto ? 'BTC-USD' : 'AAPL',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(_editableField(tester, 'Quantity').focusNode.hasFocus, isTrue);
      expect(container.assetRepository.saved, isNull);
    });
  }

  testWidgets('metals focus purity, then Name before weight', (
    WidgetTester tester,
  ) async {
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    await _tap(tester, find.byType(DropdownSelector<AssetType>));
    await _tap(tester, find.widgetWithText(ListTile, 'Valuables'));
    expect(
      find.widgetWithText(AlertDialog, 'Choose a precious item'),
      findsOneWidget,
    );
    await _tap(tester, find.widgetWithText(ListTile, 'Gold'));
    expect(find.text('Choose karat'), findsWidgets);
    await _tap(tester, find.widgetWithText(ListTile, '22K'));
    expect(_editableField(tester, 'Name').focusNode.hasFocus, isTrue);
    await tester.enterText(_textField('Name'), 'Family gold');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(_editableField(tester, 'Weight (grams)').focusNode.hasFocus, isTrue);
  });

  for (final LiabilityType type in LiabilityType.values) {
    testWidgets('${type.displayName} focuses amount, then Name', (
      WidgetTester tester,
    ) async {
      Future<void> selectType() async {
        await _tap(tester, find.byType(DropdownSelector<LiabilityType>));
        await tester.enterText(_dialogSearchInput, type.displayName);
        await tester.pumpAndSettle();
        await _tap(tester, find.widgetWithText(ListTile, type.displayName));
      }

      await open(
        tester,
        const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
      );
      await selectType();
      expect(
        _editableField(tester, 'Outstanding amount').focusNode.hasFocus,
        isTrue,
      );
      final Finder preview = find.byKey(
        const ValueKey<String>('liability-outstanding-amount'),
      );
      expect(
        find.descendant(
          of: find.byType(HoldingEditorFooter),
          matching: find.text('Outstanding amount'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<Text>(preview).data, CurrencyUtil.format(0, 'USD'));
      expect(
        tester.getBottomRight(preview).dy,
        lessThan(tester.getTopRight(_saveButton).dy),
      );
      await tester.enterText(_textField('Outstanding amount'), '1200');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(_editableField(tester, 'Name').focusNode.hasFocus, isTrue);
      expect(
        tester.widget<Text>(preview).data,
        CurrencyUtil.format(1200, 'USD'),
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await selectType();
      expect(_editableField(tester, 'Name').focusNode.hasFocus, isTrue);
      await tester.enterText(_textField('Name'), 'Home loan');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(container.liabilityRepository.saved, isNull);
    });
  }

  for (final bool dark in <bool>[false, true]) {
    testWidgets(
      '${dark ? 'Midnight' : 'Light'} field labels stand out from name previews',
      (WidgetTester tester) async {
        container.assetRepository.existing = const AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.stock,
          name: 'Example company',
          currency: 'USD',
          quantity: 2,
          symbol: 'AAPL',
          lastPrice: 100,
          createdAt: 0,
          updatedAt: 0,
        );
        await tester.pumpWidget(
          _app(
            container,
            const AssetEditScreen(portfolioId: 1, assetId: 1),
            brightness: dark ? Brightness.dark : Brightness.light,
            appTheme: dark ? AppTheme.midnight : AppTheme.classic,
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          _field('Custom name (optional)'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(_textField('Custom name (optional)'), findsNothing);
        await _tap(tester, _customNameToggle);

        TextStyle renderedStyle(String text) => tester
            .widget<RichText>(
              find.descendant(
                of: find.descendant(
                  of: _field('Custom name (optional)'),
                  matching: find.text(text),
                ),
                matching: find.byType(RichText),
              ),
            )
            .text
            .style!;

        final ColorScheme colors = Theme.of(
          tester.element(_field('Custom name (optional)')),
        ).colorScheme;
        final TextStyle label = renderedStyle('Custom name (optional)');
        final TextStyle preview = renderedStyle('Example company');
        expect(label.color, colors.onSurface);
        expect(label.fontWeight, FontWeight.w500);
        expect(preview.color, colors.onSurfaceVariant);
        expect(preview.fontWeight, FontWeight.w400);
        expect(label.color, isNot(preview.color));

        final Finder input = find.descendant(
          of: _field('Custom name (optional)'),
          matching: find.byType(TextField),
        );
        await _tap(tester, input);
        expect(renderedStyle('Custom name (optional)').color, colors.onSurface);
        expect(renderedStyle('Example company').color, colors.onSurfaceVariant);
        await tester.enterText(input, 'My shares');
        await tester.pumpAndSettle();
        final EditableText entered = tester.widget<EditableText>(
          find.descendant(of: input, matching: find.byType(EditableText)),
        );
        expect(entered.style.color, colors.onSurface);
        expect(entered.controller.text, 'My shares');
        expect(find.text('Notes (optional)'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'editing a market asset with customName opens Custom name automatically and omits footer portfolio summary',
    (WidgetTester tester) async {
      container.assetRepository.existing = const AssetEntity(
        id: 7,
        portfolioId: 1,
        type: AssetType.stock,
        name: 'Apple Inc.',
        customName: 'Retirement shares',
        currency: 'USD',
        quantity: 4,
        symbol: 'AAPL',
        lastPrice: 200,
        createdAt: 0,
        updatedAt: 0,
      );
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 7));
      expect(
        find.descendant(
          of: find.byType(HoldingEditorFooter),
          matching: find.byType(HoldingPortfolioLabel),
        ),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        _field('Custom name (optional)'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(_textField('Custom name (optional)'), findsOneWidget);
      expect(
        _editableField(tester, 'Custom name (optional)').controller.text,
        'Retirement shares',
      );
    },
  );

  for (final (bool prominent, double textScale) layout in <(bool, double)>[
    (false, 1),
    (true, 1),
    (false, 1.5),
  ]) {
    testWidgets('field label and input offsets are independent at $layout', (
      WidgetTester tester,
    ) async {
      final (bool prominent, double textScale) = layout;
      final Locale locale = Locale(textScale > 1 ? 'ar' : 'en');
      final String label = AppLocalizations(locale).text('Name');
      final TextEditingController reference = TextEditingController();
      final TextEditingController current = TextEditingController();
      addTearDown(reference.dispose);
      addTearDown(current.dispose);

      await tester.pumpWidget(
        _app(
          container,
          Scaffold(
            body: Builder(
              builder: (BuildContext context) => Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const ValueKey<String>('reference-offset-field'),
                        controller: reference,
                        style: prominent
                            ? Theme.of(context).textTheme.displaySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  )
                            : Theme.of(context).textTheme.bodyLarge,
                        decoration: InputDecoration(
                          labelText: label,
                          hintText: 'Example',
                          contentPadding: prominent
                              ? EdgeInsets.zero
                              : const EdgeInsets.only(top: 22, bottom: 6),
                          border: prominent ? InputBorder.none : null,
                          enabledBorder: prominent ? InputBorder.none : null,
                          focusedBorder: prominent ? InputBorder.none : null,
                        ),
                      ),
                    ),
                    Expanded(
                      child: LabeledTextField(
                        key: const ValueKey<String>('current-offset-field'),
                        controller: current,
                        label: label,
                        placeholder: 'Example',
                        prominent: prominent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          locale: locale,
          textScale: textScale,
          brightness: textScale > 1 ? Brightness.dark : Brightness.light,
          appTheme: textScale > 1 ? AppTheme.midnight : AppTheme.classic,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final Finder oldField = find.byKey(
        const ValueKey<String>('reference-offset-field'),
      );
      final Finder newField = find.byKey(
        const ValueKey<String>('current-offset-field'),
      );
      Rect bounds(Finder field, Finder child) =>
          tester.getRect(find.descendant(of: field, matching: child));
      void expectOffsets() {
        expect(
          bounds(newField, find.text(label)).top,
          closeTo(bounds(oldField, find.text(label)).top - 4, 0.01),
        );
        expect(
          bounds(newField, find.byType(EditableText)).top,
          closeTo(bounds(oldField, find.byType(EditableText)).top + 2, 0.01),
        );
        expect(
          bounds(newField, find.text(label)).size,
          bounds(oldField, find.text(label)).size,
        );
        expect(tester.getSize(newField), tester.getSize(oldField));
        if (!prominent) {
          expect(
            bounds(newField, find.byType(InputDecorator)).bottom,
            closeTo(bounds(oldField, find.byType(InputDecorator)).bottom, 0.01),
          );
        }
      }

      expectOffsets();
      expect(
        bounds(newField, find.text('Example')).top,
        closeTo(bounds(oldField, find.text('Example')).top + 2, 0.01),
      );
      reference.text = '123';
      await tester.enterText(
        find.descendant(of: newField, matching: find.byType(TextField)),
        '123',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expectOffsets();
      final SemanticsHandle semantics = tester.ensureSemantics();
      try {
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel(label), findsNWidgets(2));
      } finally {
        semantics.dispose();
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final bool liability in <bool>[false, true]) {
    testWidgets(
      '${liability ? 'liability' : 'asset'} Canvas fields keep labels above outlined inputs',
      (WidgetTester tester) async {
        final Locale locale = Locale(liability ? 'ar' : 'en');
        final AppLocalizations strings = AppLocalizations(locale);
        await tester.pumpWidget(
          _app(
            container,
            liability
                ? const LiabilityEditScreen(portfolioId: 1, liabilityId: 0)
                : const AssetEditScreen(portfolioId: 1, assetId: 0),
            locale: locale,
            textScale: liability ? 1.5 : 1,
            brightness: liability ? Brightness.dark : Brightness.light,
            appTheme: liability ? AppTheme.midnight : AppTheme.classic,
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        void expectFieldLayout(Finder field) {
          final Rect input = tester.getRect(
            find.descendant(of: field, matching: find.byType(EditableText)),
          );
          final Rect decoration = tester.getRect(
            find.descendant(of: field, matching: find.byType(InputDecorator)),
          );
          final LabeledTextField? labeled =
              tester.widget(field) is LabeledTextField
              ? tester.widget<LabeledTextField>(field)
              : null;
          if (labeled?.canvas ?? false) {
            final TextField textField = tester.widget<TextField>(
              find.descendant(of: field, matching: find.byType(TextField)),
            );
            expect(
              textField.decoration?.enabledBorder,
              isA<OutlineInputBorder>(),
            );
            expect(decoration.bottom, greaterThan(input.bottom));
            expect(
              tester.getRect(find.text(labeled!.label)).bottom,
              lessThan(input.top),
            );
          } else if (labeled?.maxLength == null) {
            expect(decoration.bottom - input.bottom, inInclusiveRange(4, 8));
          } else {
            expect(decoration.bottom, greaterThan(input.bottom));
            expect(
              find.text('${labeled!.controller.text.characters.length}/60'),
              findsOneWidget,
            );
          }
          expect(decoration.height, greaterThanOrEqualTo(48));
        }

        final String label = strings.text(liability ? 'Name' : 'Quantity');
        final Finder field = _field(label);
        await _tap(tester, _textField(label));
        expectFieldLayout(field);
        await tester.enterText(
          find.descendant(of: field, matching: find.byType(TextField)),
          liability ? 'Home loan' : '12',
        );
        await tester.pumpAndSettle();
        expectFieldLayout(field);
        final Rect floatingLabel = tester.getRect(find.text(label));
        final Rect input = tester.getRect(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(floatingLabel.bottom, lessThanOrEqualTo(input.top));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expectFieldLayout(field);

        expect(find.text('Notes (optional)'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final AssetType type in AssetType.values) {
    testWidgets('${type.name} keeps its valuation fields and currency', (
      WidgetTester tester,
    ) async {
      container.assetRepository.existing = AssetEntity(
        id: 1,
        portfolioId: 1,
        type: type,
        name: 'Holding',
        currency: 'USD',
        quantity: 2,
        pricePerUnit: 10,
        metal: type == AssetType.metals ? PreciousMetal.gold : null,
        purity: type == AssetType.metals ? '22K' : null,
        lastPrice: 10,
        symbol: 'AAPL',
        manualValue: 20,
        createdAt: 0,
        updatedAt: 0,
      );
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 1));
      expect(find.byType(CurrencySelector), findsOneWidget);
      expect(
        tester.widget<CurrencySelector>(find.byType(CurrencySelector)).currency,
        'USD',
      );
      expect(find.text('Notes (optional)'), findsNothing);
      switch (type.valuationMode) {
        case ValuationMode.market:
          expect(_field('Name'), findsNothing);
          expect(find.text('Estimated value'), findsOneWidget);
          final String tickerLabel = type == AssetType.crypto
              ? 'Coin or ticker'
              : 'Company or Ticker';
          final Finder marketField = find.byType(StockSearchField);
          expect(
            find.descendant(of: marketField, matching: find.text(tickerLabel)),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey<String>('selected-market-holding')),
            findsOneWidget,
          );
          await tester.scrollUntilVisible(
            _field('Quantity'),
            100,
            scrollable: find.byType(Scrollable).first,
          );
          expect(_field('Quantity'), findsOneWidget);
          await tester.scrollUntilVisible(
            _field('Custom name (optional)'),
            100,
            scrollable: find.byType(Scrollable).first,
          );
          expect(find.text('Fetch latest price'), findsOneWidget);
          expect(_field('Custom name (optional)'), findsOneWidget);
          expect(
            tester.getRect(_field('Custom name (optional)')).top,
            greaterThan(
              tester
                  .getRect(
                    find.byKey(
                      const ValueKey<String>('selected-market-holding'),
                    ),
                  )
                  .bottom,
            ),
          );
          expect(
            tester.getRect(_field('Custom name (optional)')).top,
            greaterThan(tester.getRect(_field('Quantity')).bottom),
          );
        case ValuationMode.quantity:
          expect(_field('Name'), findsOneWidget);
          expect(_field('Custom name (optional)'), findsNothing);
          await tester.scrollUntilVisible(
            _field('Quantity'),
            100,
            scrollable: find.byType(Scrollable).first,
          );
          expect(_field('Quantity'), findsOneWidget);
          expect(_field('Price per g'), findsOneWidget);
          expect(find.text('Estimated value'), findsOneWidget);
        case ValuationMode.metal:
          expect(find.text('Gold'), findsOneWidget);
          expect(find.text('22K'), findsOneWidget);
          await tester.scrollUntilVisible(
            _field('Weight (grams)'),
            100,
            scrollable: find.byType(Scrollable).first,
          );
          expect(find.text('Price per gram'), findsOneWidget);
          expect(_field('Price per gram'), findsOneWidget);
        case ValuationMode.flat:
          expect(_field('Name'), findsOneWidget);
          expect(_field('Custom name (optional)'), findsNothing);
          expect(_field('Value'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(ListView),
              matching: find.text('Estimated value'),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: find.byType(HoldingEditorFooter),
              matching: find.text('Estimated value'),
            ),
            findsOneWidget,
          );
          expect(_field('Quantity'), findsNothing);
          expect(
            tester
                .widget<EditableText>(
                  find.descendant(
                    of: _field('Value'),
                    matching: find.byType(EditableText),
                  ),
                )
                .focusNode
                .hasFocus,
            isFalse,
          );
      }
      await _tap(tester, _saveButton);
      expect(container.assetRepository.saved?.type, type);
      expect(container.assetRepository.saved?.currency, 'USD');
      expect(find.byType(AssetEditScreen), findsNothing);
    });
  }

  testWidgets('new flat assets focus the value with a blinking cursor', (
    WidgetTester tester,
  ) async {
    for (final AssetType type in AssetType.values.where(
      (AssetType type) => type.valuationMode == ValuationMode.flat,
    )) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
      await _tap(tester, find.byType(DropdownSelector<AssetType>));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        type.displayName,
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text(type.displayName).last);
      final EditableTextState value = tester.state<EditableTextState>(
        find.descendant(
          of: _field('Value'),
          matching: find.byType(EditableText),
        ),
      );
      expect(value.widget.focusNode.hasFocus, isTrue, reason: type.name);
      expect(value.widget.controller.selection.isCollapsed, isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      final bool cursorVisible = value.cursorCurrentlyVisible;
      await tester.pump(const Duration(milliseconds: 500));
      expect(value.cursorCurrentlyVisible, !cursorVisible);
      await tester.enterText(_textField('Value'), '100');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(_editableField(tester, 'Name').focusNode.hasFocus, isTrue);
    }
  });

  testWidgets('new liabilities focus the amount without stealing later focus', (
    WidgetTester tester,
  ) async {
    await open(
      tester,
      const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
    );
    final EditableTextState amount = tester.state<EditableTextState>(
      find.descendant(
        of: _field('Outstanding amount'),
        matching: find.byType(EditableText),
      ),
    );
    expect(amount.widget.focusNode.hasFocus, isTrue);
    expect(amount.widget.controller.selection.isCollapsed, isTrue);
    await tester.pump(const Duration(milliseconds: 100));
    final bool cursorVisible = amount.cursorCurrentlyVisible;
    await tester.pump(const Duration(milliseconds: 500));
    expect(amount.cursorCurrentlyVisible, !cursorVisible);
    await tester.enterText(
      find.descendant(of: _field('Name'), matching: find.byType(TextField)),
      'Synthetic loan',
    );
    await tester.pump();
    expect(amount.widget.focusNode.hasFocus, isFalse);
  });

  testWidgets('new asset value does not steal focus while entering a name', (
    WidgetTester tester,
  ) async {
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
    expect(
      tester
          .widgetList<EditableText>(find.byType(EditableText))
          .any((EditableText input) => input.focusNode.hasFocus),
      isFalse,
    );
    await _tap(tester, find.byType(DropdownSelector<AssetType>));
    await _tap(tester, find.text('Cash').last);
    final Finder name = find.descendant(
      of: _field('Name'),
      matching: find.byType(TextField),
    );
    await tester.enterText(name, 'Synthetic cash');
    await tester.pump();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: _field('Name'),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
  });

  group('a stopped schedule leaves its value in the editor', () {
    final Finder scheduleTile = find.byKey(
      const ValueKey<String>('schedule-entry-tile'),
    );
    final Finder stopButton = find.byKey(
      const ValueKey<String>('remove-schedule-button'),
    );
    // Both ended long ago, so what they reached does not depend on today.
    const AssetEntity deposit = AssetEntity(
      id: 1,
      portfolioId: 1,
      type: AssetType.bankDeposit,
      name: 'Holiday deposit',
      currency: 'INR',
      manualValue: 10000,
      schedule: HoldingSchedule(
        type: ScheduleType.recurringDeposit,
        startDate: '2020-01-31',
        annualRatePercent: 6.7,
        durationValue: 36,
      ),
      createdAt: 0,
      updatedAt: 0,
    );
    const AssetEntity fund = AssetEntity(
      id: 1,
      portfolioId: 1,
      type: AssetType.mutualFund,
      name: 'Index fund',
      currency: 'INR',
      symbol: 'NIFTYBEES.NS',
      quantity: 100,
      lastPrice: 280,
      schedule: HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2020-01-06',
        durationValue: 2,
        contributionAmount: 10000,
        sipLots: <SipLot>[
          SipLot(
            date: '2020-01-06',
            investedAmount: 10000,
            executionPrice: 200,
            units: 50,
            priceDate: '2020-01-06',
          ),
          SipLot(
            date: '2020-02-06',
            investedAmount: 10000,
            executionPrice: 250,
            units: 40,
            priceDate: '2020-02-06',
          ),
        ],
      ),
      createdAt: 0,
      updatedAt: 0,
    );

    // Tall enough to keep every field of the editor built.
    Future<void> openEditor(WidgetTester tester, Widget page) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await open(tester, page);
    }

    testWidgets('a deposit keeps its worth', (WidgetTester tester) async {
      container.assetRepository.existing = deposit;
      await openEditor(
        tester,
        const AssetEditScreen(portfolioId: 1, assetId: 1),
      );
      await _tap(tester, scheduleTile);
      await _tap(tester, stopButton);
      expect(_editableField(tester, 'Value').controller.text, '399492.08');
      await _tap(tester, _saveButton);
      expect(container.assetRepository.saved?.manualValue, 399492.08);
      expect(container.assetRepository.saved?.schedule, isNull);
    });

    testWidgets('a SIP keeps its units', (WidgetTester tester) async {
      container.assetRepository.existing = fund;
      await openEditor(
        tester,
        const AssetEditScreen(portfolioId: 1, assetId: 1),
      );
      await _tap(tester, scheduleTile);
      await _tap(tester, stopButton);
      expect(_editableField(tester, 'Quantity').controller.text, '190');
      await _tap(tester, _saveButton);
      expect(container.assetRepository.saved?.quantity, 190);
      expect(container.assetRepository.saved?.schedule, isNull);
    });

    testWidgets('changing an asset to a type without that schedule', (
      WidgetTester tester,
    ) async {
      Future<void> choose(String type) async {
        await _tap(tester, find.byType(DropdownSelector<AssetType>));
        await _tap(tester, find.widgetWithText(ListTile, type));
      }

      container.assetRepository.existing = deposit;
      await openEditor(
        tester,
        const AssetEditScreen(portfolioId: 1, assetId: 1),
      );
      await choose('Cash');
      expect(scheduleTile, findsNothing);
      expect(_editableField(tester, 'Value').controller.text, '399492.08');

      await tester.pumpWidget(const SizedBox.shrink());
      container.assetRepository.existing = fund;
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 1));
      // Stocks and funds share the SIP, so only the last step stops it.
      await choose('Stock');
      expect(
        _editableField(tester, 'Existing quantity').controller.text,
        '100',
      );
      await choose('Cryptocurrency');
      expect(scheduleTile, findsNothing);
      expect(_editableField(tester, 'Quantity').controller.text, '190');
    });

    testWidgets('a loan keeps the balance left, stopped or retyped', (
      WidgetTester tester,
    ) async {
      final DateTime now = DateTime.now();
      // Six of twelve interest-free EMIs are paid, whatever day this runs.
      container.liabilityRepository.existing = LiabilityEntity(
        id: 1,
        portfolioId: 1,
        type: LiabilityType.loan,
        name: 'Car loan',
        currency: 'INR',
        amount: 12000,
        schedule: HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: formatIsoDate(
            addCalendarMonths(DateTime.utc(now.year, now.month, now.day), -6),
          ),
          loanInputMode: LoanInputMode.rate,
          annualRatePercent: 0,
          durationValue: 12,
        ),
        createdAt: 0,
        updatedAt: 0,
      );
      Future<void> choose(String type) async {
        await _tap(tester, find.byType(DropdownSelector<LiabilityType>));
        await _tap(tester, find.widgetWithText(ListTile, type));
      }

      await openEditor(
        tester,
        const LiabilityEditScreen(portfolioId: 1, liabilityId: 1),
      );
      await _tap(tester, scheduleTile);
      await _tap(tester, stopButton);
      expect(
        _editableField(tester, 'Outstanding amount').controller.text,
        '6000',
      );
      await _tap(tester, _saveButton);
      expect(container.liabilityRepository.saved?.amount, 6000);
      expect(container.liabilityRepository.saved?.schedule, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await open(
        tester,
        const LiabilityEditScreen(portfolioId: 1, liabilityId: 1),
      );
      // Loans and mortgages share the schedule, so only the last step stops it.
      await choose('Mortgage');
      expect(
        _editableField(tester, 'Outstanding principal').controller.text,
        '12000',
      );
      await choose('Credit card');
      expect(scheduleTile, findsNothing);
      expect(
        _editableField(tester, 'Outstanding amount').controller.text,
        '6000',
      );
    });
  });

  testWidgets('asset type and currency changes preserve hidden stored notes', (
    WidgetTester tester,
  ) async {
    container.assetRepository.existing = const AssetEntity(
      id: 1,
      portfolioId: 1,
      type: AssetType.gold,
      name: 'Gold',
      currency: 'USD',
      quantity: 2,
      pricePerUnit: 10,
      notes: 'Keep this note',
      createdAt: 0,
      updatedAt: 0,
    );
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 1));
    expect(find.text('Notes (optional)'), findsNothing);
    await _tap(tester, find.byType(DropdownSelector<AssetType>));
    await _tap(tester, find.text('Cash').last);
    await tester.enterText(
      find.descendant(of: _field('Name'), matching: find.byType(TextField)),
      'Savings',
    );
    await tester.enterText(
      find.descendant(of: _field('Value'), matching: find.byType(TextField)),
      '123',
    );
    await _tap(tester, find.byType(CurrencySelector));
    await tester.tap(find.text('EUR — Euro'));
    await tester.pumpAndSettle();
    await _tap(tester, _saveButton);
    expect(container.assetRepository.saved?.name, 'Savings');
    expect(container.assetRepository.saved?.manualValue, 123);
    expect(container.assetRepository.saved?.notes, 'Keep this note');
    expect(container.assetRepository.saved?.currency, 'EUR');
  });

  testWidgets('existing asset notes stay hidden and estimates stay live', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    container.assetRepository.existing = const AssetEntity(
      id: 1,
      portfolioId: 1,
      type: AssetType.gold,
      name: 'Gold',
      currency: 'USD',
      quantity: 2,
      pricePerUnit: 10,
      notes: 'Existing asset note',
      createdAt: 0,
      updatedAt: 0,
    );
    await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 1));
    expect(find.text('Notes (optional)'), findsNothing);
    expect(find.text('\$20'), findsWidgets);
    await _tap(tester, _textField('Price per g'));
    await tester.enterText(
      find.descendant(
        of: _field('Price per g'),
        matching: find.byType(TextField),
      ),
      '12',
    );
    await tester.pumpAndSettle();
    expect(find.text('\$24'), findsWidgets);
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(container.assetRepository.deleted, isNull);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Delete'));
    expect(container.assetRepository.deleted, 1);
    expect(find.byType(AssetEditScreen), findsNothing);
  });

  for (final LiabilityType type in LiabilityType.values) {
    testWidgets('${type.name} preserves hidden notes, amount and deletion', (
      WidgetTester tester,
    ) async {
      container.liabilityRepository.existing = LiabilityEntity(
        id: 1,
        portfolioId: 1,
        type: type,
        name: 'Debt',
        currency: 'EUR',
        amount: 500,
        notes: 'Existing note',
        createdAt: 0,
        updatedAt: 0,
      );
      await open(
        tester,
        const LiabilityEditScreen(portfolioId: 1, liabilityId: 1),
      );
      expect(_field('Outstanding amount'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(HoldingEditorFooter),
          matching: find.text(CurrencyUtil.format(500, 'EUR')),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: _field('Outstanding amount'),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isFalse,
      );
      expect(find.text('Notes (optional)'), findsNothing);
      expect(find.text('Save liability'), findsOneWidget);
      await _tap(tester, _saveButton);
      expect(container.liabilityRepository.saved?.type, type);
      expect(container.liabilityRepository.saved?.amount, 500);
      expect(container.liabilityRepository.saved?.notes, 'Existing note');
      expect(find.byType(HoldingSavedSummaryScreen), findsOneWidget);
      expect(find.text('Liability updated.'), findsOneWidget);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('back-to-portfolio')),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(container.liabilityRepository.deleted, isNull);
      await _tap(tester, find.widgetWithText(OutlinedButton, 'Delete'));
      expect(container.liabilityRepository.deleted, 1);
      expect(find.byType(LiabilityEditScreen), findsNothing);
    });
  }

  testWidgets('new liability omits Notes and currency stays editable', (
    WidgetTester tester,
  ) async {
    await open(
      tester,
      const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
    );
    expect(find.text('Notes (optional)'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Cancel'), findsNothing);
    await _tap(tester, find.byTooltip('Back'));
    expect(find.byType(LiabilityEditScreen), findsNothing);
    expect(container.liabilityRepository.saved, isNull);

    await open(
      tester,
      const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
    );
    expect(tester.widget<FilledButton>(_saveButton).onPressed, isNull);
    expect(container.liabilityRepository.saved, isNull);
    await tester.enterText(
      find.descendant(of: _field('Name'), matching: find.byType(TextField)),
      'Loan',
    );
    await tester.enterText(
      find.descendant(
        of: _field('Outstanding amount'),
        matching: find.byType(TextField),
      ),
      '42',
    );
    await _tap(tester, find.byType(CurrencySelector));
    await tester.tap(find.text('EUR — Euro'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(HoldingEditorFooter),
        matching: find.text(CurrencyUtil.format(42, 'EUR')),
      ),
      findsOneWidget,
    );
    await _tap(tester, _saveButton);
    expect(container.liabilityRepository.saved?.amount, 42);
    expect(container.liabilityRepository.saved?.currency, 'EUR');
    expect(container.liabilityRepository.saved?.notes, isNull);
  });

  testWidgets('settings and forms fit a narrow screen with large Arabic text', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    for (final Widget page in <Widget>[
      SettingsScreen(onClose: () {}),
      const AssetEditScreen(portfolioId: 1, assetId: 0),
      const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
    ]) {
      await tester.pumpWidget(
        _app(container, page, locale: const Locale('ar'), textScale: 2),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      if (page is SettingsScreen) {
        const AppLocalizations strings = AppLocalizations(Locale('ar'));
        for (final String category in <String>[
          'Appearance',
          'Currency',
          'Security',
          'Data',
          'About',
        ]) {
          await _tap(tester, find.text(strings.text(category)));
          expect(tester.takeException(), isNull);
          await _tap(tester, find.byTooltip(strings.text('Back')));
        }
      } else {
        expect(find.text('Notes (optional)'), findsNothing);
        if (page is LiabilityEditScreen) {
          const double keyboardHeight = 250;
          tester.view.viewInsets = const FakeViewPadding(
            bottom: keyboardHeight,
          );
          await tester.pumpAndSettle();
          final Finder preview = find.byKey(
            const ValueKey<String>('liability-outstanding-amount'),
          );
          expect(
            tester.getBottomRight(preview).dy,
            lessThan(tester.getTopRight(_saveButton).dy),
          );
          expect(
            tester.getBottomRight(_saveButton).dy,
            lessThan(640 - keyboardHeight),
          );
        }
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'Block screenshots is enabled by default, updates FLAG_SECURE channel and persists',
    (WidgetTester tester) async {
      final List<bool> channelCalls = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ScreenshotProtection.channel, (
            MethodCall call,
          ) async {
            expect(call.method, 'setScreenshotProtection');
            channelCalls.add(call.arguments as bool);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ScreenshotProtection.channel, null),
      );

      expect(container.settingsRepository.current.blockScreenshots, isTrue);
      await container.settingsRepository.setHideBalances(true);

      await open(tester, SettingsScreen(onClose: () {}));
      await _tap(tester, find.text('Security'));

      SwitchListTile tile() => tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Block screenshots'),
      );
      expect(tile().value, isTrue);

      await _tap(tester, find.text('Block screenshots'));
      expect(tile().value, isFalse);
      expect(container.settingsRepository.current.blockScreenshots, isFalse);
      expect(channelCalls, <bool>[false]);

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final SettingsRepository reopened = SettingsRepository(prefs);
      addTearDown(reopened.dispose);
      expect(reopened.current.blockScreenshots, isFalse);
      expect(reopened.current.hideBalances, isTrue);

      await _tap(tester, find.text('Block screenshots'));
      expect(tile().value, isTrue);
      expect(container.settingsRepository.current.blockScreenshots, isTrue);
      expect(channelCalls, <bool>[false, true]);
    },
  );

  for (final bool throwOnWrite in <bool>[false, true]) {
    testWidgets(
      'failed screenshot-protection writes restore default and localize error (throws: $throwOnWrite)',
      (WidgetTester tester) async {
        final List<bool> channelCalls = <bool>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ScreenshotProtection.channel, (
              MethodCall call,
            ) async {
              channelCalls.add(call.arguments as bool);
              return true;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(ScreenshotProtection.channel, null),
        );

        final _RejectingScreenshotPreferences rejected =
            _RejectingScreenshotPreferences(throwOnWrite: throwOnWrite);
        final SettingsRepository failing = SettingsRepository(rejected);
        addTearDown(failing.dispose);
        expect(failing.current.blockScreenshots, isTrue);

        const AppLocalizations es = AppLocalizations(Locale('es'));
        await tester.pumpWidget(
          _app(
            _Container(failing),
            SettingsScreen(onClose: () {}),
            locale: const Locale('es'),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await _tap(tester, find.text(es.text('Security')));
        await _tap(tester, find.text(es.text('Block screenshots')));

        expect(failing.current.blockScreenshots, isTrue);
        expect(rejected.reloads, 1);
        expect(channelCalls, isEmpty);
        expect(
          tester
              .widget<SwitchListTile>(
                find.widgetWithText(
                  SwitchListTile,
                  es.text('Block screenshots'),
                ),
              )
              .value,
          isTrue,
        );
        expect(
          find.textContaining(
            'No se pudo guardar la protección contra capturas:',
          ),
          findsOneWidget,
        );
      },
    );
  }

  test(
    'native screenshot-protection failure rolls back stored preference',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ScreenshotProtection.channel, (
            MethodCall call,
          ) async {
            throw PlatformException(code: 'WINDOW_ERROR', message: 'Failed');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ScreenshotProtection.channel, null),
      );

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('block_screenshots'), isNull);

      final SettingsViewModel viewModel = SettingsViewModel(
        settingsRepository: container.settingsRepository,
        portfolioRepository: container.portfolioRepository,
        fxRepository: container.fxRepository,
        backupRepository: container.backupRepository,
      );
      addTearDown(viewModel.dispose);

      await viewModel.setBlockScreenshots(false);
      expect(
        viewModel.message,
        startsWith("Couldn't save screenshot protection:"),
      );
      expect(viewModel.settings.blockScreenshots, isTrue);
      expect(container.settingsRepository.current.blockScreenshots, isTrue);
      expect(prefs.getBool('block_screenshots'), isNull);
    },
  );

  for (final (AppTheme, Brightness) appearance in <(AppTheme, Brightness)>[
    (AppTheme.midnight, Brightness.dark),
    (AppTheme.classic, Brightness.light),
  ]) {
    testWidgets(
      'statistics keeps large amounts readable and strictly inside the donut hole in $appearance',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await container.settingsRepository.setBaseCurrency('INR');
        container.assetRepository.items = const <AssetEntity>[
          AssetEntity(
            id: 1,
            portfolioId: 1,
            type: AssetType.cash,
            name: 'Treasury reserve',
            currency: 'INR',
            manualValue: 68731729181,
            createdAt: 0,
            updatedAt: 0,
          ),
        ];
        container.liabilityRepository.items = const <LiabilityEntity>[
          LiabilityEntity(
            id: 1,
            portfolioId: 1,
            type: LiabilityType.loan,
            name: 'Short loan',
            currency: 'INR',
            amount: 2000,
            createdAt: 0,
            updatedAt: 0,
          ),
        ];

        await tester.pumpWidget(
          _app(
            container,
            const StatisticsScreen(),
            appTheme: appearance.$1,
            brightness: appearance.$2,
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        void expectInsideFirstDonutHole(Finder textFinder) {
          final Finder donutFinder = find.byType(DonutChart).first;
          final DonutChart donut = tester.widget<DonutChart>(donutFinder);
          final Offset center = tester.getCenter(donutFinder);
          final Rect rect = tester.getRect(textFinder);
          for (final Offset corner in <Offset>[
            rect.topLeft,
            rect.topRight,
            rect.bottomLeft,
            rect.bottomRight,
          ]) {
            expect(
              (corner - center).distance,
              lessThan(donut.innerRadius),
              reason:
                  '$corner must stay inside hole radius ${donut.innerRadius}',
            );
          }
        }

        final Finder overviewDonut = find.byType(DonutChart).first;
        await tester.scrollUntilVisible(
          overviewDonut,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final Finder centerNetWorth = find.descendant(
          of: overviewDonut,
          matching: find.text('₹6,873.17 Cr'),
        );
        expect(centerNetWorth, findsOneWidget);
        expect(
          tester.widget<Text>(centerNetWorth).semanticsLabel,
          CurrencyUtil.format(68731727181, 'INR'),
        );
        expect(
          find.descendant(
            of: overviewDonut,
            matching: find.byTooltip(CurrencyUtil.format(68731727181, 'INR')),
          ),
          findsOneWidget,
        );
        expectInsideFirstDonutHole(
          find.descendant(of: overviewDonut, matching: find.text('Net worth')),
        );
        expectInsideFirstDonutHole(centerNetWorth);

        // Exact unrounded values remain visible in the Overview legend rows.
        final Finder overviewCard = find.ancestor(
          of: overviewDonut,
          matching: find.byType(Card),
        );
        expect(
          find.descendant(
            of: overviewCard,
            matching: find.text(CurrencyUtil.format(68731729181, 'INR')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: overviewCard,
            matching: find.text(CurrencyUtil.format(2000, 'INR')),
          ),
          findsOneWidget,
        );

        // Selecting the small Liabilities row displays exact digits inside the hole.
        final Finder overviewLiabilities = find.descendant(
          of: overviewCard,
          matching: find.text('Liabilities'),
        );
        await tester.ensureVisible(overviewLiabilities);
        await tester.tap(overviewLiabilities);
        await tester.pumpAndSettle();
        final Finder selectedSmallAmount = find.descendant(
          of: overviewDonut,
          matching: find.text(CurrencyUtil.format(2000, 'INR')),
        );
        expect(selectedSmallAmount, findsOneWidget);
        expectInsideFirstDonutHole(selectedSmallAmount);
        expectInsideFirstDonutHole(
          find.descendant(of: overviewDonut, matching: find.text('<0.001%')),
        );

        // Tapping the donut hole clears the slice selection back to Net worth.
        await tester.ensureVisible(overviewDonut);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(overviewDonut));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: overviewDonut, matching: find.text('Net worth')),
          findsOneWidget,
        );
        expect(centerNetWorth, findsOneWidget);

        // Masked mode hides both compact center and exact legend balances.
        await container.settingsRepository.setHideBalances(true);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: overviewDonut,
            matching: find.text(CurrencyUtil.masked('INR')),
          ),
          findsOneWidget,
        );
        expect(find.text('₹6,873.17 Cr'), findsNothing);
        expect(
          find.text(CurrencyUtil.format(68731729181, 'INR')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'statistics keeps large RTL amounts inside donut holes and legend rows at 180% text scale',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await container.settingsRepository.setBaseCurrency('USD');
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.realEstate,
          name: 'Global index',
          currency: 'USD',
          manualValue: 987654321098,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      container.liabilityRepository.items = const <LiabilityEntity>[
        LiabilityEntity(
          id: 1,
          portfolioId: 1,
          type: LiabilityType.creditCard,
          name: 'Corporate line',
          currency: 'USD',
          amount: 123456789,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];

      await tester.pumpWidget(
        _app(
          container,
          const StatisticsScreen(),
          locale: const Locale('ar'),
          textScale: 1.8,
          appTheme: AppTheme.midnight,
          brightness: Brightness.dark,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byType(DonutChart),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final Finder overviewDonut = find.byType(DonutChart).first;
      final DonutChart donut = tester.widget<DonutChart>(overviewDonut);
      final Offset center = tester.getCenter(overviewDonut);
      final Finder centerAmount = find.descendant(
        of: overviewDonut,
        matching: find.text(
          CurrencyUtil.formatCompact(987654321098 - 123456789, 'USD'),
        ),
      );
      expect(centerAmount, findsOneWidget);
      expect(
        tester.widget<Text>(centerAmount).textDirection,
        TextDirection.ltr,
      );
      for (final Element textElement
          in find
              .descendant(of: overviewDonut, matching: find.byType(Text))
              .evaluate()) {
        final Rect rect = tester.getRect(find.byWidget(textElement.widget));
        for (final Offset corner in <Offset>[
          rect.topLeft,
          rect.topRight,
          rect.bottomLeft,
          rect.bottomRight,
        ]) {
          expect((corner - center).distance, lessThan(donut.innerRadius));
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home displays customName override when set and fetched name otherwise',
    (WidgetTester tester) async {
      await container.settingsRepository.setHideBalances(false);
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.stock,
          name: 'Apple Inc.',
          currency: 'USD',
          symbol: 'AAPL',
          quantity: 10,
          lastPrice: 220,
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.mutualFund,
          name: 'Vanguard S&P 500 ETF',
          customName: 'Retirement S&P 500',
          currency: 'USD',
          symbol: 'VOO',
          quantity: 5,
          lastPrice: 540,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];

      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      await _tap(tester, find.text('Stock'));
      await _tap(tester, find.text('Mutual fund / ETF'));
      expect(find.text('Apple Inc.'), findsOneWidget);
      expect(find.text('Retirement S&P 500'), findsOneWidget);
      expect(find.text('Vanguard S&P 500 ETF'), findsNothing);
    },
  );

  testWidgets(
    'asset, liability and settings property dropdowns and currency picker display intuitive icons',
    (WidgetTester tester) async {
      await container.settingsRepository.setBaseCurrency('USD');

      // 1. Asset editor property chips & Type dropdown items
      await open(tester, const AssetEditScreen(portfolioId: 1, assetId: 0));
      final List<IconData?> assetChipIcons = tester
          .widgetList<PickerChip>(find.byType(PickerChip))
          .map((PickerChip chip) => chip.icon)
          .toList();
      expect(assetChipIcons, <IconData?>[
        assetTypeIcon(AssetType.stock),
        currencyIcon('USD'),
        stockExchangeIcon(StockExchange.us),
      ]);

      Future<void> expectTypeIcons<T>(
        List<T> options,
        String Function(T) label,
        IconData Function(T) icon,
      ) async {
        await _tap(tester, find.byType(DropdownSelector<T>));
        for (final T option in options) {
          final Finder tile = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(ListTile, label(option)),
          );
          await tester.scrollUntilVisible(
            tile,
            100,
            scrollable: find.descendant(
              of: find.descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(ListView),
              ),
              matching: find.byType(Scrollable),
            ),
          );
          expect(
            (tester.widget<ListTile>(tile).leading! as Icon).icon,
            icon(option),
          );
        }
        await _tap(tester, find.widgetWithText(TextButton, 'Close'));
      }

      await expectTypeIcons<AssetType>(
        AssetType.values.where((type) => type != AssetType.gold).toList(),
        (AssetType type) => type.displayName,
        assetTypeIcon,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // 2. Liability editor property chips & Type dropdown items
      await open(
        tester,
        const LiabilityEditScreen(portfolioId: 1, liabilityId: 0),
      );
      final List<IconData?> liabilityChipIcons = tester
          .widgetList<PickerChip>(find.byType(PickerChip))
          .map((PickerChip chip) => chip.icon)
          .toList();
      expect(liabilityChipIcons, <IconData?>[
        liabilityTypeIcon(LiabilityType.loan),
        currencyIcon('USD'),
      ]);

      await expectTypeIcons<LiabilityType>(
        LiabilityType.values,
        (LiabilityType type) => type.displayName,
        liabilityTypeIcon,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // 3. Settings -> Currency -> Base currency chip & Choose currency picker
      await open(tester, SettingsScreen(onClose: () {}));
      await _tap(tester, find.text('Currency'));
      expect(
        tester.widget<PickerChip>(find.byType(PickerChip)).icon,
        Icons.attach_money,
      );

      await _tap(tester, find.text('Base currency'));
      expect(find.text('Choose currency'), findsOneWidget);
      for (final (String code, IconData expected) in <(String, IconData)>[
        ('USD', Icons.attach_money),
        ('EUR', Icons.euro),
        ('GBP', Icons.currency_pound),
        ('INR', Icons.currency_rupee),
        ('JPY', Icons.currency_yen),
        ('CNY', Icons.currency_yuan),
      ]) {
        final ListTile tile = tester.widget<ListTile>(
          find.widgetWithText(
            ListTile,
            '$code — ${CurrencyUtil.displayName(code)}',
          ),
        );
        expect((tile.leading! as Icon).icon, expected, reason: code);
      }

      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'AED',
      );
      await tester.pumpAndSettle();
      final ListTile aedTile = tester.widget<ListTile>(
        find.widgetWithText(
          ListTile,
          'AED — ${CurrencyUtil.displayName('AED')}',
        ),
      );
      expect((aedTile.leading! as Icon).icon, Icons.payments_outlined);

      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'EUR',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('EUR — Euro'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PickerChip>(find.byType(PickerChip)).icon,
        Icons.euro,
      );
    },
  );

  testWidgets(
    'Home supports Quick-Find filtering, Expand all, and 1-decimal category shares',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setHideBalances(false);
      container.assetRepository.items = <AssetEntity>[
        const AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.realEstate,
          name: 'Cedar Park Townhome',
          currency: 'USD',
          manualValue: 215000,
          createdAt: 0,
          updatedAt: 0,
        ),
        const AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.stock,
          name: 'ASML Holding N.V.',
          customName: 'European Semis — ASML',
          symbol: 'ASML.AS',
          currency: 'USD',
          quantity: 25,
          lastPrice: 702,
          createdAt: 0,
          updatedAt: 0,
        ),
        for (int i = 3; i <= 50; i++)
          AssetEntity(
            id: i,
            portfolioId: 1,
            type: AssetType.cash,
            name: 'Reserve Bucket #$i',
            currency: 'USD',
            manualValue: 2665.625,
            createdAt: 0,
            updatedAt: 0,
          ),
      ];

      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      // 1-decimal category percentage share is shown on collapsed headers
      expect(find.text('1 item · 4.9%'), findsOneWidget);
      expect(find.text('48 items · 35.5%'), findsOneWidget);
      expect(find.text('1 item · 59.6%'), findsOneWidget);

      // Expand all opens categories; Collapse all closes them
      await _tap(tester, find.byTooltip('Expand all'));
      expect(find.text('European Semis — ASML'), findsOneWidget);
      expect(find.text('Reserve Bucket #3'), findsOneWidget);
      await _tap(tester, find.byTooltip('Collapse all'));
      expect(find.text('European Semis — ASML'), findsNothing);

      // Quick-Find filters across 50 holdings by name/ticker and auto-expands matches
      await _tap(tester, find.byTooltip('Filter holdings'));
      final Finder filterInput = find.byKey(
        const ValueKey<String>('home-filter-input'),
      );
      expect(filterInput, findsOneWidget);
      await tester.enterText(filterInput, 'Townhome');
      await tester.pumpAndSettle();
      expect(find.text('Cedar Park Townhome'), findsOneWidget);
      expect(find.text('Stock'), findsNothing);

      // Manual arrangement is hidden on filtered subsets so saved positions stay intact
      await _tap(tester, find.byTooltip('Sort or arrange'));
      expect(find.text('Arrange manually'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // Category header and Collapse all work visually during filter without mutating saved state
      await _tap(tester, find.byTooltip('Collapse all'));
      expect(find.text('Cedar Park Townhome'), findsNothing);
      await _tap(tester, find.byTooltip('Expand all'));
      expect(find.text('Cedar Park Townhome'), findsOneWidget);

      // Unmatched query shows calm empty state
      await tester.enterText(filterInput, 'ZZZ-NONEXISTENT');
      await tester.pumpAndSettle();
      expect(find.text('No matching holdings'), findsOneWidget);

      // Clearing filter restores collapsed state without mutating saved expansion
      await _tap(tester, find.byTooltip('Clear filter'));
      expect(find.text('Stock'), findsOneWidget);
      expect(find.text('Cedar Park Townhome'), findsNothing);
    },
  );

  testWidgets(
    'Holding Details shows valuation provenance, converted base value, share bar, and terracotta liability value',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setHideBalances(false);
      container.fxRepository.rates = const CurrencyConverter(<String, double>{
        'USD': 1.0,
        'EUR': 1 / 1.08,
      });
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.realEstate,
          name: 'Cedar Park Townhome',
          currency: 'USD',
          manualValue: 342950,
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.stock,
          name: 'ASML Holding N.V.',
          customName: 'European Semis — ASML',
          symbol: 'ASML.AS',
          currency: 'EUR',
          quantity: 25,
          lastPrice: 650,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      container.liabilityRepository.items = const <LiabilityEntity>[
        LiabilityEntity(
          id: 1,
          portfolioId: 1,
          type: LiabilityType.mortgage,
          name: 'Cedar Park Mortgage',
          currency: 'USD',
          amount: 138200,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];

      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      await _tap(tester, find.text('Stock'));
      await _tap(tester, find.text('European Semis — ASML'));
      expect(find.textContaining('Market quote'), findsOneWidget);
      expect(find.text('Portfolio value (USD)'), findsOneWidget);
      expect(find.text('\$17,550'), findsWidgets);
      expect(find.text('Share of portfolio assets'), findsOneWidget);
      expect(find.text('4.9%'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('holding-portfolio-share-bar')),
        findsOneWidget,
      );
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('close-holding-details')),
      );

      await _tap(
        tester,
        find.byKey(const ValueKey<String>('home-liabilities-tab')),
      );
      await _tap(tester, find.text('Mortgage'));
      await _tap(tester, find.text('Cedar Park Mortgage'));
      expect(find.textContaining('Manual valuation'), findsOneWidget);
      final ThemeData theme = Theme.of(tester.element(find.byType(Dialog)));
      final FinanceColors finance = theme.extension<FinanceColors>()!;
      final Text liabHeadline = tester.widget<Text>(
        find.byKey(const ValueKey<String>('holding-glance-headline-value')),
      );
      expect(liabHeadline.style?.color, finance.negative);
    },
  );

  testWidgets(
    'Holding Details uses quote timestamp for market provenance, handles unpriced/diamond items, and fits 320px large text',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final int nowMs = DateTime.now().millisecondsSinceEpoch;
      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setHideBalances(false);
      container.fxRepository.rates = const CurrencyConverter(<String, double>{
        'USD': 1.0,
        'EUR': 0.5,
      });
      container.assetRepository.items = <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.stock,
          name: 'Offline SAP',
          symbol: 'SAP.DE',
          currency: 'EUR',
          quantity: 10,
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.metals,
          metal: PreciousMetal.diamond,
          name: 'Loose Diamond',
          currency: 'EUR',
          quantity: 2,
          pricePerUnit: 5000,
          customPrice: false,
          useTotalValue: false,
          createdAt: 0,
          updatedAt: 0,
        ),
        const AssetEntity(
          id: 3,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Sovereign Reserve',
          currency: 'EUR',
          manualValue: 987654321098,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];

      await tester.pumpWidget(
        _app(
          container,
          HomeScreen(
            onOpenAssetEditor: (_, _) {},
            onOpenLiabilityEditor: (_, _) {},
            onManagePortfolios: () {},
            onOpenSettings: () {},
          ),
          textScale: 1.8,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // 1. Unpriced offline stock says Market quote · Price pending (not updatedAt age)
      await _tap(tester, find.text('Stock'));
      await _tap(tester, find.text('Offline SAP'));
      expect(find.text('Market quote · Price pending'), findsOneWidget);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('close-holding-details')),
      );

      // 2. Non-ticker diamond item is Manual valuation, not Market quote
      await _tap(tester, find.text('Valuables'));
      await _tap(tester, find.text('Loose Diamond'));
      expect(find.text('Manual valuation'), findsOneWidget);
      expect(find.textContaining('Market quote'), findsNothing);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('close-holding-details')),
      );

      // 3. Large converted amount on 320px at 180% text scale does not overflow
      await _tap(tester, find.text('Cash'));
      await _tap(tester, find.text('Sovereign Reserve'));
      expect(find.text('Portfolio value (USD)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Statistics shows 1-decimal legend percentages and warm terracotta liability slices, and Settings hub shows current values',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setHideBalances(false);
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.realEstate,
          name: 'Townhome',
          currency: 'USD',
          manualValue: 215000,
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Reserve',
          currency: 'USD',
          manualValue: 145500,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      container.liabilityRepository.items = const <LiabilityEntity>[
        LiabilityEntity(
          id: 1,
          portfolioId: 1,
          type: LiabilityType.mortgage,
          name: 'Mortgage',
          currency: 'USD',
          amount: 148000,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];

      await open(tester, const StatisticsScreen());
      // Overview: 360500 / 508500 = 70.9%, 148000 / 508500 = 29.1%
      // Assets by type: 215000 / 360500 = 59.6%, 145500 / 360500 = 40.4%
      expect(find.text('70.9%'), findsOneWidget);
      expect(find.text('29.1%'), findsOneWidget);
      expect(find.text('59.6%'), findsOneWidget);
      expect(find.text('40.4%'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -420));
      await tester.pumpAndSettle();
      final DonutChart liabilityChart = tester
          .widgetList<DonutChart>(find.byType(DonutChart))
          .last;
      expect(
        liabilityChart.slices.first.color,
        liabilityChartColorAt(0, dark: false),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      await open(tester, SettingsScreen(onClose: () {}));
      expect(find.text('USD'), findsOneWidget);
      expect(find.text('v${AppReleaseNotes.currentVersion}'), findsOneWidget);
    },
  );

  testWidgets('asset wedges are visible in light and dark Statistics', (
    tester,
  ) async {
    seedHoldings();
    container.assetRepository.items = <AssetEntity>[
      ...container.assetRepository.items,
      const AssetEntity(
        id: 3,
        portfolioId: 1,
        type: AssetType.realEstate,
        name: 'Townhome',
        currency: 'USD',
        manualValue: 215000,
        createdAt: 0,
        updatedAt: 0,
      ),
    ];
    for (final Brightness brightness in Brightness.values) {
      await tester.pumpWidget(
        _app(
          container,
          const StatisticsScreen(),
          brightness: brightness,
          appTheme: brightness == Brightness.dark
              ? AppTheme.midnight
              : AppTheme.classic,
        ),
      );
      await _tap(tester, find.text('Open'));
      final Finder chart = find.byWidgetPredicate(
        (widget) => widget is DonutChart && widget.slices.length == 3,
      );
      await tester.scrollUntilVisible(
        chart,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      final Card card = tester.widget<Card>(
        find.ancestor(of: chart, matching: find.byType(Card)),
      );
      final double panel = card.color!.computeLuminance();
      for (final PieSlice slice in tester.widget<DonutChart>(chart).slices) {
        final double wedge = slice.color.computeLuminance();
        final double ratio = (wedge + .05) / (panel + .05);
        expect(
          ratio >= 1 ? ratio : 1 / ratio,
          greaterThanOrEqualTo(3),
          reason: '$brightness ${slice.label} must stand out from the card',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  for (final bool reducedMotion in <bool>[false, true]) {
    testWidgets(
      'Home Assets and Liabilities toggle animates thumb and supports swipe (reducedMotion: $reducedMotion)',
      (WidgetTester tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducedMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        seedHoldings();
        await container.settingsRepository.setBaseCurrency('USD');
        await open(
          tester,
          HomeScreen(
            onOpenAssetEditor: (_, _) {},
            onOpenLiabilityEditor: (_, _) {},
            onManagePortfolios: () {},
            onOpenSettings: () {},
          ),
        );

        final Finder thumb = find.byKey(
          const ValueKey<String>('home-section-thumb'),
        );
        final Finder assetsTab = find.byKey(
          const ValueKey<String>('home-assets-tab'),
        );
        final Finder liabilitiesTab = find.byKey(
          const ValueKey<String>('home-liabilities-tab'),
        );
        expect(thumb, findsOneWidget);

        final double assetsLeft = tester.getRect(assetsTab).left;
        final double liabilitiesLeft = tester.getRect(liabilitiesTab).left;
        expect(tester.getRect(thumb).left, closeTo(assetsLeft, 2.0));

        // Tap Liabilities and inspect mid-animation thumb position.
        await tester.tap(liabilitiesTab);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        final double midTapLeft = tester.getRect(thumb).left;
        if (reducedMotion) {
          expect(midTapLeft, closeTo(liabilitiesLeft, 2.0));
        } else {
          expect(
            midTapLeft,
            allOf(
              greaterThan(assetsLeft + 4.0),
              lessThan(liabilitiesLeft - 4.0),
            ),
          );
        }
        final Finder loan = find.text('Loan');
        final double movingLoanTop = tester.getTopLeft(loan).dy;
        await tester.pumpAndSettle();
        expect(tester.getRect(thumb).left, closeTo(liabilitiesLeft, 2.0));
        final double settledLoanTop = tester.getTopLeft(loan).dy;
        if (reducedMotion) {
          expect(movingLoanTop, closeTo(settledLoanTop, 0.01));
        } else {
          expect(movingLoanTop, greaterThan(settledLoanTop + 0.5));
        }

        // Swiping right when Liabilities is already selected keeps Liabilities.
        final Finder toggleTrack = find.byKey(
          const ValueKey<String>('home-section-toggle'),
        );
        await tester.drag(toggleTrack, const Offset(90, 0));
        await tester.pumpAndSettle();
        expect(find.text('Loan'), findsOneWidget);

        // Swiping left when Liabilities is selected moves back to Assets.
        await tester.drag(toggleTrack, const Offset(-90, 0));
        await tester.pumpAndSettle();
        expect(find.text('Cash'), findsOneWidget);
        expect(find.text('Loan'), findsNothing);
        expect(tester.getRect(thumb).left, closeTo(assetsLeft, 2.0));

        // Swiping right when Assets is selected moves to Liabilities.
        await tester.drag(toggleTrack, const Offset(90, 0));
        await tester.pumpAndSettle();
        expect(find.text('Loan'), findsOneWidget);
        expect(find.text('Cash'), findsNothing);
        expect(tester.getRect(thumb).left, closeTo(liabilitiesLeft, 2.0));
      },
    );

    testWidgets(
      'Settings category drill-in and back animate smoothly (reducedMotion: $reducedMotion)',
      (WidgetTester tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducedMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await open(tester, SettingsScreen(onClose: () {}));
        final double settledLeft = tester
            .getRect(find.byType(PageHeading))
            .left;

        await tester.tap(find.text('Appearance'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));

        final Finder appearanceHeading = find.widgetWithText(
          PageHeading,
          'Appearance',
        );
        expect(appearanceHeading, findsOneWidget);
        final double drillInMidLeft = tester.getRect(appearanceHeading).left;
        if (reducedMotion) {
          expect(drillInMidLeft, closeTo(settledLeft, 0.5));
          expect(find.text('Language, theme & colour'), findsNothing);
        } else {
          expect(drillInMidLeft, greaterThan(settledLeft + 4.0));
        }

        await tester.pumpAndSettle();
        expect(
          tester.getRect(appearanceHeading).left,
          closeTo(settledLeft, 0.5),
        );
        expect(find.text('Language, theme & colour'), findsNothing);

        await tester.tap(find.byTooltip('Back'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));

        final Finder hubHeading = find.widgetWithText(PageHeading, 'Settings');
        expect(hubHeading, findsOneWidget);
        final double backMidLeft = tester.getRect(hubHeading).left;
        if (reducedMotion) {
          expect(backMidLeft, closeTo(settledLeft, 0.5));
        } else {
          expect(backMidLeft, lessThan(settledLeft - 4.0));
        }

        await tester.pumpAndSettle();
        expect(tester.getRect(hubHeading).left, closeTo(settledLeft, 0.5));
        expect(find.text('Language, theme & colour'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Home screen replaces top refresh button with pull-to-refresh bounce and Refreshing Quotes banner',
    (WidgetTester tester) async {
      final Completer<PriceRefreshResult> pending =
          Completer<PriceRefreshResult>();
      container.assetRepository.pendingPortfolioRefresh = pending.future;
      container.assetRepository.items = const <AssetEntity>[];
      container.liabilityRepository.items = const <LiabilityEntity>[];
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.refresh),
        ),
        findsNothing,
      );
      expect(find.byTooltip('Refresh prices'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('home-refresh-indicator')),
        findsOneWidget,
      );
      expect(find.text('Refreshing Quotes'), findsNothing);

      final double restCardTop = tester.getRect(find.byType(NetWorthCard)).top;

      // Swipe down to trigger bounce + quote refresh.
      await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));

      expect(find.text('Refreshing Quotes'), findsOneWidget);
      final double refreshingCardTop = tester
          .getRect(find.byType(NetWorthCard))
          .top;
      final double bannerBottom = tester
          .getRect(find.byKey(const ValueKey<String>('home-refreshing-banner')))
          .bottom;
      expect(refreshingCardTop, greaterThan(restCardTop + 20.0));
      expect(refreshingCardTop, greaterThanOrEqualTo(bannerBottom));

      pending.complete(
        const PriceRefreshResult(total: 2, updated: 2, failed: 0),
      );
      await tester.pumpAndSettle();

      expect(find.text('Refreshing Quotes'), findsNothing);
      expect(
        tester.getRect(find.byType(NetWorthCard)).top,
        closeTo(restCardTop, 0.5),
      );
      expect(container.fxRepository.refreshes, 1);
      expect(container.assetRepository.portfolioRefreshes, 1);
      expect(find.text('Updated 2 price(s)'), findsOneWidget);
    },
  );

  for (final bool reducedMotion in <bool>[false, true]) {
    testWidgets('Motion pass: Home currency changes show only the new amount '
        '(reduced motion: $reducedMotion)', (WidgetTester tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reducedMotion);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      seedHoldings();
      container.fxRepository.rates = const CurrencyConverter(<String, double>{
        'INR': 80.0,
      });
      await container.settingsRepository.setBaseCurrency('INR');
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );
      await open(tester, const AppShell());
      final Finder pill = find.byKey(
        const ValueKey<String>('net-worth-base-currency-pill'),
      );
      final Finder headline = find.byKey(
        const ValueKey<String>('net-worth-headline'),
      );
      final Finder amountFades = find.descendant(
        of: find.byType(NetWorthCard),
        matching: find.byType(FadeTransition),
      );
      double amountOpacity() => amountFades.evaluate().isEmpty
          ? 1
          : tester.widget<FadeTransition>(amountFades).opacity.value;

      final String baseAmount = tester.widget<Text>(headline).data!;
      final double pillWidth = tester.getRect(pill).width;
      final TestGesture press = await tester.startGesture(
        tester.getCenter(pill),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 80));
      if (reducedMotion) {
        expect(tester.getRect(pill).width, closeTo(pillWidth, 0.01));
      } else {
        expect(tester.getRect(pill).width, lessThan(pillWidth - 1));
      }
      await press.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.widget<Text>(headline).data, isNot(baseAmount));
      expect(find.text(baseAmount), findsNothing);
      if (reducedMotion) {
        expect(amountOpacity(), 1);
      } else {
        expect(amountOpacity(), allOf(greaterThan(0), lessThan(1)));
      }

      // Turning on privacy during the fade must not retain the old value or
      // wait until the animation ends to mask the current value.
      final String usdAmount = tester.widget<Text>(headline).data!;
      await tester.tap(find.byTooltip('Hide balances'));
      await tester.pump();
      expect(find.text(usdAmount), findsNothing);
      expect(tester.widget<Text>(headline).data, CurrencyUtil.masked('USD'));
      expect(amountOpacity(), 1);
      await tester.pumpAndSettle();
      expect(tester.getRect(pill).width, closeTo(pillWidth, 0.01));
    });
  }

  testWidgets(
    'Home currency pill toggles between non-USD base currency and USD, and shows static USD when base is USD',
    (WidgetTester tester) async {
      container.fxRepository.rates = const CurrencyConverter(<String, double>{
        'INR': 80.0,
      });
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Savings',
          currency: 'INR',
          manualValue: 80000,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      container.liabilityRepository.items = const <LiabilityEntity>[
        LiabilityEntity(
          id: 1,
          portfolioId: 1,
          type: LiabilityType.loan,
          name: 'Loan',
          currency: 'INR',
          amount: 16000,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      await container.settingsRepository.setBaseCurrency('INR');
      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      final Finder pill = find.byKey(
        const ValueKey<String>('net-worth-base-currency-pill'),
      );
      final Finder thumb = find.byKey(
        const ValueKey<String>('net-worth-currency-thumb'),
      );
      expect(pill, findsOneWidget);
      expect(thumb, findsOneWidget);
      expect(
        find.descendant(of: pill, matching: find.text('INR')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pill, matching: find.text('USD')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('net-worth-headline')),
            )
            .data,
        CurrencyUtil.format(64000, 'INR'),
      );

      final double baseThumbLeft = tester.getRect(thumb).left;

      // Tapping the pill toggles Home display currency from INR to USD.
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(tester.getRect(thumb).left, greaterThan(baseThumbLeft + 10.0));
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('net-worth-headline')),
            )
            .data,
        CurrencyUtil.format(800, 'USD'),
      );
      expect(container.settingsRepository.current.baseCurrency, 'INR');

      // Tapping again toggles back to INR.
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(tester.getRect(thumb).left, closeTo(baseThumbLeft, 1.0));
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('net-worth-headline')),
            )
            .data,
        CurrencyUtil.format(64000, 'INR'),
      );

      // When USD is the base currency, the pill only shows static USD.
      await container.settingsRepository.setBaseCurrency('USD');
      await tester.pumpAndSettle();
      expect(thumb, findsNothing);
      expect(
        find.descendant(of: pill, matching: find.text('USD')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pill, matching: find.text('INR')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Settings uses Design B (grouped inset card, inline segmented Theme, outlined tactile pills, and search buttons in Currency & Language pickers)',
    (WidgetTester tester) async {
      await container.settingsRepository.setAppearanceMode(AppThemeMode.light);
      await open(tester, SettingsScreen(onClose: () {}));
      await _tap(tester, find.text('Appearance'));

      // Grouped inset card wraps the drill-in rows.
      expect(find.byType(Card), findsOneWidget);

      // Theme is rendered inline as an animated segmented control (no modal).
      final Finder themeSegmented = find.byKey(
        const ValueKey<String>('settings-theme-segmented'),
      );
      final Finder themeThumb = find.byKey(
        const ValueKey<String>('settings-theme-thumb'),
      );
      expect(themeSegmented, findsOneWidget);
      expect(themeThumb, findsOneWidget);
      expect(
        find.descendant(of: themeSegmented, matching: find.text('System')),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);

      final double lightThumbLeft = tester.getRect(themeThumb).left;
      await tester.tap(
        find.byKey(const ValueKey<AppThemeMode>(AppThemeMode.dark)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final double midThumbLeft = tester.getRect(themeThumb).left;
      expect(midThumbLeft, greaterThan(lightThumbLeft + 2.0));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        container.settingsRepository.current.appearanceMode,
        AppThemeMode.dark,
      );

      // App language row uses an outlined tactile PickerChip with language icon & unfold_more.
      final Finder languageChip = find.byWidgetPredicate(
        (Widget widget) =>
            widget is PickerChip && widget.icon == Icons.language,
      );
      final PickerChip langChip = tester.widget<PickerChip>(languageChip);
      expect(langChip.icon, Icons.language);
      expect(
        find.descendant(
          of: languageChip,
          matching: find.byIcon(Icons.unfold_more_rounded),
        ),
        findsOneWidget,
      );

      // App language picker has a Search button that focuses live filtering.
      await _tap(tester, find.text('App language'));
      final Finder langSearchBtn = find.byKey(
        const ValueKey<String>('picker-search-button'),
      );
      expect(langSearchBtn, findsOneWidget);
      await tester.tap(langSearchBtn);
      await tester.pumpAndSettle();
      final Finder langSearchField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(langSearchField, findsOneWidget);
      expect(
        tester.widget<TextField>(langSearchField).focusNode?.hasFocus,
        isTrue,
      );
      await tester.enterText(langSearchField, 'zzz-no-lang');
      await tester.pumpAndSettle();
      expect(find.text('No matching options.'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('picker-search-clear')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(langSearchField, 'spanish');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<AppLanguage>(AppLanguage.spanish)),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();

      // Currency drill-in also uses grouped Card, tactile pill, and Search button.
      await _tap(tester, find.byTooltip('Back'));
      await _tap(tester, find.text('Currency'));
      expect(find.byType(Card), findsOneWidget);
      expect(find.byIcon(Icons.unfold_more_rounded), findsOneWidget);

      await _tap(tester, find.text('Base currency'));
      final Finder currSearchBtn = find.byKey(
        const ValueKey<String>('picker-search-button'),
      );
      expect(currSearchBtn, findsOneWidget);
      await tester.tap(currSearchBtn);
      await tester.pumpAndSettle();
      final Finder currSearchField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(currSearchField).focusNode?.hasFocus,
        isTrue,
      );
      await tester.enterText(currSearchField, 'INR');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('picker-search-clear')),
        findsOneWidget,
      );
      await tester.tap(find.text('INR — Indian Rupee'));
      await tester.pumpAndSettle();
      expect(container.settingsRepository.current.baseCurrency, 'INR');
    },
  );

  testWidgets(
    'Holding Details suppresses unconverted Portfolio value and derived share when FX rates are missing',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setHideBalances(false);
      container.fxRepository.rates = const CurrencyConverter.empty();
      container.assetRepository.items = const <AssetEntity>[
        AssetEntity(
          id: 1,
          portfolioId: 1,
          type: AssetType.cash,
          name: 'Euro Reserve',
          currency: 'EUR',
          manualValue: 500,
          createdAt: 0,
          updatedAt: 0,
        ),
        AssetEntity(
          id: 2,
          portfolioId: 1,
          type: AssetType.realEstate,
          name: 'US Property',
          currency: 'USD',
          manualValue: 1500,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      container.liabilityRepository.items = const <LiabilityEntity>[
        LiabilityEntity(
          id: 1,
          portfolioId: 1,
          type: LiabilityType.loan,
          name: 'Euro Loan',
          currency: 'EUR',
          amount: 250,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];

      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      // 1. Offline EUR asset must not present 1:1 €500 as $500 USD or a fake share.
      await _tap(tester, find.text('Cash'));
      await _tap(tester, find.text('Euro Reserve'));
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const ValueKey<String>('holding-glance-headline-value'),
              ),
            )
            .data,
        CurrencyUtil.format(500, 'EUR'),
      );
      expect(find.text('Portfolio value (USD)'), findsNothing);
      expect(find.text('Share of portfolio assets'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('holding-portfolio-share-bar')),
        findsNothing,
      );
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('close-holding-details')),
      );

      // 2. Sibling USD asset also suppresses derived share while section total is approximate.
      await _tap(tester, find.text('Real estate'));
      await _tap(tester, find.text('US Property'));
      expect(find.text('Portfolio value (USD)'), findsNothing);
      expect(find.text('Share of portfolio assets'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('holding-portfolio-share-bar')),
        findsNothing,
      );
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('close-holding-details')),
      );

      // 3. Offline EUR liability also suppresses unconverted Portfolio value and share.
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('home-liabilities-tab')),
      );
      await _tap(tester, find.text('Loan'));
      await _tap(tester, find.text('Euro Loan'));
      expect(find.text('Portfolio value (USD)'), findsNothing);
      expect(find.text('Share of portfolio liabilities'), findsNothing);
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('close-holding-details')),
      );
    },
  );

  testWidgets(
    'Flinging back to the top of a long holdings list does not trigger refresh on ballistic overscroll',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      container.assetRepository.items = <AssetEntity>[
        for (int i = 0; i < 24; i++)
          AssetEntity(
            id: i + 1,
            portfolioId: 1,
            type: AssetType.values[i % AssetType.values.length],
            name: 'Asset $i',
            currency: 'USD',
            quantity: 1,
            lastPrice: 100,
            pricePerUnit: 100,
            manualValue: 100,
            createdAt: 0,
            updatedAt: 0,
          ),
      ];

      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );
      await _tap(
        tester,
        find.byKey(const ValueKey<String>('home-expand-all-toggle')),
      );

      final ScrollableState scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.drag(find.byType(ListView), const Offset(0, -450));
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(300));

      // Fling toward the top: finger lifts while pixels > 0, then ballistic
      // momentum overscrolls past -48px.
      await tester.fling(find.byType(ListView), const Offset(0, 180), 4500);
      double minPixels = scrollable.position.pixels;
      for (int i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (scrollable.position.pixels < minPixels) {
          minPixels = scrollable.position.pixels;
        }
      }
      await tester.pumpAndSettle();

      expect(minPixels, lessThan(-48.0));
      expect(container.assetRepository.portfolioRefreshes, 0);
      expect(container.fxRepository.refreshes, 0);
    },
  );

  testWidgets(
    'Home pull-to-refresh clears Refreshing Quotes banner when refresh completes immediately under reduced motion',
    (WidgetTester tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      container.assetRepository.pendingPortfolioRefresh = null;
      container.assetRepository.items = const <AssetEntity>[];
      container.liabilityRepository.items = const <LiabilityEntity>[];

      await open(
        tester,
        HomeScreen(
          onOpenAssetEditor: (_, _) {},
          onOpenLiabilityEditor: (_, _) {},
          onManagePortfolios: () {},
          onOpenSettings: () {},
        ),
      );

      await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(container.fxRepository.refreshes, 1);
      expect(container.assetRepository.portfolioRefreshes, 1);
      expect(find.text('Refreshing Quotes'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Updated 2 price(s)'), findsOneWidget);
    },
  );

  testWidgets(
    'Branding is standardized across phone shell, wide rail, editors, settings colophon, about, lock, and whats new',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      seedHoldings();
      await container.settingsRepository.setBaseCurrency('USD');
      await container.settingsRepository.setLastSeenVersion(
        AppReleaseNotes.currentVersion,
      );

      // 1. Phone (< 600dp): Home shows 26dp OkanzoMark; Statistics & Portfolios
      // share 56dp/24dp AppBar geometry and Settings action without repeating mark.
      await open(tester, const AppShell());
      expect(
        find.byKey(const ValueKey<String>('home-brand-mark')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('rail-brand-mark')),
        findsNothing,
      );
      final AppBar homeBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(homeBar.toolbarHeight, 56);
      expect(homeBar.titleSpacing, 24);

      await tester.tap(find.text('Statistics'));
      await tester.pumpAndSettle();
      expect(find.byType(OkanzoMark), findsNothing);
      final AppBar statsBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(statsBar.toolbarHeight, 56);
      expect(statsBar.titleSpacing, 24);
      expect(find.byTooltip('Settings'), findsOneWidget);

      await tester.tap(find.text('Portfolios'));
      await tester.pumpAndSettle();
      expect(find.byType(OkanzoMark), findsNothing);
      final AppBar portfoliosBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(portfoliosBar.toolbarHeight, 56);
      expect(portfoliosBar.titleSpacing, 24);
      expect(find.byTooltip('Settings'), findsOneWidget);

      // 2. Settings root: clean AppBar with zero OKANZO text + brand colophon.
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('OKANZO'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('settings-brand-colophon')),
        findsOneWidget,
      );
      await _tap(tester, find.text('Appearance'));
      expect(find.text('OKANZO'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('settings-brand-colophon')),
        findsNothing,
      );
      await _tap(tester, find.byTooltip('Back'));
      await _tap(tester, find.byTooltip('Back'));

      // 3. Add/Edit Holding: clean AppBar without centered OKANZO or duplicate portfolio text.
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Add holding'));
      await _tap(tester, find.text('An asset'));
      expect(find.byType(AssetEditScreen), findsOneWidget);
      expect(find.text('OKANZO'), findsNothing);
      expect(tester.widget<AppBar>(find.byType(AppBar)).title, isNull);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(HoldingPortfolioLabel),
        ),
        findsNothing,
      );
      expect(find.byType(HoldingPortfolioLabel), findsOneWidget);
      await _tap(tester, find.text('Liability / I owe'));
      expect(find.byType(LiabilityEditScreen), findsOneWidget);
      expect(find.text('OKANZO'), findsNothing);
      expect(tester.widget<AppBar>(find.byType(AppBar)).title, isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 4. Wide window (>= 600dp): NavigationRail.leading carries the single
      // 32dp OkanzoMark without remounting HomeScreen, and short-wide windows
      // keep every rail destination scrollable and reachable without overflow.
      final Element homeElement = tester.element(find.byType(HomeScreen));
      tester.view.physicalSize = const Size(840, 680);
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(HomeScreen)), same(homeElement));
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(
        tester.widget<NavigationRail>(find.byType(NavigationRail)).scrollable,
        isTrue,
      );
      expect(
        find.byKey(const ValueKey<String>('rail-brand-mark')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('home-brand-mark')),
        findsNothing,
      );

      tester.view.physicalSize = const Size(700, 220);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final Finder railScrollable = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byType(Scrollable),
      );
      expect(railScrollable, findsOneWidget);
      expect(
        tester.state<ScrollableState>(railScrollable).position.maxScrollExtent,
        greaterThan(0),
      );
      await tester.scrollUntilVisible(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Portfolios'),
        ),
        48,
        scrollable: railScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Portfolios'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(PortfolioScreen), findsOneWidget);
      await tester.scrollUntilVisible(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Statistics'),
        ),
        -48,
        scrollable: railScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Statistics'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(StatisticsScreen), findsOneWidget);
      await tester.scrollUntilVisible(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Home'),
        ),
        -48,
        scrollable: railScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Home'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(HomeScreen)), same(homeElement));
      expect(tester.takeException(), isNull);

      // 5. LockScreen uses OkanzoVaultMark instead of a generic padlock box,
      // and Android 12+ (API 31+) light/night LaunchThemes wire launch_mark.
      tester.view.physicalSize = const Size(412, 915);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await open(tester, LockScreen(onUnlock: () async {}));
      expect(find.byType(OkanzoVaultMark), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('lock-brand-mark')),
        findsOneWidget,
      );
      final String splashDrawable = File(
        'android/app/src/main/res/drawable/launch_splash.xml',
      ).readAsStringSync();
      expect(splashDrawable, contains('@drawable/launch_mark'));
      for (final String stylePath in <String>[
        'android/app/src/main/res/values-v31/styles.xml',
        'android/app/src/main/res/values-night-v31/styles.xml',
      ]) {
        final String xml = File(stylePath).readAsStringSync();
        expect(
          xml,
          contains(
            '<item name="android:windowSplashScreenBackground">@color/window_background</item>',
          ),
        );
        expect(
          xml,
          contains(
            '<item name="android:windowSplashScreenAnimatedIcon">@drawable/launch_splash</item>',
          ),
        );
      }
      expect(tester.takeException(), isNull);
    },
  );
}
