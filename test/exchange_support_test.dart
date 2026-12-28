import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:okanzo/data/local/app_database.dart';
import 'package:okanzo/data/local/dao/asset_dao.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/data/local/entity/portfolio_entity.dart';
import 'package:okanzo/data/remote/stock/chart_response.dart';
import 'package:okanzo/data/remote/stock/stock_price_service.dart';
import 'package:okanzo/data/remote/stock/stock_search_service.dart';
import 'package:okanzo/data/repository/asset_repository.dart';
import 'package:okanzo/data/repository/settings_repository.dart';
import 'package:okanzo/data/repository/portfolio_repository.dart';
import 'package:okanzo/data/repository/portfolio_snapshot_repository.dart';
import 'package:okanzo/data/repository/liability_repository.dart';
import 'package:okanzo/data/repository/fx_repository.dart';
import 'package:okanzo/di/app_container.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/stock_exchange.dart';
import 'package:okanzo/l10n/app_localizations.dart';
import 'package:okanzo/ui/asset/asset_edit_screen.dart';
import 'package:okanzo/ui/asset/asset_edit_view_model.dart';
import 'package:okanzo/ui/asset/stock_exchange_field.dart';
import 'package:okanzo/ui/components/form_components.dart';
import 'package:okanzo/ui/components/holding_editor_chrome.dart';
import 'package:okanzo/ui/components/type_icons.dart';
import 'package:okanzo/util/currency_util.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'helpers/fx_test_helpers.dart';
import 'helpers/fake_snapshot_repository.dart';
import 'helpers/picker_helpers.dart';

class _AssetDao extends Fake implements AssetDao {
  final List<AssetEntity> assets = <AssetEntity>[];
  @override
  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      Stream.value(
        assets.where((asset) => asset.portfolioId == portfolioId).toList(),
      );

  @override
  Future<List<AssetEntity>> getForPortfolio(int portfolioId) async => assets
      .where((AssetEntity asset) => asset.portfolioId == portfolioId)
      .toList();

  @override
  Future<AssetEntity?> getById(int id) async {
    for (final AssetEntity asset in assets) {
      if (asset.id == id) return asset;
    }
    return null;
  }

  @override
  Future<int> maxPosition(int portfolioId, AssetType type) async => -1;

  @override
  Future<int> insert(AssetEntity asset) async {
    final int id = assets.length + 1;
    assets.add(asset.copyWith(id: id));
    return id;
  }

  @override
  Future<void> update(AssetEntity asset) async {
    assets[assets.indexWhere((AssetEntity row) => row.id == asset.id)] = asset;
  }

  @override
  Future<void> updatePrice(
    int id,
    double price,
    int timestamp, {
    String? currency,
    String? name,
    String? scheduleJson,
    String? expectedScheduleJson,
  }) async {
    final int index = assets.indexWhere((AssetEntity row) => row.id == id);
    assets[index] = assets[index].copyWith(
      lastPrice: price,
      lastPriceTimestamp: timestamp,
      currency: currency,
      name: name,
      updatedAt: timestamp,
    );
  }

  @override
  Future<int> updatePrices(
    List<
      ({
        int id,
        double price,
        int timestamp,
        String? currency,
        String? name,
        String? scheduleJson,
      })
    >
    updates, {
    Map<int, AssetEntity> expectedMetals = const {},
    Map<int, String?> expectedSchedules = const {},
  }) async {
    for (final ({
          int id,
          double price,
          int timestamp,
          String? currency,
          String? name,
          String? scheduleJson,
        })
        update
        in updates) {
      await updatePrice(
        update.id,
        update.price,
        update.timestamp,
        currency: update.currency,
        name: update.name,
        scheduleJson: update.scheduleJson,
      );
    }
    return updates.length;
  }
}

class _Database extends Fake implements Database {
  final List<Map<String, Object?>> updates = <Map<String, Object?>>[];

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    expect(table, Tables.assets);
    expect(where, 'id = ?');
    expect(whereArgs, <Object?>[1]);
    updates.add(values);
    return 1;
  }

  @override
  Future<void> close() async {}
}

class _Portfolios extends Fake implements PortfolioRepository {
  @override
  Stream<List<PortfolioEntity>> observeAll() =>
      Stream.value(const <PortfolioEntity>[
        PortfolioEntity(
          id: 1,
          name: 'Personal',
          isDefault: true,
          createdAt: 0,
          updatedAt: 0,
        ),
      ]);
}

class _Liabilities extends Fake implements LiabilityRepository {
  @override
  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      Stream.value(const <LiabilityEntity>[]);
}

Finder _marketBox() => find.byWidgetPredicate(
  (Widget widget) =>
      widget.key == const ValueKey<String>('market-search-trigger') ||
      widget.key == const ValueKey<String>('selected-market-holding'),
);

