import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../domain/model/precious_metal.dart';
import '../../util/result.dart';
import '../local/dao/asset_dao.dart';
import '../local/entity/asset_entity.dart';
import '../remote/stock/stock_price_service.dart';
import 'fx_repository.dart';

/// Resolved historical SIP schedule paired with the latest market quote.
class SipPriceResolution {
  const SipPriceResolution({
    required this.schedule,
    this.latestPrice,
    this.name,
    this.history,
  });

  final HoldingSchedule schedule;
  final double? latestPrice;
  final String? name;

  /// The closing prices that were fetched or handed in. Pass them back as
  /// `prefetchedHistory` to price the same dates again without a request.
  final HistoricalPriceSeries? history;
}

/// Outcome of refreshing every market-linked price in a portfolio.
class PriceRefreshResult {
  const PriceRefreshResult({
    required this.updated,
    required this.failed,
    required this.total,
    this.offline = false,
  });

  final int updated;
  final int failed;
  final int total;
  final bool offline;
}

class AssetRepository {
  const AssetRepository(
    this._dao,
    this._stockPriceService,
    this._fxRepository, {
    Future<void> Function(int portfolioId)? onPortfolioChanged,
  }) : _onPortfolioChanged = onPortfolioChanged;

  final AssetDao _dao;
  final StockPriceService _stockPriceService;
  final FxRepository _fxRepository;
  final Future<void> Function(int portfolioId)? _onPortfolioChanged;

  Future<void> _notifyPortfolioChanged(int portfolioId) async {
    final Future<void> Function(int portfolioId)? callback =
        _onPortfolioChanged;
    if (callback == null) return;
    try {
      await callback(portfolioId);
    } on Object {
      // Snapshot recording must never interrupt holding writes or refreshes.
    }
  }

  Stream<List<AssetEntity>> observeForPortfolio(int portfolioId) =>
      _dao.observeForPortfolio(portfolioId);

  Future<List<AssetEntity>> getForPortfolio(int portfolioId) =>
      _dao.getForPortfolio(portfolioId);

  Stream<AssetEntity?> observeById(int id) => _dao.observeById(id);

  Future<AssetEntity?> getById(int id) => _dao.getById(id);

