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
import '../../domain/model/net_worth_trend.dart';
import '../../domain/model/snapshot_cadence.dart';
import '../../util/category_order.dart';
import '../../util/collections.dart';
import '../../util/local_day.dart';

/// A single named amount used to build a chart wedge.
class TypeAmount {
  const TypeAmount({
    required this.typeName,
    required this.label,
    required this.amount,
  });

  final String typeName;
  final String label;
  final double amount;
}

class StatisticsState {
  const StatisticsState({
    this.loading = true,
    this.portfolios = const <PortfolioEntity>[],
    this.activePortfolio,
    this.baseCurrency = 'USD',
    this.hideBalances = false,
    this.simpleNetWorth = false,
    this.totalAssets = 0.0,
    this.totalLiabilities = 0.0,
    this.assetsByType = const <TypeAmount>[],
    this.liabilitiesByType = const <TypeAmount>[],
    TrendSeries? trendSeries,
    this.showTrendBreakdown = false,
    this.netWorthHistoryEnabled = true,
    this.snapshotCadence = SnapshotCadence.daily,
  }) : _trendSeries = trendSeries;

  final bool loading;
  final List<PortfolioEntity> portfolios;
  final PortfolioEntity? activePortfolio;
  final String baseCurrency;
  final bool hideBalances;
  final bool simpleNetWorth;
  final double totalAssets;
  final double totalLiabilities;
  final List<TypeAmount> assetsByType;
  final List<TypeAmount> liabilitiesByType;
  final TrendSeries? _trendSeries;
  final bool showTrendBreakdown;
  final bool netWorthHistoryEnabled;
  final SnapshotCadence snapshotCadence;

  TrendSeries get trendSeries =>
      _trendSeries ?? TrendSeries.empty(displayCurrency: baseCurrency);

  double get netWorth => totalAssets - totalLiabilities;

  bool get hasAssets => assetsByType.isNotEmpty;

  bool get hasLiabilities => liabilitiesByType.isNotEmpty;

  bool get hasHoldings => hasAssets || hasLiabilities;

  bool get hasAnything =>
      hasHoldings || (netWorthHistoryEnabled && !trendSeries.isEmpty);
}

