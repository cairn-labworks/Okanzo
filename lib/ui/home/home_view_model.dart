import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/local/entity/asset_entity.dart';
import '../../data/local/entity/liability_entity.dart';
import '../../data/local/entity/portfolio_entity.dart';
import '../../data/local/entity/portfolio_snapshot_entity.dart';
import '../../data/repository/asset_repository.dart';
import '../../data/repository/currency_converter.dart';
import '../../data/repository/fx_repository.dart';
import '../../data/repository/liability_repository.dart';
import '../../data/repository/portfolio_repository.dart';
import '../../data/repository/portfolio_snapshot_repository.dart';
import '../../data/repository/settings_repository.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/liability_type.dart';
import '../../domain/model/net_worth_summary.dart';
import '../../domain/model/net_worth_trend.dart';
import '../../util/category_order.dart';
import '../../util/collections.dart';
import '../../util/local_day.dart';
import '../../util/result.dart';
import 'category_groups.dart';

/// Everything the home screen renders.
class HomeState {
  const HomeState({
    this.loading = true,
    this.portfolios = const <PortfolioEntity>[],
    this.activePortfolio,
    this.baseCurrency = 'USD',
    this.displayInUsd = false,
    NetWorthSummary? summary,
    this.trendSeries,
    this.assetGroups = const <AssetCategoryGroup>[],
    this.liabilityGroups = const <LiabilityCategoryGroup>[],
    this.asOf,
    this.isRefreshing = false,
    this.hideBalances = false,
    this.simpleNetWorth = false,
    this.netWorthHistoryEnabled = true,
  }) : _summary = summary;

  final bool loading;
  final List<PortfolioEntity> portfolios;
  final PortfolioEntity? activePortfolio;
  final String baseCurrency;
  final bool displayInUsd;
  final NetWorthSummary? _summary;
  final TrendSeries? trendSeries;
  final List<AssetCategoryGroup> assetGroups;
  final List<LiabilityCategoryGroup> liabilityGroups;

  /// The local day the amounts are for. Anything that evaluates a holding's
  /// schedule beside them must use it too, or the two can disagree after
  /// midnight.
  final DateTime? asOf;
  final bool isRefreshing;
  final bool hideBalances;
  final bool simpleNetWorth;
  final bool netWorthHistoryEnabled;

  String get displayCurrency =>
      displayInUsd && baseCurrency != 'USD' ? 'USD' : baseCurrency;

  NetWorthSummary get summary =>
      _summary ?? NetWorthSummary.empty(displayCurrency);

  bool get hasAnyAssets => assetGroups.isNotEmpty;

  bool get hasAnyLiabilities => liabilityGroups.isNotEmpty;

  bool get hasApproximateAssetConversions => assetGroups.any(
    (AssetCategoryGroup group) =>
        group.items.any((AssetLine line) => line.isConversionApproximate),
  );

  bool get hasApproximateLiabilityConversions => liabilityGroups.any(
    (LiabilityCategoryGroup group) =>
        group.items.any((LiabilityLine line) => line.isConversionApproximate),
  );
}

/// Drives the home screen: keeps the active portfolio, its holdings and the
/// converted net-worth summary in sync with the database and settings.
class HomeViewModel extends ChangeNotifier {
  HomeViewModel({
    required SettingsRepository settingsRepository,
    required PortfolioRepository portfolioRepository,
    required AssetRepository assetRepository,
    required LiabilityRepository liabilityRepository,
    required FxRepository fxRepository,
    PortfolioSnapshotRepository? snapshotRepository,
    DateTime Function()? clock,
  }) : _settingsRepository = settingsRepository,
       _portfolioRepository = portfolioRepository,
       _assetRepository = assetRepository,
       _liabilityRepository = liabilityRepository,
       _fxRepository = fxRepository,
       _snapshotRepository = snapshotRepository,
       _clock = clock ?? DateTime.now {
    _start();
  }

  final SettingsRepository _settingsRepository;
  final PortfolioRepository _portfolioRepository;
  final AssetRepository _assetRepository;
  final LiabilityRepository _liabilityRepository;
  final FxRepository _fxRepository;
  final PortfolioSnapshotRepository? _snapshotRepository;
  final DateTime Function() _clock;

  StreamSubscription<AppSettings>? _settingsSub;
  StreamSubscription<List<PortfolioEntity>>? _portfolioSub;
  StreamSubscription<CurrencyConverter>? _converterSub;
  StreamSubscription<List<AssetEntity>>? _assetSub;
  StreamSubscription<List<LiabilityEntity>>? _liabilitySub;
  StreamSubscription<List<PortfolioSnapshotEntity>>? _snapshotSub;

