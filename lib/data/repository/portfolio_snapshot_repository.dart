import '../../domain/model/net_worth_summary.dart';
import '../../domain/model/snapshot_cadence.dart';
import '../local/dao/asset_dao.dart';
import '../local/dao/liability_dao.dart';
import '../local/dao/portfolio_dao.dart';
import '../local/dao/portfolio_snapshot_dao.dart';
import '../local/entity/asset_entity.dart';
import '../local/entity/liability_entity.dart';
import '../local/entity/portfolio_entity.dart';
import '../local/entity/portfolio_snapshot_entity.dart';
import 'currency_converter.dart';
import 'fx_repository.dart';
import 'net_worth_calculator.dart';
import 'settings_repository.dart';

/// Captures and observes periodic on-device portfolio snapshots.
///
/// Repeated triggers on the same local calendar day upsert cleanly into the
/// single `(portfolioId, YYYY-MM-DD)` bucket without duplicating rows, and
/// identical totals skip redundant writes.
class PortfolioSnapshotRepository {
  PortfolioSnapshotRepository({
    required PortfolioSnapshotDao snapshotDao,
    required PortfolioDao portfolioDao,
    required AssetDao assetDao,
    required LiabilityDao liabilityDao,
    required FxRepository fxRepository,
    required SettingsRepository settingsRepository,
    DateTime Function()? clock,
  }) : _snapshotDao = snapshotDao,
       _portfolioDao = portfolioDao,
       _assetDao = assetDao,
       _liabilityDao = liabilityDao,
       _fxRepository = fxRepository,
       _settingsRepository = settingsRepository,
       _clock = clock ?? DateTime.now;

  final PortfolioSnapshotDao _snapshotDao;
  final PortfolioDao _portfolioDao;
  final AssetDao _assetDao;
  final LiabilityDao _liabilityDao;
  final FxRepository _fxRepository;
  final SettingsRepository _settingsRepository;
  final DateTime Function() _clock;

  static const NetWorthCalculator _calculator = NetWorthCalculator();
  static const double _equalityEpsilon = 1e-6;

  Future<void> _writeChain = Future<void>.value();

  Stream<List<PortfolioSnapshotEntity>> observeForPortfolio(int portfolioId) =>
      _snapshotDao.observeForPortfolio(portfolioId);

  Future<List<PortfolioSnapshotEntity>> getForPortfolio(int portfolioId) =>
      _snapshotDao.getForPortfolio(portfolioId);

  Stream<bool> observeHasAny() => _snapshotDao.observeHasAny();

  Future<bool> hasAny() => _snapshotDao.hasAny();

  /// Deletes all locally saved portfolio snapshots across all portfolios.
  Future<int> deleteAll() => _enqueue(() => _snapshotDao.deleteAll());

  /// Records or updates today's local snapshot for [portfolioId].
  Future<void> recordForPortfolio(int portfolioId) =>
      _enqueue(() => _recordPortfolioNow(portfolioId));

  /// Records or updates today's local snapshot for every portfolio.
  Future<void> recordAllPortfolios() => _enqueue(() async {
    if (!_settingsRepository.current.netWorthHistoryEnabled) return;
    final (List<PortfolioEntity> portfolios, CurrencyConverter converter) =
        await (_portfolioDao.getAll(), _fxRepository.currentConverter()).wait;
    for (final PortfolioEntity portfolio in portfolios) {
      await _recordPortfolioNow(
        portfolio.id,
        portfolioExists: true,
        sharedConverter: converter,
      );
    }
  });

  Future<T> _enqueue<T>(Future<T> Function() task) {
    final Future<T> next = _writeChain.then((_) => task());
    _writeChain = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> _recordPortfolioNow(
    int portfolioId, {
    bool portfolioExists = false,
    CurrencyConverter? sharedConverter,
  }) async {
    if (!_settingsRepository.current.netWorthHistoryEnabled) return;
    final DateTime now = _clock();
    final String today = PortfolioSnapshotEntity.formatLocalDay(now);
    final Future<PortfolioEntity?> portfolioFuture = portfolioExists
        ? Future<PortfolioEntity?>.value(null)
        : _portfolioDao.getById(portfolioId);
    final Future<List<AssetEntity>> assetsFuture = _assetDao.getForPortfolio(
      portfolioId,
    );
    final Future<List<LiabilityEntity>> liabilitiesFuture = _liabilityDao
        .getForPortfolio(portfolioId);
    final Future<PortfolioSnapshotEntity?> existingFuture = _snapshotDao
        .getForPortfolioOnDate(portfolioId, today);
    final Future<CurrencyConverter> converterFuture = sharedConverter != null
        ? Future<CurrencyConverter>.value(sharedConverter)
        : _fxRepository.currentConverter();

    final (
      PortfolioEntity? portfolio,
      List<AssetEntity> assets,
      List<LiabilityEntity> liabilities,
      PortfolioSnapshotEntity? existing,
      CurrencyConverter converter,
    ) = await (
      portfolioFuture,
      assetsFuture,
      liabilitiesFuture,
      existingFuture,
      converterFuture,
    ).wait;

    if (!portfolioExists && portfolio == null) return;

    final bool hasValuedHoldings =
        liabilities.isNotEmpty || assets.any((AssetEntity a) => a.isPriced);

    if (!hasValuedHoldings) {
      final bool hasHistory =
          existing != null ||
          await _snapshotDao.hasAnyForPortfolio(portfolioId);
      if (!hasHistory) return;
    }

    final SnapshotCadence cadence = _settingsRepository.current.snapshotCadence;
    if (existing == null && cadence != SnapshotCadence.daily) {
      final ({String start, String end}) bounds = cadence.periodBounds(now);
      if (await _snapshotDao.hasInDateRange(
        portfolioId,
        bounds.start,
        bounds.end,
      )) {
        return;
      }
    }

    final String baseCurrency = _settingsRepository.current.baseCurrency;
    final NetWorthSummary summary = _calculator.calculate(
      assets: assets,
      liabilities: liabilities,
      baseCurrency: baseCurrency,
      converter: converter,
      asOf: now,
    );

    if (summary.hasApproximateConversions ||
        !summary.totalAssets.isFinite ||
        !summary.totalLiabilities.isFinite ||
        !summary.netWorth.isFinite) {
      return;
    }

    if (existing != null &&
        existing.baseCurrency == baseCurrency &&
        (existing.totalAssets - summary.totalAssets).abs() < _equalityEpsilon &&
        (existing.totalLiabilities - summary.totalLiabilities).abs() <
            _equalityEpsilon &&
        (existing.netWorth - summary.netWorth).abs() < _equalityEpsilon) {
      return;
    }

    if (!_settingsRepository.current.netWorthHistoryEnabled) return;

    await _snapshotDao.upsert(
      PortfolioSnapshotEntity(
        portfolioId: portfolioId,
        snapshotDate: today,
        totalAssets: summary.totalAssets,
        totalLiabilities: summary.totalLiabilities,
        netWorth: summary.netWorth,
        baseCurrency: baseCurrency,
        updatedAt: now.millisecondsSinceEpoch,
      ),
    );
  }
}