  Future<int> save(AssetEntity asset) async {
    final AssetEntity stamped = asset.copyWith(
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    final int id;
    if (asset.id == 0) {
      final int position =
          await _dao.maxPosition(asset.portfolioId, asset.type) + 1;
      id = await _dao.insert(stamped.copyWith(position: position));
    } else {
      await _dao.update(stamped);
      id = asset.id;
    }
    await _notifyPortfolioChanged(asset.portfolioId);
    return id;
  }

  Future<void> delete(int id) async {
    final AssetEntity? existing = await _dao.getById(id);
    await _dao.deleteById(id);
    if (existing != null) {
      await _notifyPortfolioChanged(existing.portfolioId);
    }
  }

  /// Persists a new custom order for a set of assets (typically one type).
  Future<void> updateOrder(List<int> orderedIds) =>
      _dao.updatePositions(orderedIds);

  /// Looks up a live quote in the selected holding currency without persisting.
  Future<Result<StockQuote>> fetchQuote(
    String symbol, {
    required String currency,
    bool isCrypto = false,
  }) async {
    final Result<StockQuote> result = await _stockPriceService.fetchQuote(
      symbol,
      isCrypto: isCrypto,
    );
    if (result.isFailure) return result;
    final StockQuote quote = result.value;
    final String? source = quote.currency;
    if (source == null || source.trim().isEmpty) {
      return Result<StockQuote>.failure(
        'Quote currency unavailable for ${quote.symbol}',
      );
    }
    final Result<double> converted = await convertPrice(
      quote.price,
      source,
      currency,
    );
    if (converted.isFailure) {
      return Result<StockQuote>.failure(
        converted.errorMessage!,
        isOffline: converted.isOffline,
      );
    }
    return Result<StockQuote>.success(
      StockQuote(
        symbol: quote.symbol,
        price: converted.value,
        currency: currency,
        name: quote.name,
      ),
    );
  }

  Future<Result<double>> convertPrice(double price, String from, String to) =>
      _fxRepository.convertAmount(
        price,
        from.trim().toUpperCase(),
        to.trim().toUpperCase(),
      );

  /// Fetches Yahoo Finance daily closing prices for [symbol] covering every
  /// due SIP cycle in [schedule] that does not yet have a cached historical
  /// [SipLot], and resolves cycle-date unit purchases in [currency].
  Future<Result<SipPriceResolution>> resolveSipSchedule({
    required String symbol,
    required String currency,
    required HoldingSchedule schedule,
    bool isCrypto = false,
    double? fallbackPrice,
    DateTime? asOf,
    HistoricalPriceSeries? prefetchedHistory,
  }) async {
    if (schedule.type != ScheduleType.sip) {
      return Result<SipPriceResolution>.success(
        SipPriceResolution(schedule: schedule, latestPrice: fallbackPrice),
      );
    }
    final DateTime today = asOf ?? DateTime.now();
    final String todayIso = formatIsoDate(
      DateTime.utc(today.year, today.month, today.day),
    );
    final double sipAmount = schedule.contributionAmount ?? 0.0;
    final List<String> dueDates = ScheduleCalculator.dueSipCycleDates(
      schedule,
      asOf: today,
    );
    if (dueDates.isEmpty || sipAmount <= 0) {
      return Result<SipPriceResolution>.success(
        SipPriceResolution(
          schedule: schedule.copyWith(sipLots: const <SipLot>[]),
          latestPrice: fallbackPrice,
          history: prefetchedHistory,
        ),
      );
    }

    final Map<String, SipLot> cachedByDate = <String, SipLot>{
      for (final SipLot lot in schedule.sipLots) lot.date: lot,
    };
    final List<String> missingDates = _missingSipCycleDates(
      schedule,
      dueDates: dueDates,
      todayIso: todayIso,
    );
    if (missingDates.isEmpty) {
      final List<SipLot> trimmedLots = <SipLot>[
        for (final String cycleIso in dueDates) cachedByDate[cycleIso]!,
      ];
      return Result<SipPriceResolution>.success(
        SipPriceResolution(
          schedule: schedule.copyWith(sipLots: trimmedLots),
          latestPrice: fallbackPrice,
          history: prefetchedHistory,
        ),
      );
    }

    final HistoricalPriceSeries series;
    if (prefetchedHistory != null) {
      series = prefetchedHistory;
    } else {
      final DateTime firstMissing = parseIsoDate(missingDates.first) ?? today;
      final Result<HistoricalPriceSeries> history = await _stockPriceService
          .fetchHistoricalCloses(
            symbol,
            start: firstMissing,
            end: today,
            isCrypto: isCrypto,
          );
      if (history.isFailure) {
        return Result<SipPriceResolution>.failure(
          history.errorMessage!,
          isOffline: history.isOffline,
        );
      }
      series = history.value;
    }
    final String? sourceCurrency = series.currency;
    if (sourceCurrency == null || sourceCurrency.trim().isEmpty) {
      return Result<SipPriceResolution>.failure(
        'Quote currency unavailable for ${series.symbol}',
      );
    }

    // Compute FX scale factor once for the holding currency.
    final Result<double> fxScale = await convertPrice(
      1.0,
      sourceCurrency,
      currency,
    );
    if (fxScale.isFailure) {
      return Result<SipPriceResolution>.failure(
        fxScale.errorMessage!,
        isOffline: fxScale.isOffline,
      );
    }
    final double scale = fxScale.value;
    final Map<String, double> convertedCloses = <String, double>{
      for (final MapEntry<String, double> entry
          in series.closesByIsoDate.entries)
        entry.key: entry.value * scale,
    };
    final double? latestConverted = series.latestPrice != null
        ? series.latestPrice! * scale
        : fallbackPrice;

    final List<SipLot> lots = ScheduleCalculator.resolveSipLotsFromCloses(
      schedule: schedule,
      dailyClosesByIsoDate: convertedCloses,
      fallbackCurrentPrice: latestConverted,
      asOf: today,
    );
    return Result<SipPriceResolution>.success(
      SipPriceResolution(
        schedule: schedule.copyWith(sipLots: lots),
        latestPrice: latestConverted,
        name: series.name,
        history: series,
      ),
    );
  }

  /// Locks in actual broker-statement total units for a SIP holding and sets
  /// `reconciledDate` to [asOf] (today) so future SIP cycles accrue cleanly
  /// without double-counting past installments.
  Future<AssetEntity> reconcileSipUnits(
    AssetEntity asset,
    double actualUnits, {
    DateTime? asOf,
  }) async {
    final HoldingSchedule? schedule = asset.schedule;
    final DateTime reconcileDay = asOf ?? DateTime.now();
    final AssetEntity updated = asset.copyWith(
      quantity: actualUnits,
      schedule: schedule?.type == ScheduleType.sip
          ? schedule!.copyWith(
              reconciledDate: formatIsoDate(reconcileDay),
              sipLots: const <SipLot>[],
            )
          : schedule,
    );
    await save(updated);
    return updated;
  }

  Future<Result<double>> fetchMetalPrice(
    PreciousMetal metal,
    String purity, {
    required String currency,
  }) async {
    final ticker = metal.ticker;
    if (ticker == null) {
      return Result<double>.failure('No automatic quote for this item');
    }
    final Result<StockQuote> raw = await _stockPriceService.fetchQuote(ticker);
    if (raw.isFailure) {
      return Result<double>.failure(
        raw.errorMessage!,
        isOffline: raw.isOffline,
      );
    }
    return _metalPricePerGram(raw.value, metal, purity, currency);
  }

  Future<Result<double>> _metalPricePerGram(
    StockQuote quote,
    PreciousMetal metal,
    String? purity,
    String currency,
  ) async {
    final double? fraction = metal.grades[purity];
    if (fraction == null ||
        quote.currency != 'USD' ||
        !quote.price.isFinite ||
        quote.price <= 0) {
      return Result<double>.failure('Metal price unavailable');
    }
    // These commodity futures are quoted in USD per troy ounce, not per contract.
    final Result<double> rate = await convertPrice(
      quote.price / 31.1034768 * fraction,
      'USD',
      currency,
    );
    if (rate.isSuccess && (!rate.value.isFinite || rate.value <= 0)) {
      return Result<double>.failure('Metal price unavailable');
    }
    return rate;
  }

  static (String, bool)? _quoteKey(AssetEntity asset) {
    if (asset.type == AssetType.metals) {
      final ticker = asset.metal?.ticker;
      return asset.canRefreshMetalPrice && ticker != null
          ? (ticker, false)
          : null;
    }
    final String symbol = asset.symbol?.trim().toUpperCase() ?? '';
    return asset.type.isMarketLinked && symbol.isNotEmpty
        ? (symbol, asset.type == AssetType.crypto)
        : null;
  }

  /// Refreshes the market or metal price for a single asset and persists it.
  /// Returns the updated price on success.
  Future<Result<double>> refreshPrice(AssetEntity asset) async {
    if (asset.type == AssetType.metals) {
      if (!asset.canRefreshMetalPrice) {
        return Result<double>.failure(
          'Manual valuation is not refreshed automatically',
        );
      }
      final PreciousMetal? metal = asset.metal;
      final String? purity = asset.purity;
      if (metal == null ||
          purity == null ||
          !metal.grades.containsKey(purity)) {
        return Result<double>.failure('Choose a metal and purity');
      }
      final Result<double> rate = await fetchMetalPrice(
        metal,
        purity,
        currency: asset.currency,
      );
      if (rate.isSuccess) {
        final int written = await _dao.updatePrices(
          [
            (
              id: asset.id,
              price: rate.value,
              timestamp: DateTime.now().millisecondsSinceEpoch,
              currency: asset.currency,
              name: null,
              scheduleJson: null,
            ),
          ],
          expectedMetals: {asset.id: asset},
        );
        if (written == 0) {
          return Result<double>.failure('Metal holding changed; refresh again');
        }
        await _notifyPortfolioChanged(asset.portfolioId);
      }
      return rate;
    }
    final String symbol = asset.symbol?.trim() ?? '';
    if (!asset.type.isMarketLinked || symbol.isEmpty) {
      return Result<double>.failure('Asset has no market symbol');
    }
    final Result<StockQuote> quote = await fetchQuote(
      symbol,
      currency: asset.currency,
      isCrypto: asset.type == AssetType.crypto,
    );
    if (quote.isFailure) {
      return Result<double>.failure(
        quote.errorMessage!,
        isOffline: quote.isOffline,
      );
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    String? updatedScheduleJson;
    String? expectedScheduleJson;
    if (asset.schedule?.type == ScheduleType.sip) {
      final String previousScheduleJson = asset.schedule!.toJsonString();
      final Result<SipPriceResolution> sipResolved = await resolveSipSchedule(
        symbol: symbol,
        currency: asset.currency,
        schedule: asset.schedule!,
        isCrypto: asset.type == AssetType.crypto,
        fallbackPrice: quote.value.price,
      );
      if (sipResolved.isSuccess) {
        final String nextJson = sipResolved.value.schedule.toJsonString();
        if (nextJson != previousScheduleJson) {
          updatedScheduleJson = nextJson;
          expectedScheduleJson = previousScheduleJson;
        }
      }
    }
    await _dao.updatePrice(
      asset.id,
      quote.value.price,
      now,
      currency: quote.value.currency,
      name: _backfillName(asset, quote.value),
      scheduleJson: updatedScheduleJson,
      expectedScheduleJson: expectedScheduleJson,
    );
    await _notifyPortfolioChanged(asset.portfolioId);
    return Result<double>.success(quote.value.price);
  }

  static String? _backfillName(AssetEntity asset, StockQuote quote) {
    final String? fetched = quote.name?.trim();
    if (fetched == null || fetched.isEmpty) return null;
    final String current = asset.name.trim();
    final String symbol = asset.symbol?.trim() ?? '';
    if (current.isEmpty ||
        current.toUpperCase() == symbol.toUpperCase() ||
        current.toUpperCase() == quote.symbol.toUpperCase()) {
      return fetched;
    }
    return null;
  }

  static const int _maxConcurrentQuoteRequests = 4;

  /// Refreshes prices for all market-linked assets in a portfolio.
  ///
  /// Deduplicates identical ticker lookups, fetches quotes with bounded
  /// concurrency, and persists all updated prices in a single database
  /// transaction so watchers only rebuild once.
  Future<PriceRefreshResult> refreshAllPrices(int portfolioId) async {
    final List<AssetEntity> assets = (await _dao.getForPortfolio(portfolioId))
        .where((AssetEntity asset) => _quoteKey(asset) != null)
        .toList(growable: false);
    if (assets.isEmpty) {
      return const PriceRefreshResult(updated: 0, failed: 0, total: 0);
    }

    final List<(String, bool)> uniqueKeys = <(String, bool)>[];
    final Set<(String, bool)> seenKeys = <(String, bool)>{};
    for (final AssetEntity asset in assets) {
      final (String, bool) key = _quoteKey(asset)!;
      if (seenKeys.add(key)) uniqueKeys.add(key);
    }

    final Map<(String, bool), Result<StockQuote>> rawQuotes =
        <(String, bool), Result<StockQuote>>{};
    int nextIndex = 0;
    Future<void> worker() async {
      while (nextIndex < uniqueKeys.length) {
        final (String symbol, bool isCrypto) key = uniqueKeys[nextIndex++];
        rawQuotes[key] = await _stockPriceService.fetchQuote(
          key.$1,
          isCrypto: key.$2,
        );
      }
    }

    final int workerCount = uniqueKeys.length < _maxConcurrentQuoteRequests
        ? uniqueKeys.length
        : _maxConcurrentQuoteRequests;
    await Future.wait(<Future<void>>[
      for (int i = 0; i < workerCount; i++) worker(),
    ]);

    // Deduplicate historical close lookups for SIP holdings with unresolved cycles.
    final DateTime today = DateTime.now();
    final String todayIso = formatIsoDate(
      DateTime.utc(today.year, today.month, today.day),
    );
    final Map<(String, bool), DateTime> sipHistoryStarts =
        <(String, bool), DateTime>{};
    for (final AssetEntity asset in assets) {
      if (asset.type == AssetType.metals ||
          asset.schedule?.type != ScheduleType.sip) {
        continue;
      }
      final (String, bool) key = _quoteKey(asset)!;
      final Result<StockQuote>? raw = rawQuotes[key];
      if (raw == null || raw.isFailure) continue;
      final List<String> dueDates = ScheduleCalculator.dueSipCycleDates(
        asset.schedule!,
        asOf: today,
      );
      final List<String> missing = _missingSipCycleDates(
        asset.schedule!,
        dueDates: dueDates,
        todayIso: todayIso,
      );
      if (missing.isEmpty) continue;
      final DateTime firstMissing = parseIsoDate(missing.first) ?? today;
      final DateTime? existingStart = sipHistoryStarts[key];
      if (existingStart == null || firstMissing.isBefore(existingStart)) {
        sipHistoryStarts[key] = firstMissing;
      }
    }

    final Map<(String, bool), Result<HistoricalPriceSeries>> sipHistories =
        <(String, bool), Result<HistoricalPriceSeries>>{};
    if (sipHistoryStarts.isNotEmpty) {
      final List<((String, bool), DateTime)> sipEntries = sipHistoryStarts
          .entries
          .map((MapEntry<(String, bool), DateTime> e) => (e.key, e.value))
          .toList(growable: false);
      int sipNextIndex = 0;
      Future<void> sipWorker() async {
        while (true) {
          final int index = sipNextIndex++;
          if (index >= sipEntries.length) return;
          final ((String, bool) key, DateTime start) = sipEntries[index];
          sipHistories[key] = await _stockPriceService.fetchHistoricalCloses(
            key.$1,
            start: start,
            end: today,
            isCrypto: key.$2,
          );
        }
      }

      final int sipWorkers = sipEntries.length < _maxConcurrentQuoteRequests
          ? sipEntries.length
          : _maxConcurrentQuoteRequests;
      await Future.wait(<Future<void>>[
        for (int i = 0; i < sipWorkers; i++) sipWorker(),
      ]);
    }

    int failed = 0;
    int offlineFailed = 0;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final List<
      ({
        int id,
        double price,
        int timestamp,
        String? currency,
        String? name,
        String? scheduleJson,
      })
    >
    updates =
        <
          ({
            int id,
            double price,
            int timestamp,
            String? currency,
            String? name,
            String? scheduleJson,
          })
        >[];
    final Map<int, AssetEntity> expectedMetals = <int, AssetEntity>{};
    final Map<int, String?> expectedSchedules = <int, String?>{};

    for (final AssetEntity asset in assets) {
      final (String, bool) key = _quoteKey(asset)!;
      final Result<StockQuote>? raw = rawQuotes[key];
      if (raw == null || raw.isFailure) {
        failed++;
        if (raw?.isOffline ?? false) offlineFailed++;
        continue;
      }
      final StockQuote quote = raw.value;
      final String? source = quote.currency;
      if (source == null || source.trim().isEmpty) {
        failed++;
        continue;
      }
      final bool isMetal = asset.type == AssetType.metals;
      final Result<double> converted = isMetal
          ? await _metalPricePerGram(
              quote,
              asset.metal!,
              asset.purity,
              asset.currency,
            )
          : await convertPrice(quote.price, source, asset.currency);
      if (converted.isFailure) {
        failed++;
        if (converted.isOffline) offlineFailed++;
        continue;
      }
      String? updatedScheduleJson;
      if (!isMetal && asset.schedule?.type == ScheduleType.sip) {
        final String previousScheduleJson = asset.schedule!.toJsonString();
        final Result<HistoricalPriceSeries>? prefetched = sipHistories[key];
        if (prefetched == null || prefetched.isSuccess) {
          final Result<SipPriceResolution> sipResolved =
              await resolveSipSchedule(
                symbol: asset.symbol!,
                currency: asset.currency,
                schedule: asset.schedule!,
                isCrypto: asset.type == AssetType.crypto,
                fallbackPrice: converted.value,
                asOf: today,
                prefetchedHistory: prefetched?.value,
              );
          if (sipResolved.isSuccess) {
            final String nextJson = sipResolved.value.schedule.toJsonString();
            if (nextJson != previousScheduleJson) {
              updatedScheduleJson = nextJson;
              expectedSchedules[asset.id] = previousScheduleJson;
            }
          }
        }
      }
      updates.add((
        id: asset.id,
        price: converted.value,
        timestamp: now,
        currency: asset.currency,
        name: isMetal ? null : _backfillName(asset, quote),
        scheduleJson: updatedScheduleJson,
      ));
      if (isMetal) expectedMetals[asset.id] = asset;
    }

    final int updated = await _dao.updatePrices(
      updates,
      expectedMetals: expectedMetals,
      expectedSchedules: expectedSchedules,
    );
    if (updated > 0) {
      await _notifyPortfolioChanged(portfolioId);
    }
    failed += updates.length - updated;
    return PriceRefreshResult(
      updated: updated,
      failed: failed,
      total: assets.length,
      offline: updated == 0 && failed > 0 && offlineFailed == failed,
    );
  }

  static List<String> _missingSipCycleDates(
    HoldingSchedule schedule, {
    required List<String> dueDates,
    required String todayIso,
  }) {
    final double sipAmount = schedule.contributionAmount ?? 0.0;
    if (dueDates.isEmpty || sipAmount <= 0) return const <String>[];
    final Map<String, SipLot> cachedByDate = <String, SipLot>{
      for (final SipLot lot in schedule.sipLots) lot.date: lot,
    };
    return <String>[
      for (final String cycleIso in dueDates)
        if (!ScheduleCalculator.isFinalizedHistoricalLot(
          cachedByDate[cycleIso],
          cycleIso: cycleIso,
          todayIso: todayIso,
        ))
          cycleIso,
    ];
  }
}