  AppSettings? _settings;
  List<PortfolioEntity> _portfolios = const <PortfolioEntity>[];
  CurrencyConverter _converter = const CurrencyConverter.empty();
  List<AssetEntity> _assets = const <AssetEntity>[];
  List<LiabilityEntity> _liabilities = const <LiabilityEntity>[];
  List<PortfolioSnapshotEntity> _snapshots = const <PortfolioSnapshotEntity>[];
  int? _defaultPortfolioId;
  int? _watchedPortfolioId;
  bool _refreshing = false;
  bool _displayInUsd = false;
  bool _loadedPortfolios = false;
  bool _loadedAssets = false;
  bool _loadedLiabilities = false;
  bool _ensuringDefaultPortfolio = false;
  bool _startedBackgroundFxCheck = false;
  bool _recordedOpenSnapshot = false;
  final Set<int> _recordedPortfolioIds = <int>{};
  bool _disposed = false;

  /// The local day the amounts below were worked out for.
  DateTime? _valuedOn;

  // Memoized derived slices keyed by stream revision counters so toggling
  // UI-only flags (hideBalances, simpleNetWorth, isRefreshing) or updating
  // snapshots/order never re-converts holdings, even if a test mutates a list.
  int _assetVersion = 0;
  int _liabilityVersion = 0;
  int _snapshotVersion = 0;
  int _converterVersion = 0;

  int _memoAssetVersion = -1;
  int _memoAssetConverterVersion = -1;
  String? _memoAssetCurrency;
  Map<AssetType, AssetCategoryGroup> _memoAssetGroupMap =
      const <AssetType, AssetCategoryGroup>{};
  List<CategoryTotal> _memoAssetBreakdown = const <CategoryTotal>[];
  double _memoTotalAssets = 0;
  bool _memoAssetSummaryApprox = false;
  List<AssetCategoryGroup> _memoOrderedAssetGroups =
      const <AssetCategoryGroup>[];
  int? _memoAssetOrderPortfolioId;

  int _memoLiabilityVersion = -1;
  int _memoLiabilityConverterVersion = -1;
  String? _memoLiabilityCurrency;
  Map<LiabilityType, LiabilityCategoryGroup> _memoLiabilityGroupMap =
      const <LiabilityType, LiabilityCategoryGroup>{};
  List<CategoryTotal> _memoLiabilityBreakdown = const <CategoryTotal>[];
  double _memoTotalLiabilities = 0;
  bool _memoLiabilitySummaryApprox = false;
  List<LiabilityCategoryGroup> _memoOrderedLiabilityGroups =
      const <LiabilityCategoryGroup>[];
  int? _memoLiabilityOrderPortfolioId;

  int _memoSnapshotVersion = -1;
  int _memoTrendConverterVersion = -1;
  String? _memoTrendCurrency;
  TrendSeries? _memoTrendSeries;

  HomeState _state = const HomeState();
  String? _message;

  HomeState get state => _state;

  /// A one-shot user-facing message (snackbar), cleared by [consumeMessage].
  String? get message => _message;

  Future<void> _start() async {
    _settingsSub = _settingsRepository.settings.listen((AppSettings settings) {
      final AppSettings? previous = _settings;
      _settings = settings;
      if (previous != null && previous.baseCurrency != settings.baseCurrency) {
        _displayInUsd = false;
      }
      if (previous != null &&
          previous.selectedPortfolioId == settings.selectedPortfolioId &&
          previous.baseCurrency == settings.baseCurrency &&
          previous.hideBalances == settings.hideBalances &&
          previous.simpleNetWorth == settings.simpleNetWorth &&
          previous.netWorthHistoryEnabled == settings.netWorthHistoryEnabled &&
          !_categoryOrderChanged(settings.selectedPortfolioId)) {
        return;
      }
      _rebuild();
    });
    _portfolioSub = _portfolioRepository.observeAll().listen((
      List<PortfolioEntity> portfolios,
    ) {
      final int? nextDefaultId = defaultPortfolioId(portfolios);
      if (nextDefaultId != null) {
        final int? previousDefaultId = _defaultPortfolioId;
        _defaultPortfolioId = nextDefaultId;
        if (previousDefaultId != null &&
            previousDefaultId != nextDefaultId &&
            _settingsRepository.current.selectedPortfolioId != null) {
          unawaited(_settingsRepository.setSelectedPortfolioId(null));
          _settings = _settingsRepository.current;
        }
      } else {
        if (!_ensuringDefaultPortfolio) {
          _ensuringDefaultPortfolio = true;
          unawaited(
            _portfolioRepository.ensureDefaultPortfolio().whenComplete(() {
              _ensuringDefaultPortfolio = false;
            }),
          );
        }
        if (portfolios.isEmpty) return;
      }
      _portfolios = portfolios;
      _loadedPortfolios = true;
      _rebuild();
    });
    _converterSub = _fxRepository.converter.listen((CurrencyConverter value) {
      _converter = value;
      _converterVersion++;
      _rebuild();
    });
  }

