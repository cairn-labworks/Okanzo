import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/local/entity/asset_entity.dart';
import '../../data/local/entity/liability_entity.dart';
import '../../data/local/entity/portfolio_entity.dart';
import '../../data/repository/asset_repository.dart';
import '../../data/repository/currency_converter.dart';
import '../../data/repository/fx_repository.dart';
import '../../data/repository/liability_repository.dart';
import '../../data/repository/net_worth_calculator.dart';
import '../../data/repository/portfolio_repository.dart';
import '../../data/repository/settings_repository.dart';
import '../../domain/model/net_worth_summary.dart';
import '../../util/category_order.dart';
import '../../util/local_day.dart';

/// One portfolio as shown in the portfolio manager.
class PortfolioRow {
  const PortfolioRow({
    required this.portfolio,
    required this.netWorth,
    required this.baseCurrency,
    required this.assetCount,
    required this.liabilityCount,
    this.totalAssets = 0,
    this.totalLiabilities = 0,
    this.isViewing = false,
  });

  final PortfolioEntity portfolio;
  final double netWorth;
  final String baseCurrency;
  final int assetCount;
  final int liabilityCount;
  final double totalAssets;
  final double totalLiabilities;
  final bool isViewing;
}

class PortfolioListViewModel extends ChangeNotifier {
  PortfolioListViewModel({
    required PortfolioRepository portfolioRepository,
    required AssetRepository assetRepository,
    required LiabilityRepository liabilityRepository,
    required FxRepository fxRepository,
    required SettingsRepository settingsRepository,
    DateTime Function()? clock,
  }) : _portfolioRepository = portfolioRepository,
       _assetRepository = assetRepository,
       _liabilityRepository = liabilityRepository,
       _fxRepository = fxRepository,
       _settingsRepository = settingsRepository,
       _clock = clock ?? DateTime.now {
    _start();
  }

  final PortfolioRepository _portfolioRepository;
  final AssetRepository _assetRepository;
  final LiabilityRepository _liabilityRepository;
  final FxRepository _fxRepository;
  final SettingsRepository _settingsRepository;
  final DateTime Function() _clock;

  static const NetWorthCalculator _calculator = NetWorthCalculator();

  StreamSubscription<List<PortfolioEntity>>? _portfolioSub;
  StreamSubscription<AppSettings>? _settingsSub;
  StreamSubscription<CurrencyConverter>? _converterSub;

  List<PortfolioEntity> _portfolios = const <PortfolioEntity>[];
  final Map<int, List<AssetEntity>> _assetsByPortfolio =
      <int, List<AssetEntity>>{};
  final Map<int, List<LiabilityEntity>> _liabilitiesByPortfolio =
      <int, List<LiabilityEntity>>{};
  String? _baseCurrency;
  int? _selectedPortfolioId;
  bool _hideBalances = false;
  CurrencyConverter _converter = const CurrencyConverter.empty();
  List<PortfolioRow> _rows = const <PortfolioRow>[];

  /// The local day the amounts in [_rows] were worked out for.
  DateTime? _valuedOn;
  String? _message;
  int _reloadGeneration = 0;
  bool _disposed = false;

  List<PortfolioRow> get rows => _rows;

  bool get hideBalances => _hideBalances;

  String? get message => _message;

  void _start() {
    _baseCurrency = _settingsRepository.current.baseCurrency;
    _selectedPortfolioId = _settingsRepository.current.selectedPortfolioId;
    _hideBalances = _settingsRepository.current.hideBalances;
    _portfolioSub = _portfolioRepository.observeAll().listen((
      List<PortfolioEntity> portfolios,
    ) {
      _portfolios = portfolios;
      unawaited(_reloadHoldingsAndRecompute());
    });
    _settingsSub = _settingsRepository.settings.listen((AppSettings settings) {
      final bool currencyChanged = settings.baseCurrency != _baseCurrency;
      final bool selectedChanged =
          settings.selectedPortfolioId != _selectedPortfolioId;
      final bool hideChanged = settings.hideBalances != _hideBalances;
      if (!currencyChanged && !selectedChanged && !hideChanged) return;
      _baseCurrency = settings.baseCurrency;
      _selectedPortfolioId = settings.selectedPortfolioId;
      _hideBalances = settings.hideBalances;
      if (currencyChanged || selectedChanged) {
        _recomputeFromCache();
      } else {
        _notify();
      }
    });
    _converterSub = _fxRepository.converter.listen((CurrencyConverter value) {
      _converter = value;
      _recomputeFromCache();
    });
  }