Future<void> _openMarketDialog(WidgetTester tester) async {
  final Finder box = _marketBox();
  await tester.ensureVisible(box);
  await tester.pumpAndSettle();
  await tester.tap(box);
  await tester.pumpAndSettle();
}

Finder get _dialogSearchInput => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);

Future<void> _enterManualTicker(WidgetTester tester, String value) async {
  await _openMarketDialog(tester);
  await tester.enterText(_dialogSearchInput, value);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey<String>('use-manual-ticker')));
  await tester.pumpAndSettle();
}

Finder _editorInput(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) =>
        widget is OptionalCustomNameField && widget.label == label ||
        (widget is LabeledTextField &&
            widget.showLabel &&
            widget.label == label),
  ),
  matching: find.byType(TextField),
);
Finder get _saveButton => find.descendant(
  of: find.byType(HoldingEditorFooter),
  matching: find.byType(FilledButton),
);

class _Container extends Fake implements AppContainer {
  _Container(
    this.assetRepository,
    this.settingsRepository, {
    StockSearchService? searchService,
  }) : stockSearchService =
           searchService ??
           StockSearchService(
             client: MockClient(
               (_) async => http.Response('{"quotes":[]}', 200),
             ),
           );

  @override
  final AssetRepository assetRepository;
  @override
  final PortfolioRepository portfolioRepository = _Portfolios();
  @override
  final LiabilityRepository liabilityRepository = _Liabilities();
  @override
  final FxRepository fxRepository = fxRepositoryForTest();
  @override
  final PortfolioSnapshotRepository snapshotRepository =
      FakeSnapshotRepository();

  @override
  final SettingsRepository settingsRepository;

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  final StockSearchService stockSearchService;
}

class _FailingSettingsRepository extends SettingsRepository {
  _FailingSettingsRepository(super.preferences);

  @override
  Future<void> setPreferredExchanges(List<StockExchange> exchanges) async {
    throw StateError('Storage unavailable');
  }
}

AssetEntity _holding(int id, String symbol) => AssetEntity(
  id: id,
  portfolioId: 1,
  type: AssetType.stock,
  name: symbol,
  currency: 'USD',
  symbol: symbol,
  quantity: 2,
  lastPrice: 10,
  createdAt: 1,
  updatedAt: 2,
);