  List<String> _lastAssetCategoryOrder = const <String>[];
  List<String> _lastLiabilityCategoryOrder = const <String>[];

  bool _categoryOrderChanged(int? selectedPortfolioId) {
    final int? portfolioId = selectedPortfolioId ?? _state.activePortfolio?.id;
    if (portfolioId == null) return false;
    return !listEquals(
          _lastAssetCategoryOrder,
          _settingsRepository.categoryOrder(portfolioId, CategorySection.asset),
        ) ||
        !listEquals(
          _lastLiabilityCategoryOrder,
          _settingsRepository.categoryOrder(
            portfolioId,
            CategorySection.liability,
          ),
        );
  }

  void selectPortfolio(int id) =>
      unawaited(_settingsRepository.setSelectedPortfolioId(id));

  void toggleHideBalances() =>
      unawaited(_settingsRepository.setHideBalances(!_state.hideBalances));

  void toggleDisplayCurrency() {
    if (_state.baseCurrency == 'USD') return;
    _displayInUsd = !_displayInUsd;
    _rebuild();
  }

  /// Brings amounts up to date when the app returns to the foreground after the
  /// local day has changed. On the same day there is nothing to do.
  void onAppResumed() {
    final DateTime? valuedOn = _valuedOn;
    if (valuedOn == null || valuedOn == localDay(_clock())) return;
    _rebuild();
  }

  Future<void> refresh() async {
    final PortfolioEntity? active = _state.activePortfolio;
    if (active == null || _refreshing) return;
    _refreshing = true;
    _rebuild();
    // Run FX fetch and market quote fetches concurrently; FxRepository awaits
    // the in-flight FX refresh before converting any fetched quote.
    final (Result<void> fxResult, PriceRefreshResult result) = await (
      _fxRepository.refreshRates(),
      _assetRepository.refreshAllPrices(active.id),
    ).wait;
    try {
      await _snapshotRepository?.recordForPortfolio(active.id);
    } on Object {
      // Snapshot capture must never block completing a refresh.
    }
    _refreshing = false;
    _message = result.total == 0
        ? (fxResult.isOffline ? Result.offlineMessage : 'Prices up to date')
        : result.failed == 0
        ? 'Updated ${result.updated} price(s)'
        : result.offline
        ? Result.offlineMessage
        : 'Updated ${result.updated}, ${result.failed} failed';
    _rebuild();
  }

  /// Persists a new order of asset category cards.
  void onAssetCategoriesReordered(List<AssetType> orderedTypes) {
    final PortfolioEntity? active = _state.activePortfolio;
    if (active == null) return;
    unawaited(
      _settingsRepository.setCategoryOrder(
        active.id,
        CategorySection.asset,
        <String>[for (final AssetType type in orderedTypes) type.storageName],
      ),
    );
  }

  void onLiabilityCategoriesReordered(List<LiabilityType> orderedTypes) {
    final PortfolioEntity? active = _state.activePortfolio;
    if (active == null) return;
    unawaited(
      _settingsRepository.setCategoryOrder(
        active.id,
        CategorySection.liability,
        <String>[
          for (final LiabilityType type in orderedTypes) type.storageName,
        ],
      ),
    );
  }

  /// Persists a new order of asset items within a single type.
  Future<void> onAssetItemsReordered(List<int> orderedIds) =>
      _assetRepository.updateOrder(orderedIds);

  Future<void> onLiabilityItemsReordered(List<int> orderedIds) =>
      _liabilityRepository.updateOrder(orderedIds);

  void consumeMessage() {
    _message = null;
  }