  /// Brings amounts up to date when the app returns to the foreground after the
  /// local day has changed. On the same day there is nothing to do.
  void onAppResumed() {
    if (_isOutdated) _recomputeFromCache();
  }

  bool get _isOutdated => _valuedOn != null && _valuedOn != localDay(_clock());

  /// Holdings with a schedule change value when the day does, without a
  /// database write, so the rows may need recalculating even when the change
  /// being announced leaves them alone.
  void _notify() {
    if (_disposed) return;
    if (_isOutdated) {
      _recomputeFromCache();
    } else {
      notifyListeners();
    }
  }

  void toggleHideBalances() =>
      unawaited(_settingsRepository.setHideBalances(!_hideBalances));

  Future<void> _reloadHoldingsAndRecompute() async {
    final int generation = ++_reloadGeneration;
    final List<PortfolioEntity> snapshot = _portfolios;
    final List<(int, List<AssetEntity>, List<LiabilityEntity>)> loaded =
        await Future.wait(
          <Future<(int, List<AssetEntity>, List<LiabilityEntity>)>>[
            for (final PortfolioEntity portfolio in snapshot)
              (
                _assetRepository.getForPortfolio(portfolio.id),
                _liabilityRepository.getForPortfolio(portfolio.id),
              ).wait.then(
                ((List<AssetEntity>, List<LiabilityEntity>) pair) =>
                    (portfolio.id, pair.$1, pair.$2),
              ),
          ],
        );
    if (_disposed || generation != _reloadGeneration) return;
    _assetsByPortfolio.clear();
    _liabilitiesByPortfolio.clear();
    for (final (
          int id,
          List<AssetEntity> assets,
          List<LiabilityEntity> liabilities,
        )
        in loaded) {
      _assetsByPortfolio[id] = assets;
      _liabilitiesByPortfolio[id] = liabilities;
    }
    _recomputeFromCache();
  }

  void _recomputeFromCache() {
    if (_disposed) return;
    final String baseCurrency =
        _baseCurrency ?? _settingsRepository.current.baseCurrency;
    final int? activeId = resolveActivePortfolio(
      _portfolios,
      _selectedPortfolioId,
    )?.id;
    final DateTime today = localDay(_clock());
    final List<PortfolioRow> rows = <PortfolioRow>[];
    for (final PortfolioEntity portfolio in _portfolios) {
      final List<AssetEntity> assets =
          _assetsByPortfolio[portfolio.id] ?? const <AssetEntity>[];
      final List<LiabilityEntity> liabilities =
          _liabilitiesByPortfolio[portfolio.id] ?? const <LiabilityEntity>[];
      final NetWorthSummary summary = _calculator.calculate(
        assets: assets,
        liabilities: liabilities,
        baseCurrency: baseCurrency,
        converter: _converter,
        asOf: today,
      );
      rows.add(
        PortfolioRow(
          portfolio: portfolio,
          netWorth: summary.netWorth,
          baseCurrency: baseCurrency,
          assetCount: assets.length,
          liabilityCount: liabilities.length,
          totalAssets: summary.totalAssets,
          totalLiabilities: summary.totalLiabilities,
          isViewing: portfolio.id == activeId,
        ),
      );
    }
    _rows = rows;
    _valuedOn = today;
    notifyListeners();
  }

  Future<void> selectPortfolio(int id) =>
      _settingsRepository.setSelectedPortfolioId(id);

  Future<void> create(String name) async {
    await _portfolioRepository.create(name);
  }

  Future<void> rename(int id, String name) =>
      _portfolioRepository.rename(id, name);

  Future<void> setDefault(int id) async {
    await _portfolioRepository.setDefault(id);
    await _settingsRepository.setSelectedPortfolioId(null);
  }

  Future<void> setLocked(int id, bool isLocked) =>
      _portfolioRepository.setLocked(id, isLocked);

  Future<void> delete(int id) async {
    final PortfolioDeleteResult result = await _portfolioRepository.delete(id);
    switch (result) {
      case PortfolioDeleteResult.deleted:
        if (_settingsRepository.current.selectedPortfolioId == id) {
          await _settingsRepository.setSelectedPortfolioId(null);
        }
      case PortfolioDeleteResult.locked:
        _message = 'Unlock this portfolio before deleting it';
        _notify();
      case PortfolioDeleteResult.lastPortfolio:
        _message = 'You must keep at least one portfolio';
        _notify();
      case PortfolioDeleteResult.notFound:
        return;
    }
  }

  void consumeMessage() {
    _message = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _portfolioSub?.cancel();
    _settingsSub?.cancel();
    _converterSub?.cancel();
    super.dispose();
  }
}