class StatisticsViewModel extends ChangeNotifier {
  StatisticsViewModel({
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
  TrendRange _trendRange = TrendRange.threeMonths;
  bool _showTrendBreakdown = false;
  int? _defaultPortfolioId;
  int? _watchedPortfolioId;
  bool _loadedPortfolios = false;
  final Set<int> _recordedPortfolioIds = <int>{};
  bool _disposed = false;

  /// The local day the amounts below were worked out for.
  DateTime? _valuedOn;

  // Memoized slices keyed by stream revision counters so toggling A&L,
  // changing trend range, or toggling hideBalances avoids re-converting
  // holdings or re-parsing snapshot dates.
  int _assetVersion = 0;
  int _liabilityVersion = 0;
  int _snapshotVersion = 0;
  int _converterVersion = 0;

  int _memoAssetVersion = -1;
  int _memoAssetConverterVersion = -1;
  String? _memoAssetCurrency;
  List<TypeAmount> _memoAssetsByType = const <TypeAmount>[];
  double _memoTotalAssets = 0;

  int _memoLiabilityVersion = -1;
  int _memoLiabilityConverterVersion = -1;
  String? _memoLiabilityCurrency;
  List<TypeAmount> _memoLiabilitiesByType = const <TypeAmount>[];
  double _memoTotalLiabilities = 0;

  int _memoSnapshotVersion = -1;
  int _memoTrendConverterVersion = -1;
  String? _memoTrendCurrency;
  List<TrendPoint> _memoConvertedPoints = const <TrendPoint>[];
  TrendRange? _memoTrendRange;
  TrendSeries? _memoTrendSeries;

  StatisticsState _state = const StatisticsState();

  StatisticsState get state => _state;

  void _start() {
    _settingsSub = _settingsRepository.settings.listen((AppSettings settings) {
      final AppSettings? previous = _settings;
      _settings = settings;
      if (previous != null &&
          previous.selectedPortfolioId == settings.selectedPortfolioId &&
          previous.baseCurrency == settings.baseCurrency &&
          previous.hideBalances == settings.hideBalances &&
          previous.simpleNetWorth == settings.simpleNetWorth &&
          previous.netWorthHistoryEnabled == settings.netWorthHistoryEnabled &&
          previous.snapshotCadence == settings.snapshotCadence) {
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
    unawaited(_fxRepository.ensureFreshRates());
  }

  void selectPortfolio(int id) =>
      unawaited(_settingsRepository.setSelectedPortfolioId(id));

  void toggleHideBalances() =>
      unawaited(_settingsRepository.setHideBalances(!_state.hideBalances));

  /// Brings amounts up to date when the app returns to the foreground after the
  /// local day has changed. On the same day there is nothing to do.
  void onAppResumed() {
    final DateTime? valuedOn = _valuedOn;
    if (valuedOn == null || valuedOn == localDay(_clock())) return;
    _rebuild();
  }

  void setTrendRange(TrendRange range) {
    if (_trendRange == range) return;
    _trendRange = range;
    _rebuild();
  }

  void toggleTrendBreakdown() {
    _showTrendBreakdown = !_showTrendBreakdown;
    _rebuild();
  }

  void _rebuild() {
    if (_disposed) return;
    final AppSettings? settings = _settings;
    if (settings == null || !_loadedPortfolios) return;

    final PortfolioEntity? active = resolveActivePortfolio(
      _portfolios,
      settings.selectedPortfolioId,
    );
    _watchPortfolio(active?.id);

    if (active == null) {
      _state = StatisticsState(
        loading: false,
        portfolios: _portfolios,
        baseCurrency: settings.baseCurrency,
        hideBalances: settings.hideBalances,
        simpleNetWorth: settings.simpleNetWorth,
        showTrendBreakdown: _showTrendBreakdown,
        netWorthHistoryEnabled: settings.netWorthHistoryEnabled,
        snapshotCadence: settings.snapshotCadence,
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
      _recordedPortfolioIds.clear();
    }

    if (settings.netWorthHistoryEnabled &&
        _snapshotRepository != null &&
        _recordedPortfolioIds.add(active.id)) {
      unawaited(
        _snapshotRepository
            .recordForPortfolio(active.id)
            .catchError((Object _) {}),
      );
    }

    final String base = settings.baseCurrency;
    if (_memoAssetVersion != _assetVersion ||
        _memoAssetConverterVersion != _converterVersion ||
        _memoAssetCurrency != base) {
      _memoAssetVersion = _assetVersion;
      _memoAssetConverterVersion = _converterVersion;
      _memoAssetCurrency = base;
      _memoAssetsByType = _amounts<AssetType, AssetEntity>(
        _assets,
        (AssetEntity a) => a.type.displayCategory,
        (AssetType t) => t.displayName,
        (AssetType t) => t.storageName,
        (AssetEntity a) =>
            _converter.convert(a.valueAt(today), a.currency, base),
      );
      _memoTotalAssets = _sum(_memoAssetsByType);
    }

    if (_memoLiabilityVersion != _liabilityVersion ||
        _memoLiabilityConverterVersion != _converterVersion ||
        _memoLiabilityCurrency != base) {
      _memoLiabilityVersion = _liabilityVersion;
      _memoLiabilityConverterVersion = _converterVersion;
      _memoLiabilityCurrency = base;
      _memoLiabilitiesByType = _amounts<LiabilityType, LiabilityEntity>(
        _liabilities,
        (LiabilityEntity l) => l.type,
        (LiabilityType t) => t.displayName,
        (LiabilityType t) => t.storageName,
        (LiabilityEntity l) =>
            _converter.convert(l.valueAt(today), l.currency, base),
      );
      _memoTotalLiabilities = _sum(_memoLiabilitiesByType);
    }

    TrendSeries? trendSeries;
    if (settings.netWorthHistoryEnabled) {
      final bool snapshotsChanged =
          _memoSnapshotVersion != _snapshotVersion ||
          _memoTrendConverterVersion != _converterVersion ||
          _memoTrendCurrency != base;
      if (snapshotsChanged) {
        _memoSnapshotVersion = _snapshotVersion;
        _memoTrendConverterVersion = _converterVersion;
        _memoTrendCurrency = base;
        _memoConvertedPoints = convertTrendPoints(
          snapshots: _snapshots,
          displayCurrency: base,
          converter: _converter,
        );
      }
      if (snapshotsChanged ||
          _memoTrendRange != _trendRange ||
          _memoTrendSeries == null) {
        _memoTrendRange = _trendRange;
        _memoTrendSeries = sliceTrendSeries(
          sortedPoints: _memoConvertedPoints,
          displayCurrency: base,
          range: _trendRange,
        );
      }
      trendSeries = _memoTrendSeries;
    }

    _state = StatisticsState(
      loading: false,
      portfolios: _portfolios,
      activePortfolio: active,
      baseCurrency: base,
      hideBalances: settings.hideBalances,
      simpleNetWorth: settings.simpleNetWorth,
      totalAssets: _memoTotalAssets,
      totalLiabilities: _memoTotalLiabilities,
      assetsByType: _memoAssetsByType,
      liabilitiesByType: _memoLiabilitiesByType,
      trendSeries: trendSeries,
      showTrendBreakdown: _showTrendBreakdown,
      netWorthHistoryEnabled: settings.netWorthHistoryEnabled,
      snapshotCadence: settings.snapshotCadence,
    );
    notifyListeners();
  }

  List<TypeAmount> _amounts<T, E>(
    List<E> items,
    T Function(E) typeOf,
    String Function(T) labelOf,
    String Function(T) nameOf,
    double Function(E) valueOf,
  ) {
    final Map<T, List<E>> grouped = groupBy<T, E>(items, typeOf);
    final List<TypeAmount> amounts = <TypeAmount>[];
    grouped.forEach((T type, List<E> entries) {
      double total = 0;
      for (final E entry in entries) {
        total += valueOf(entry);
      }
      if (total > 0.0) {
        amounts.add(
          TypeAmount(
            typeName: nameOf(type),
            label: labelOf(type),
            amount: total,
          ),
        );
      }
    });
    return sortedByDescending<TypeAmount>(
      amounts,
      (TypeAmount amount) => amount.amount,
    );
  }

  static double _sum(List<TypeAmount> amounts) {
    double total = 0;
    for (final TypeAmount amount in amounts) {
      total += amount.amount;
    }
    return total;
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
    if (portfolioId == null) return;
    _assetSub = _assetRepository.observeForPortfolio(portfolioId).listen((
      List<AssetEntity> assets,
    ) {
      _assets = assets;
      _assetVersion++;
      _rebuild();
    });
    _liabilitySub = _liabilityRepository
        .observeForPortfolio(portfolioId)
        .listen((List<LiabilityEntity> liabilities) {
          _liabilities = liabilities;
          _liabilityVersion++;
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