  void _rebuild() {
    if (_disposed) return;
    final AppSettings? settings = _settings;
    if (settings == null) return;

    final bool effectiveDisplayUsd =
        _displayInUsd && settings.baseCurrency != 'USD';
    final String effectiveCurrency = effectiveDisplayUsd
        ? 'USD'
        : settings.baseCurrency;

    if (!_loadedPortfolios) {
      _state = HomeState(
        loading: true,
        baseCurrency: settings.baseCurrency,
        displayInUsd: effectiveDisplayUsd,
        isRefreshing: _refreshing,
        hideBalances: settings.hideBalances,
        simpleNetWorth: settings.simpleNetWorth,
      );
      notifyListeners();
      return;
    }

    final PortfolioEntity? active = resolveActivePortfolio(
      _portfolios,
      settings.selectedPortfolioId,
    );
    _watchPortfolio(active?.id);

    if (active == null) {
      _scheduleBackgroundFxCheck();
      _state = HomeState(
        loading: false,
        portfolios: _portfolios,
        baseCurrency: settings.baseCurrency,
        displayInUsd: effectiveDisplayUsd,
        isRefreshing: _refreshing,
        hideBalances: settings.hideBalances,
        simpleNetWorth: settings.simpleNetWorth,
      );
      notifyListeners();
      return;
    }

    if (!_loadedAssets || !_loadedLiabilities) {
      _state = HomeState(
        loading: true,
        portfolios: _portfolios,
        activePortfolio: active,
        baseCurrency: settings.baseCurrency,
        displayInUsd: effectiveDisplayUsd,
        isRefreshing: _refreshing,
        hideBalances: settings.hideBalances,
        simpleNetWorth: settings.simpleNetWorth,
      );
      notifyListeners();
      return;
    }

    // Holdings with a schedule change value when the day does, without a
    // database write, so a new day makes every cached amount out of date. It
    // also gets its own history record.
    final DateTime today = localDay(_clock());
    if (_valuedOn != today) {
      _valuedOn = today;
      _assetVersion++;
      _liabilityVersion++;
      _recordedOpenSnapshot = false;
      _recordedPortfolioIds.clear();
    }

    _scheduleBackgroundFxCheck();
    if (settings.netWorthHistoryEnabled) {
      _scheduleOpenSnapshot(active.id);
    }

    final List<AssetCategoryGroup> assetGroups = _resolveAssetGroups(
      active.id,
      effectiveCurrency,
      today,
    );
    final List<LiabilityCategoryGroup> liabilityGroups =
        _resolveLiabilityGroups(active.id, effectiveCurrency, today);
    final NetWorthSummary summary = NetWorthSummary(
      baseCurrency: effectiveCurrency,
      totalAssets: _memoTotalAssets,
      totalLiabilities: _memoTotalLiabilities,
      assetBreakdown: _memoAssetBreakdown,
      liabilityBreakdown: _memoLiabilityBreakdown,
      hasApproximateConversions:
          _memoAssetSummaryApprox || _memoLiabilitySummaryApprox,
    );
    final TrendSeries? trendSeries = settings.netWorthHistoryEnabled
        ? _resolveTrendSeries(effectiveCurrency)
        : null;

    _state = HomeState(
      loading: false,
      portfolios: _portfolios,
      activePortfolio: active,
      baseCurrency: settings.baseCurrency,
      displayInUsd: effectiveDisplayUsd,
      summary: summary,
      trendSeries: trendSeries,
      assetGroups: assetGroups,
      liabilityGroups: liabilityGroups,
      asOf: today,
      isRefreshing: _refreshing,
      hideBalances: settings.hideBalances,
      simpleNetWorth: settings.simpleNetWorth,
      netWorthHistoryEnabled: settings.netWorthHistoryEnabled,
    );
    notifyListeners();
  }

  void _scheduleBackgroundFxCheck() {
    if (_startedBackgroundFxCheck) return;
    _startedBackgroundFxCheck = true;
    unawaited(_fxRepository.ensureFreshRates());
  }

  void _scheduleOpenSnapshot(int activePortfolioId) {
    if (_snapshotRepository == null) return;
    if (!_recordedOpenSnapshot) {
      _recordedOpenSnapshot = true;
      for (final PortfolioEntity p in _portfolios) {
        _recordedPortfolioIds.add(p.id);
      }
      _recordedPortfolioIds.add(activePortfolioId);
      unawaited(
        _snapshotRepository.recordAllPortfolios().catchError((Object _) {}),
      );
      return;
    }
    if (_recordedPortfolioIds.add(activePortfolioId)) {
      unawaited(
        _snapshotRepository
            .recordForPortfolio(activePortfolioId)
            .catchError((Object _) {}),
      );
    }
  }