http.Response _quote(double price, [String? currency]) => http.Response(
  jsonEncode(<String, Object?>{
    'chart': <String, Object?>{
      'result': <Object?>[
        <String, Object?>{
          'meta': <String, Object?>{
            'regularMarketPrice': price,
            'currency': ?currency,
          },
        },
      ],
    },
  }),
  200,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _AssetDao dao;
  late SettingsRepository settings;
  late AssetRepository repository;
  late List<String> requests;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'base_currency': 'EUR',
    });
    settings = SettingsRepository(await SharedPreferences.getInstance());
    addTearDown(settings.dispose);
    dao = _AssetDao();
    requests = <String>[];
    repository = AssetRepository(
      dao,
      StockPriceService(
        StockApi(
          client: MockClient((http.Request request) async {
            final String symbol = request.url.pathSegments.last;
            requests.add(symbol);
            for (final StockExchange exchange in StockExchange.values) {
              if (symbol == exchange.qualify(exchange.example)) {
                return _quote(100, exchange.currency);
              }
            }
            return http.Response(
              '{"chart":{"error":{"description":"Symbol not found"}}}',
              404,
            );
          }),
        ),
      ),
      fxRepositoryForTest(),
    );
  });

  AssetEditViewModel editor({int assetId = 0}) {
    final AssetEditViewModel viewModel = AssetEditViewModel(
      assetRepository: repository,
      settingsRepository: settings,
      portfolioId: 1,
      assetId: assetId,
    );
    addTearDown(viewModel.dispose);
    return viewModel;
  }

  test('selected listings replace the exchange, preserve currency and custom names', () async {
    final AssetEditViewModel viewModel = editor();
    viewModel.onExchangeChange(StockExchange.bse);
    viewModel.onCustomNameChange('My long-term shares');
    await viewModel.onCurrencyChange('EUR');
    viewModel.onSymbolChange('RELIANCE');
    await viewModel.fetchPrice();
    expect(viewModel.form.lastPrice, isNotNull);
    viewModel.onStockSelected(
      const StockSearchResult(
        symbol: 'AAPL',
        name: 'Apple Inc.',
        exchange: 'NASDAQ',
      ),
    );
    expect(viewModel.form.quoteSymbol, 'AAPL');
    expect(viewModel.form.exchange, StockExchange.us);
    expect(viewModel.form.name, 'Apple Inc.');
    expect(viewModel.form.customName, 'My long-term shares');
    expect(viewModel.form.toEntity().displayName, 'My long-term shares');
    expect(viewModel.form.currency, 'EUR');
    expect(viewModel.form.lastPrice, isNull);
    expect(viewModel.form.lastPriceTimestamp, isNull);
    viewModel.onCustomNameChange('');
    viewModel.onStockSelected(
      const StockSearchResult(
        symbol: 'VOD.L',
        name: 'Vodafone Group',
        exchange: 'London',
      ),
    );
    expect(viewModel.form.quoteSymbol, 'VOD.L');
    expect(viewModel.form.exchange, StockExchange.other);
    expect(viewModel.form.name, 'Vodafone Group');
    expect(viewModel.form.customName, isEmpty);
    expect(viewModel.form.toEntity().displayName, 'Vodafone Group');
  });

  testWidgets('company search selects, fetches and saves the exact listing', (
    WidgetTester tester,
  ) async {
    await settings.setPreferredExchanges(<StockExchange>[StockExchange.bse]);
    final List<String> queries = <String>[];
    final StockSearchService search = StockSearchService(
      client: MockClient((http.Request request) async {
        queries.add(request.url.queryParameters['q']!);
        return http.Response(
          '{"quotes":[{"symbol":"AAPL","longname":"Apple Inc.",'
          '"quoteType":"EQUITY","exchDisp":"NASDAQ","isYahooFinance":true}]}',
          200,
        );
      }),
    );
    await tester.pumpWidget(
      AppScope(
        container: _Container(repository, settings, searchService: search),
        child: const MaterialApp(
          home: AssetEditScreen(portfolioId: 1, assetId: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openMarketDialog(tester);
    await tester.enterText(_dialogSearchInput, 'Apple');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Apple Inc.'));
    await tester.tap(find.text('Apple Inc.'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('selected-market-holding')),
      findsOneWidget,
    );
    expect(find.text('AAPL / EUR'), findsOneWidget);
    expect(_editorInput('Custom name (optional)'), findsNothing);
    final Finder customNameToggle = find.byKey(
      const ValueKey<String>('custom-name-toggle'),
    );
    await tester.scrollUntilVisible(
      customNameToggle,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(customNameToggle);
    await tester.tap(customNameToggle);
    await tester.pumpAndSettle();
    final TextField customName = tester.widget<TextField>(
      _editorInput('Custom name (optional)'),
    );
    expect(customName.controller!.text, isEmpty);
    expect(customName.decoration?.hintText, 'Apple Inc.');
    await tester.scrollUntilVisible(
      find.byType(StockExchangeField),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<StockExchangeField>(find.byType(StockExchangeField))
          .selected,
      StockExchange.us,
    );
    await tester.ensureVisible(_editorInput('Quantity'));
    await tester.enterText(_editorInput('Quantity'), '2');
    await tester.pumpAndSettle();
    expect(requests, <String>['AAPL']);
    await tester.ensureVisible(_saveButton);
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();
    expect(dao.assets.single.symbol, 'AAPL');
    expect(dao.assets.single.name, 'Apple Inc.');
    expect(dao.assets.single.customName, isNull);
    expect(dao.assets.single.displayName, 'Apple Inc.');
    expect(dao.assets.single.quantity, 2);
    expect(dao.assets.single.lastPrice, isNotNull);
    expect(queries, <String>['Apple']);
  });

  test('stock and fund editors fetch and save each exchange listing', () async {
    for (final AssetType type in <AssetType>[
      AssetType.stock,
      AssetType.mutualFund,
    ]) {
      for (final StockExchange exchange in StockExchange.values) {
        if (exchange == StockExchange.other) continue;
        final AssetEditViewModel viewModel = editor();
        viewModel.onTypeChange(type);
        viewModel.onNameChange('Holding');
        viewModel.onQuantityChange('2');
        viewModel.onExchangeChange(exchange);
        await viewModel.onCurrencyChange(exchange.currency!);
        viewModel.onSymbolChange(exchange.example);

        await viewModel.fetchPrice();
        await viewModel.save();

        expect(requests.last, exchange.qualify(exchange.example));
        expect(viewModel.form.lastPrice, 100);
        expect(viewModel.form.estimatedValue, 200);
        expect(viewModel.form.currency, exchange.currency);
        expect(dao.assets.last.symbol, requests.last);
        expect(dao.assets.last.currency, exchange.currency);
        expect(dao.assets.last.type, type);
        expect(viewModel.event?.type, AssetEditEventType.saved);
      }
    }
  });

  test(
    'editing a saved listing retains its exchange and full ticker',
    () async {
      dao.assets.add(_holding(1, '0700.HK').copyWith(currency: 'HKD'));
      final AssetEditViewModel viewModel = editor(assetId: 1);
      await Future<void>.delayed(Duration.zero);

      expect(viewModel.form.exchange, StockExchange.hongKong);
      await viewModel.fetchPrice();
      await viewModel.save();

      expect(requests, <String>['0700.HK']);
      expect(dao.assets.single.symbol, '0700.HK');
      expect(dao.assets.single.currency, 'HKD');
      expect(dao.assets.single.lastPrice, 100);
    },
  );

  test(
    'bulk refresh preserves selected currencies and failed prices',
    () async {
      dao.assets.addAll(<AssetEntity>[
        _holding(1, '0700.HK').copyWith(currency: 'HKD'),
        _holding(2, 'RELIANCE.BO').copyWith(currency: 'INR'),
        _holding(3, 'DELISTED.BO'),
      ]);

      final PriceRefreshResult result = await repository.refreshAllPrices(1);

      expect(result.total, 3);
      expect(result.updated, 2);
      expect(result.failed, 1);
      expect(requests, <String>['0700.HK', 'RELIANCE.BO', 'DELISTED.BO']);
      expect(dao.assets[0].currency, 'HKD');
      expect(dao.assets[1].currency, 'INR');
      expect(dao.assets[0].lastPrice, 100);
      expect(dao.assets[1].lastPriceTimestamp, greaterThan(2));
      expect(dao.assets[2].lastPrice, 10);
      expect(dao.assets[2].currency, 'USD');
      expect(dao.assets[2].updatedAt, 2);
    },
  );

  test(
    'refresh without a quote currency keeps the previous price and currency',
    () async {
      dao.assets.add(_holding(1, '0700.HK').copyWith(currency: 'HKD'));
      final AssetRepository noCurrency = AssetRepository(
        dao,
        StockPriceService(
          StockApi(client: MockClient((http.Request _) async => _quote(200))),
        ),
        fxRepositoryForTest(),
      );

      final result = await noCurrency.refreshPrice(dao.assets.single);

      expect(result.isFailure, isTrue);
      expect(dao.assets.single.currency, 'HKD');
      expect(dao.assets.single.lastPrice, 10);
    },
  );

  test(
    'manual London tickers are saved and refreshed in pounds, not pence',
    () async {
      repository = AssetRepository(
        dao,
        StockPriceService(
          StockApi(
            client: MockClient((http.Request request) async {
              expect(request.url.pathSegments.last, 'VOD.L');
              return _quote(125, 'GBp');
            }),
          ),
        ),
        fxRepositoryForTest(),
      );
      final AssetEditViewModel viewModel = editor();
      viewModel.onNameChange('Vodafone');
      viewModel.onSymbolChange('VOD.L');
      await viewModel.onCurrencyChange('GBP');
      viewModel.onQuantityChange('2');

      await viewModel.fetchPrice();
      await viewModel.save();
      expect(viewModel.form.exchange, StockExchange.other);
      expect(viewModel.form.currency, 'GBP');
      expect(viewModel.form.lastPrice, 1.25);
      expect(dao.assets.single.value, 2.5);

      final AssetEntity cached = dao.assets.single.copyWith(
        lastPrice: 100,
        currency: 'GBP',
      );
      await dao.update(cached);
      await repository.refreshPrice(cached);
      expect(dao.assets.single.lastPrice, 1.25);
      expect(dao.assets.single.currency, 'GBP');
      expect(dao.assets.single.value, 2.5);
    },
  );

  test('failed editor lookup surfaces the error', () async {
    final AssetEditViewModel viewModel = editor();
    viewModel.onExchangeChange(StockExchange.bse);
    viewModel.onSymbolChange('DELISTED');

    await viewModel.fetchPrice();

    expect(requests, <String>['DELISTED.BO']);
    expect(viewModel.form.lastPrice, isNull);
    expect(viewModel.form.isFetchingPrice, isFalse);
    expect(viewModel.event?.type, AssetEditEventType.error);
    expect(viewModel.event?.message, contains('Symbol not found'));
  });

  test('an exchange change discards an in-flight quote', () async {
    final Completer<http.Response> response = Completer<http.Response>();
    repository = AssetRepository(
      dao,
      StockPriceService(
        StockApi(client: MockClient((http.Request _) => response.future)),
      ),
      fxRepositoryForTest(),
    );
    final AssetEditViewModel viewModel = editor();
    viewModel.onExchangeChange(StockExchange.hongKong);
    viewModel.onSymbolChange('0700');
    final Future<void> fetching = viewModel.fetchPrice();
    viewModel.onExchangeChange(StockExchange.bse);
    response.complete(_quote(100, 'HKD'));
    await fetching;

    expect(viewModel.form.quoteSymbol, '0700.BO');
    expect(viewModel.form.currency, 'INR');
    expect(viewModel.form.lastPrice, isNull);
    expect(viewModel.form.isFetchingPrice, isFalse);
    expect(viewModel.event?.message, contains('exchange changed'));
  });

  test(
    'DAO updates currency atomically with the quote, only when supplied',
    () async {
      final _Database database = _Database();
      final AppDatabase appDatabase = AppDatabase(database);
      addTearDown(appDatabase.close);
      final AssetDao assetDao = AssetDao(appDatabase);

      await assetDao.updatePrice(1, 100, 123, currency: 'HKD');
      await assetDao.updatePrice(1, 200, 456);

      expect(database.updates[0], <String, Object?>{
        'lastPrice': 100.0,
        'lastPriceTimestamp': 123,
        'updatedAt': 123,
        'currency': 'HKD',
      });
      expect(database.updates[1], <String, Object?>{
        'lastPrice': 200.0,
        'lastPriceTimestamp': 456,
        'updatedAt': 456,
      });
    },
  );

  testWidgets('editor dropdown qualifies BSE and recognizes full HK tickers', (
    WidgetTester tester,
  ) async {
    await settings.setPreferredExchanges(<StockExchange>[
      StockExchange.us,
      StockExchange.bse,
    ]);
    await tester.pumpWidget(
      AppScope(
        container: _Container(repository, settings),
        child: const MaterialApp(
          home: AssetEditScreen(portfolioId: 1, assetId: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder exchangeMenu = find.byType(StockExchangeField);
    await tester.ensureVisible(exchangeMenu);
    await tester.tap(exchangeMenu);
    await tester.pumpAndSettle();
    final Finder bse = find.text('BSE (India)').last;
    await tester.ensureVisible(bse);
    await tester.tap(bse);
    await tester.pumpAndSettle();

    await _enterManualTicker(tester, 'RELIANCE');
    await tester.scrollUntilVisible(
      find.byType(StockExchangeField),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<StockExchangeField>(find.byType(StockExchangeField))
          .selected,
      StockExchange.bse,
    );
    final Finder fetch = find.text('Fetch latest price');
    await Scrollable.ensureVisible(tester.element(fetch), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(fetch);
    await tester.pumpAndSettle();
    expect(requests, <String>['RELIANCE.BO']);
    await tester.scrollUntilVisible(
      find.text('0 × ${CurrencyUtil.format(100, 'INR')}'),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('0 × ${CurrencyUtil.format(100, 'INR')}'), findsOneWidget);

    await _enterManualTicker(tester, '0700.HK');
    await tester.scrollUntilVisible(
      find.byType(StockExchangeField),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<StockExchangeField>(find.byType(StockExchangeField))
          .selected,
      StockExchange.hongKong,
    );
  });

  test(
    'crypto selection keeps the exact pair, currency and exchange state',
    () async {
      dao.assets.add(
        _holding(
          1,
          'BTC-USD',
        ).copyWith(type: AssetType.crypto, currency: 'EUR'),
      );
      final AssetEditViewModel viewModel = editor(assetId: 1);
      await Future<void>.delayed(Duration.zero);
      expect(viewModel.form.lastPrice, isNotNull);
      final StockExchange exchange = viewModel.form.exchange;
      viewModel.onCustomNameChange('');
      viewModel.onStockSelected(
        const StockSearchResult(
          symbol: 'BTC-EUR',
          name: 'Bitcoin EUR',
          exchange: 'CCC',
        ),
      );
      expect(viewModel.form.quoteSymbol, 'BTC-EUR');
      expect(viewModel.form.name, 'Bitcoin EUR');
      expect(viewModel.form.currency, 'EUR');
      expect(viewModel.form.exchange, exchange);
      expect(viewModel.form.lastPrice, isNull);
      viewModel.onCustomNameChange('My Bitcoin');
      viewModel.onStockSelected(
        const StockSearchResult(
          symbol: 'BTC-USD',
          name: 'Bitcoin USD',
          exchange: 'CCC',
        ),
      );
      expect(viewModel.form.quoteSymbol, 'BTC-USD');
      expect(viewModel.form.name, 'Bitcoin USD');
      expect(viewModel.form.customName, 'My Bitcoin');
      await viewModel.save();
      expect(dao.assets.single.symbol, 'BTC-USD');
      expect(dao.assets.single.customName, 'My Bitcoin');
      expect(dao.assets.single.displayName, 'My Bitcoin');
      expect(dao.assets.single.type, AssetType.crypto);
    },
  );

  testWidgets(
    'cryptocurrency editor has typeahead but no stock exchange selector',
    (WidgetTester tester) async {
      dao.assets.add(_holding(1, 'BTC-USD').copyWith(type: AssetType.crypto));
      await tester.pumpWidget(
        AppScope(
          container: _Container(repository, settings),
          child: const MaterialApp(
            home: AssetEditScreen(portfolioId: 1, assetId: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StockExchangeField), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('selected-market-holding')),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_dialogSearchInput).controller?.text,
        'BTC-USD',
      );
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'currency picker converts the price and fetch preserves selection',
    (WidgetTester tester) async {
      dao.assets.add(_holding(1, 'AAPL'));
      await tester.pumpWidget(
        AppScope(
          container: _Container(repository, settings),
          child: const MaterialApp(
            home: AssetEditScreen(portfolioId: 1, assetId: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final Finder currency = find.byType(CurrencySelector);
      await tester.ensureVisible(currency);
      await tester.tap(currency);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('EUR — ${CurrencyUtil.displayName('EUR')}').last,
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<CurrencySelector>(find.byType(CurrencySelector)).currency,
        'EUR',
      );
      expect(find.text('2 × ${CurrencyUtil.format(5, 'EUR')}'), findsOneWidget);
      final Finder fetch = find.text('Fetch latest price');
      await tester.scrollUntilVisible(
        fetch,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(fetch), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(fetch);
      await tester.pumpAndSettle();

      expect(requests, <String>['AAPL']);
      expect(
        find.text('2 × ${CurrencyUtil.format(50, 'EUR')}'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byType(CurrencySelector),
        -100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.widget<CurrencySelector>(find.byType(CurrencySelector)).currency,
        'EUR',
      );
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text(CurrencyUtil.format(100, 'EUR')), findsOneWidget);
    },
  );

  Future<void> openEditor(WidgetTester tester, {int assetId = 0}) async {
    await tester.pumpWidget(
      AppScope(
        container: _Container(repository, settings),
        child: MaterialApp(
          home: AssetEditScreen(portfolioId: 1, assetId: assetId),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<List<String>> menuLabels(WidgetTester tester) =>
      pickerLabels(tester, find.byType(StockExchangeField));

  Future<void> openPreferences(WidgetTester tester) async {
    final Finder menu = find.byType(StockExchangeField);
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text(StockExchangeField.manageLabel).last);
    await tester.pumpAndSettle();
    expect(find.text('Preferred exchanges'), findsOneWidget);
  }

  Future<void> togglePreference(
    WidgetTester tester,
    StockExchange exchange,
  ) async {
    final Finder checkbox = find.byKey(ValueKey<StockExchange>(exchange));
    await tester.scrollUntilVisible(
      checkbox,
      120,
      scrollable: find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
  }

  Future<void> savePreferences(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Save'),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('default dropdown has only US and the final preference action', (
    WidgetTester tester,
  ) async {
    await openEditor(tester);

    expect(await menuLabels(tester), <String>[
      StockExchange.us.displayName,
      StockExchangeField.manageLabel,
    ]);
  });

  testWidgets('exchange picker searches listings and preserves the shortlist', (
    WidgetTester tester,
  ) async {
    await settings.setPreferredExchanges(<StockExchange>[
      StockExchange.us,
      StockExchange.bse,
    ]);
    await openEditor(tester);
    final Finder selector = find.byType(StockExchangeField);
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    final Finder dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('MARKET LISTING')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('Adds .BO automatically'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<ListTile>(
            find.descendant(
              of: dialog,
              matching: find.widgetWithText(
                ListTile,
                StockExchange.us.displayName,
              ),
            ),
          )
          .trailing,
      isNotNull,
    );
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      ' .bo ',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialog, matching: find.byType(ListTile)),
      findsOneWidget,
    );
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      ' bSe ',
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialog, matching: find.byType(ListTile)),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: dialog,
        matching: find.widgetWithText(ListTile, StockExchange.bse.displayName),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<StockExchangeField>(selector).selected,
      StockExchange.bse,
    );
    expect(settings.current.preferredExchanges, <StockExchange>[
      StockExchange.us,
      StockExchange.bse,
    ]);
  });

  testWidgets('checkbox preferences update the dropdown and persist', (
    WidgetTester tester,
  ) async {
    await openEditor(tester);
    await openPreferences(tester);
    await togglePreference(tester, StockExchange.bse);
    await savePreferences(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(await menuLabels(tester), <String>[
      StockExchange.us.displayName,
      StockExchange.bse.displayName,
      StockExchangeField.manageLabel,
    ]);
    expect(settings.current.preferredExchanges, <StockExchange>[
      StockExchange.us,
      StockExchange.bse,
    ]);
    expect(
      tester
          .widget<StockExchangeField>(find.byType(StockExchangeField))
          .selected,
      StockExchange.us,
    );
  });

  testWidgets('cancel and dismiss do not save checkbox changes', (
    WidgetTester tester,
  ) async {
    await openEditor(tester);
    await openPreferences(tester);
    await togglePreference(tester, StockExchange.us);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Cancel'),
      ),
    );
    await tester.pumpAndSettle();
    expect(settings.current.preferredExchanges, <StockExchange>[
      StockExchange.us,
    ]);

    await openPreferences(tester);
    await togglePreference(tester, StockExchange.us);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(settings.current.preferredExchanges, <StockExchange>[
      StockExchange.us,
    ]);
  });

  testWidgets(
    'none selected leaves only the management option and no selection',
    (WidgetTester tester) async {
      await openEditor(tester);
      await openPreferences(tester);
      await togglePreference(tester, StockExchange.us);
      await savePreferences(tester);

      expect(settings.current.preferredExchanges, isEmpty);
      expect(await menuLabels(tester), <String>[
        StockExchangeField.manageLabel,
      ]);
      expect(
        tester
            .widget<StockExchangeField>(find.byType(StockExchangeField))
            .selected,
        isNull,
      );
      await openPreferences(tester);
      await togglePreference(tester, StockExchange.bse);
      await savePreferences(tester);
      expect(await menuLabels(tester), <String>[
        StockExchange.bse.displayName,
        StockExchangeField.manageLabel,
      ]);
      expect(
        tester
            .widget<StockExchangeField>(find.byType(StockExchangeField))
            .selected,
        StockExchange.bse,
      );
    },
  );

  testWidgets('removing a saved holding exchange does not change its quote', (
    WidgetTester tester,
  ) async {
    dao.assets.add(_holding(1, '0700.HK').copyWith(currency: 'HKD'));
    await settings.setPreferredExchanges(<StockExchange>[
      StockExchange.us,
      StockExchange.hongKong,
    ]);
    await openEditor(tester, assetId: 1);
    await openPreferences(tester);
    await togglePreference(tester, StockExchange.hongKong);
    await savePreferences(tester);

    expect(await menuLabels(tester), <String>[
      StockExchange.us.displayName,
      StockExchangeField.manageLabel,
    ]);
    expect(find.text(StockExchange.hongKong.displayName), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('2 × ${CurrencyUtil.format(10, 'HKD')}'),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('2 × ${CurrencyUtil.format(10, 'HKD')}'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('selected-market-holding')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_dialogSearchInput).controller?.text,
      '0700.HK',
    );
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'funds use the same shortlist and blank forms use its first exchange',
    (WidgetTester tester) async {
      await settings.setPreferredExchanges(<StockExchange>[StockExchange.bse]);
      await openEditor(tester);
      expect(
        tester
            .widget<StockExchangeField>(find.byType(StockExchangeField))
            .selected,
        StockExchange.bse,
      );
      final Finder typeMenu = find.byType(DropdownSelector<AssetType>);
      await tester.tap(typeMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text(AssetType.mutualFund.displayName).last);
      await tester.pumpAndSettle();

      expect(await menuLabels(tester), <String>[
        StockExchange.bse.displayName,
        StockExchangeField.manageLabel,
      ]);
    },
  );

  testWidgets('failed preference save is visible and keeps the dialog open', (
    WidgetTester tester,
  ) async {
    settings = _FailingSettingsRepository(
      await SharedPreferences.getInstance(),
    );
    addTearDown(settings.dispose);
    await openEditor(tester);
    await openPreferences(tester);
    await togglePreference(tester, StockExchange.us);
    await savePreferences(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.textContaining("Couldn't save preferred exchanges:"),
      findsOneWidget,
    );
    expect(settings.current.preferredExchanges, <StockExchange>[
      StockExchange.us,
    ]);
    expect(find.widgetWithText(TextButton, 'Save'), findsWidgets);
  });

  testWidgets(
    'tapping Save without manual Fetch latest price fetches quote and saves even with open suggestions',
    (WidgetTester tester) async {
      final StockSearchService search = StockSearchService(
        client: MockClient(
          (_) async => http.Response(
            '{"quotes":['
            '{"symbol":"AAPL","longname":"Apple Inc.","quoteType":"EQUITY","exchDisp":"NASDAQ","isYahooFinance":true},'
            '{"symbol":"MSFT","longname":"Microsoft","quoteType":"EQUITY","exchDisp":"NASDAQ","isYahooFinance":true}'
            ']}',
            200,
          ),
        ),
      );
      await tester.pumpWidget(
        AppScope(
          container: _Container(repository, settings, searchService: search),
          child: MaterialApp(
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const AssetEditScreen(portfolioId: 1, assetId: 0),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(_editorInput('Quantity'), '4');
      await _enterManualTicker(tester, 'AAPL');

      final Finder save = _saveButton;
      await tester.scrollUntilVisible(
        save,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(save),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 80));
      await finger.up();
      await tester.pumpAndSettle();

      expect(find.byType(AssetEditScreen), findsNothing);
      expect(requests, <String>['AAPL']);
      expect(dao.assets.single.symbol, 'AAPL');
      expect(dao.assets.single.quantity, 4);
      expect(dao.assets.single.lastPrice, 50);
    },
  );

  testWidgets(
    'saving offline closes the editor and shows a localized non-intrusive SnackBar',
    (WidgetTester tester) async {
      final AssetRepository offlineRepo = AssetRepository(
        dao,
        StockPriceService(
          StockApi(
            client: MockClient(
              (_) async => throw const SocketException('No internet'),
            ),
          ),
        ),
        fxRepositoryForTest(),
      );
      final StockSearchService offlineSearch = StockSearchService(
        client: MockClient((_) async => throw const SocketException('Offline')),
      );
      await tester.pumpWidget(
        AppScope(
          container: _Container(
            offlineRepo,
            settings,
            searchService: offlineSearch,
          ),
          child: MaterialApp(
            locale: const Locale('es'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const AssetEditScreen(portfolioId: 1, assetId: 0),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      const AppLocalizations es = AppLocalizations(Locale('es'));
      await _openMarketDialog(tester);
      await tester.enterText(_dialogSearchInput, 'AAPL');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        find.text(
          es.text(
            'No internet connection. Enter a ticker manually to save offline.',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey<String>('use-manual-ticker')));
      await tester.pumpAndSettle();
      await tester.enterText(_editorInput(es.text('Quantity')), '2');
      final Finder save = _saveButton;
      await tester.scrollUntilVisible(
        save,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.byType(AssetEditScreen), findsNothing);
      expect(dao.assets.single.symbol, 'AAPL');
      expect(dao.assets.single.lastPrice, isNull);
      expect(
        find.text(
          es.text(
            'No internet connection. Saved without latest price — refresh when online.',
          ),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('Back and confirmed discard abort an in-flight auto-fetch save', (
    WidgetTester tester,
  ) async {
    final Completer<http.Response> pendingQuote = Completer<http.Response>();
    final AssetRepository slowRepo = AssetRepository(
      dao,
      StockPriceService(
        StockApi(client: MockClient((_) => pendingQuote.future)),
      ),
      fxRepositoryForTest(),
    );
    await tester.pumpWidget(
      AppScope(
        container: _Container(slowRepo, settings),
        child: MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        const AssetEditScreen(portfolioId: 1, assetId: 0),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await _enterManualTicker(tester, 'AAPL');
    await tester.enterText(_editorInput('Quantity'), '3');

    final Finder save = _saveButton;
    await tester.scrollUntilVisible(
      save,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(AssetEditScreen), findsNothing);

    pendingQuote.complete(_quote(200, 'USD'));
    await tester.pumpAndSettle();
    expect(dao.assets, isEmpty);
  });

  testWidgets(
    'exchange dropdown and preferred exchanges dialog show intuitive icons',
    (WidgetTester tester) async {
      await settings.setPreferredExchanges(<StockExchange>[
        StockExchange.us,
        StockExchange.euronextParis,
        StockExchange.bse,
        StockExchange.other,
      ]);
      await openEditor(tester);

      final Finder exchangeMenu = find.byType(StockExchangeField);
      expect(
        tester
            .widget<PickerChip>(
              find.descendant(
                of: exchangeMenu,
                matching: find.byType(PickerChip),
              ),
            )
            .icon,
        Icons.candlestick_chart,
      );

      await tester.ensureVisible(exchangeMenu);
      await tester.tap(exchangeMenu);
      await tester.pumpAndSettle();
      final List<IconData?> menuIcons = tester
          .widgetList<ListTile>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(ListTile),
            ),
          )
          .map((ListTile item) => (item.leading! as Icon).icon)
          .toList();
      expect(menuIcons, <IconData>[
        Icons.candlestick_chart,
        Icons.hub_outlined,
        Icons.account_balance,
        Icons.public,
        Icons.tune,
      ]);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();

      await openPreferences(tester);
      for (final StockExchange exchange in <StockExchange>[
        StockExchange.us,
        StockExchange.euronextParis,
        StockExchange.tokyo,
        StockExchange.bse,
        StockExchange.other,
      ]) {
        final Finder tileFinder = find.byKey(ValueKey<StockExchange>(exchange));
        await tester.scrollUntilVisible(
          tileFinder,
          120,
          scrollable: find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Scrollable),
          ),
        );
        final CheckboxListTile tile = tester.widget(tileFinder);
        expect((tile.secondary! as Icon).icon, stockExchangeIcon(exchange));
      }
    },
  );
}