  void _watchPortfolio(int? portfolioId) {
    if (portfolioId == _watchedPortfolioId) return;
    _watchedPortfolioId = portfolioId;
    _assetSub?.cancel();
    _liabilitySub?.cancel();
    _snapshotSub?.cancel();
    _assets = const <AssetEntity>[];
    _liabilities = const <LiabilityEntity>[];
    _snapshots = const <PortfolioSnapshotEntity>[];
    _assetVersion++;
    _liabilityVersion++;
    _snapshotVersion++;
    _loadedAssets = false;
    _loadedLiabilities = false;
    if (portfolioId == null) return;
    _assetSub = _assetRepository.observeForPortfolio(portfolioId).listen((
      List<AssetEntity> assets,
    ) {
      _assets = assets;
      _assetVersion++;
      _loadedAssets = true;
      _rebuild();
    });
    _liabilitySub = _liabilityRepository
        .observeForPortfolio(portfolioId)
        .listen((List<LiabilityEntity> liabilities) {
          _liabilities = liabilities;
          _liabilityVersion++;
          _loadedLiabilities = true;
          _rebuild();
        });
    _snapshotSub = _snapshotRepository?.observeForPortfolio(portfolioId).listen(
      (List<PortfolioSnapshotEntity> snapshots) {
        _snapshots = snapshots;
        _snapshotVersion++;
        _rebuild();
      },
    );
  }

  TrendSeries? _resolveTrendSeries(String baseCurrency) {
    if (_snapshotRepository == null) return null;
    if (_memoSnapshotVersion == _snapshotVersion &&
        _memoTrendConverterVersion == _converterVersion &&
        _memoTrendCurrency == baseCurrency) {
      return _memoTrendSeries;
    }
    _memoSnapshotVersion = _snapshotVersion;
    _memoTrendConverterVersion = _converterVersion;
    _memoTrendCurrency = baseCurrency;
    return _memoTrendSeries = buildTrendSeries(
      snapshots: _snapshots,
      displayCurrency: baseCurrency,
      converter: _converter,
      range: TrendRange.threeMonths,
    );
  }

  List<AssetCategoryGroup> _resolveAssetGroups(
    int portfolioId,
    String baseCurrency,
    DateTime today,
  ) {
    final bool dataChanged =
        _memoAssetVersion != _assetVersion ||
        _memoAssetConverterVersion != _converterVersion ||
        _memoAssetCurrency != baseCurrency;
    if (dataChanged) {
      _memoAssetVersion = _assetVersion;
      _memoAssetConverterVersion = _converterVersion;
      _memoAssetCurrency = baseCurrency;
      final Map<AssetType, List<AssetEntity>> byType =
          groupBy<AssetType, AssetEntity>(
            _assets,
            (AssetEntity a) => a.type.displayCategory,
          );
      final Map<AssetType, AssetCategoryGroup> groupMap =
          <AssetType, AssetCategoryGroup>{};
      final List<CategoryTotal> breakdown = <CategoryTotal>[];
      double totalAssets = 0;
      bool anyApprox = false;
      byType.forEach((AssetType type, List<AssetEntity> items) {
        final List<AssetLine> lines = <AssetLine>[];
        double groupTotal = 0;
        for (final AssetEntity asset in items) {
          final bool canConvert = _converter.canConvertPair(
            asset.currency,
            baseCurrency,
          );
          if (!canConvert) anyApprox = true;
          final double converted = _converter.convert(
            asset.valueAt(today),
            asset.currency,
            baseCurrency,
          );
          groupTotal += converted;
          lines.add(
            AssetLine(
              asset: asset,
              convertedValue: converted,
              isConversionApproximate: asset.isPriced && !canConvert,
            ),
          );
        }
        totalAssets += groupTotal;
        groupMap[type] = AssetCategoryGroup(
          type: type,
          total: groupTotal,
          baseCurrency: baseCurrency,
          items: lines,
        );
        breakdown.add(
          CategoryTotal(
            typeName: type.storageName,
            label: items.first.type.displayName,
            amount: groupTotal,
            count: items.length,
          ),
        );
      });
      _memoAssetGroupMap = groupMap;
      _memoAssetBreakdown = sortedByDescending<CategoryTotal>(
        breakdown,
        (CategoryTotal total) => total.amount,
      );
      _memoTotalAssets = totalAssets;
      _memoAssetSummaryApprox = anyApprox;
    }

    final List<String> savedOrder = _settingsRepository.categoryOrder(
      portfolioId,
      CategorySection.asset,
    );
    if (!dataChanged &&
        _memoAssetOrderPortfolioId == portfolioId &&
        listEquals(_lastAssetCategoryOrder, savedOrder)) {
      return _memoOrderedAssetGroups;
    }
    _lastAssetCategoryOrder = savedOrder;
    _memoAssetOrderPortfolioId = portfolioId;
    final List<AssetType> ordered = orderTypes<AssetType>(
      _memoAssetGroupMap.keys,
      savedOrder,
      (String key) => AssetType.fromName(key).displayCategory,
    );
    return _memoOrderedAssetGroups = List<AssetCategoryGroup>.unmodifiable(
      <AssetCategoryGroup>[
        for (final AssetType type in ordered) _memoAssetGroupMap[type]!,
      ],
    );
  }

  List<LiabilityCategoryGroup> _resolveLiabilityGroups(
    int portfolioId,
    String baseCurrency,
    DateTime today,
  ) {
    final bool dataChanged =
        _memoLiabilityVersion != _liabilityVersion ||
        _memoLiabilityConverterVersion != _converterVersion ||
        _memoLiabilityCurrency != baseCurrency;
    if (dataChanged) {
      _memoLiabilityVersion = _liabilityVersion;
      _memoLiabilityConverterVersion = _converterVersion;
      _memoLiabilityCurrency = baseCurrency;
      final Map<LiabilityType, List<LiabilityEntity>> byType =
          groupBy<LiabilityType, LiabilityEntity>(
            _liabilities,
            (LiabilityEntity l) => l.type,
          );
      final Map<LiabilityType, LiabilityCategoryGroup> groupMap =
          <LiabilityType, LiabilityCategoryGroup>{};
      final List<CategoryTotal> breakdown = <CategoryTotal>[];
      double totalLiabilities = 0;
      bool anyApprox = false;
      byType.forEach((LiabilityType type, List<LiabilityEntity> items) {
        final List<LiabilityLine> lines = <LiabilityLine>[];
        double groupTotal = 0;
        for (final LiabilityEntity liability in items) {
          final bool canConvert = _converter.canConvertPair(
            liability.currency,
            baseCurrency,
          );
          if (!canConvert) anyApprox = true;
          final double converted = _converter.convert(
            liability.valueAt(today),
            liability.currency,
            baseCurrency,
          );
          groupTotal += converted;
          lines.add(
            LiabilityLine(
              liability: liability,
              convertedValue: converted,
              isConversionApproximate: !canConvert,
            ),
          );
        }
        totalLiabilities += groupTotal;
        groupMap[type] = LiabilityCategoryGroup(
          type: type,
          total: groupTotal,
          baseCurrency: baseCurrency,
          items: lines,
        );
        breakdown.add(
          CategoryTotal(
            typeName: type.storageName,
            label: items.first.type.displayName,
            amount: groupTotal,
            count: items.length,
          ),
        );
      });
      _memoLiabilityGroupMap = groupMap;
      _memoLiabilityBreakdown = sortedByDescending<CategoryTotal>(
        breakdown,
        (CategoryTotal total) => total.amount,
      );
      _memoTotalLiabilities = totalLiabilities;
      _memoLiabilitySummaryApprox = anyApprox;
    }

    final List<String> savedOrder = _settingsRepository.categoryOrder(
      portfolioId,
      CategorySection.liability,
    );
    if (!dataChanged &&
        _memoLiabilityOrderPortfolioId == portfolioId &&
        listEquals(_lastLiabilityCategoryOrder, savedOrder)) {
      return _memoOrderedLiabilityGroups;
    }
    _lastLiabilityCategoryOrder = savedOrder;
    _memoLiabilityOrderPortfolioId = portfolioId;
    final List<LiabilityType> ordered = orderTypes<LiabilityType>(
      _memoLiabilityGroupMap.keys,
      savedOrder,
      LiabilityType.fromName,
    );
    return _memoOrderedLiabilityGroups =
        List<LiabilityCategoryGroup>.unmodifiable(<LiabilityCategoryGroup>[
          for (final LiabilityType type in ordered)
            _memoLiabilityGroupMap[type]!,
        ]);
  }

  @override
  void dispose() {
    _disposed = true;
    _settingsSub?.cancel();
    _portfolioSub?.cancel();
    _converterSub?.cancel();
    _assetSub?.cancel();
    _liabilitySub?.cancel();
    _snapshotSub?.cancel();
    super.dispose();
  }
}
