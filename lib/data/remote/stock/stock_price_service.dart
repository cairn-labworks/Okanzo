import '../../../domain/model/holding_schedule.dart' show formatIsoDate;
import '../../../util/result.dart';
import '../api_client.dart';
import 'chart_response.dart';

/// A resolved quote for a market-linked symbol.
class StockQuote {
  const StockQuote({
    required this.symbol,
    required this.price,
    this.currency,
    this.name,
  });

  final String symbol;
  final double price;
  final String? currency;
  final String? name;
}

/// Historical daily closing prices for a symbol over a date range, used to
/// compute accurate cycle-date unit purchases for market SIPs.
class HistoricalPriceSeries {
  const HistoricalPriceSeries({
    required this.symbol,
    required this.closesByIsoDate,
    this.currency,
    this.latestPrice,
    this.name,
  });

  final String symbol;

  /// Trading-day closing prices keyed by `YYYY-MM-DD` (exchange-local trading date).
  final Map<String, double> closesByIsoDate;
  final String? currency;
  final double? latestPrice;
  final String? name;
}

/// Fetches the latest/last-closing price for a ticker symbol and returns a
/// [Result] so callers can surface friendly errors.
class StockPriceService {
  StockPriceService(this._api);

  final StockApi _api;

  static (String?, double) _normalizeMinorCurrency(String? rawCurrency) =>
      switch (rawCurrency) {
        'GBp' || 'GBX' => ('GBP', 100.0),
        'ZAc' => ('ZAR', 100.0),
        'ILA' => ('ILS', 100.0),
        _ => (rawCurrency, 1.0),
      };

  Future<Result<StockQuote>> fetchQuote(
    String symbol, {
    bool isCrypto = false,
  }) async {
    final String cleaned = symbol.trim().toUpperCase();
    if (cleaned.isEmpty) return Result<StockQuote>.failure('Symbol is empty');
    final String ticker = isCrypto && !cleaned.contains('-')
        ? '$cleaned-USD'
        : cleaned;
    try {
      final ChartResponse response = await _api.getChart(ticker);
      final ChartError? error = response.chart?.error;
      if (error != null) {
        return Result<StockQuote>.failure(
          error.description ?? 'Symbol not found',
        );
      }
      final List<ChartResult>? results = response.chart?.result;
      final ChartMeta? meta = (results == null || results.isEmpty)
          ? null
          : results.first.meta;
      if (meta == null) {
        return Result<StockQuote>.failure('No data returned for $ticker');
      }
      final double? price =
          meta.regularMarketPrice ??
          meta.previousClose ??
          meta.chartPreviousClose;
      if (price == null) {
        return Result<StockQuote>.failure('No price available for $ticker');
      }
      // Yahoo uses minor units for some listings; stored values use ISO currencies.
      final (currency, divisor) = _normalizeMinorCurrency(meta.currency);
      return Result<StockQuote>.success(
        StockQuote(
          symbol: ticker,
          price: price / divisor,
          currency: currency,
          name: meta.displayName,
        ),
      );
    } on Object catch (error) {
      if (isOfflineError(error)) return Result<StockQuote>.offline();
      return Result<StockQuote>.failure(_describe(error));
    }
  }

  /// Fetches daily closing prices covering `[start, end]` with a 7-day padding
  /// window around boundaries so weekend/holiday SIP dates still resolve to the
  /// nearest trading day's close.
  Future<Result<HistoricalPriceSeries>> fetchHistoricalCloses(
    String symbol, {
    required DateTime start,
    required DateTime end,
    bool isCrypto = false,
  }) async {
    final String cleaned = symbol.trim().toUpperCase();
    if (cleaned.isEmpty) {
      return Result<HistoricalPriceSeries>.failure('Symbol is empty');
    }
    final String ticker = isCrypto && !cleaned.contains('-')
        ? '$cleaned-USD'
        : cleaned;
    final DateTime paddedStart = DateTime.utc(
      start.year,
      start.month,
      start.day,
    ).subtract(const Duration(days: 7));
    final DateTime paddedEnd = DateTime.utc(
      end.year,
      end.month,
      end.day,
    ).add(const Duration(days: 2));
    final int period1 = paddedStart.millisecondsSinceEpoch ~/ 1000;
    final int period2 = paddedEnd.millisecondsSinceEpoch ~/ 1000;
    try {
      final ChartResponse response = await _api.getChart(
        ticker,
        interval: '1d',
        period1: period1,
        period2: period2,
      );
      final ChartError? error = response.chart?.error;
      if (error != null) {
        return Result<HistoricalPriceSeries>.failure(
          error.description ?? 'Symbol not found',
        );
      }
      final List<ChartResult>? results = response.chart?.result;
      if (results == null || results.isEmpty) {
        return Result<HistoricalPriceSeries>.failure(
          'No history returned for $ticker',
        );
      }
      final ChartResult first = results.first;
      final ChartMeta? meta = first.meta;
      final (currency, divisor) = _normalizeMinorCurrency(meta?.currency);
      final Map<String, double> closesByDate = <String, double>{};
      final List<int> timestamps = first.timestamps ?? const <int>[];
      final List<double?> closes = first.closes ?? const <double?>[];
      final int count = timestamps.length < closes.length
          ? timestamps.length
          : closes.length;
      final Duration exchangeOffset = Duration(seconds: meta?.gmtOffset ?? 0);
      for (int i = 0; i < count; i++) {
        final double? rawClose = closes[i];
        if (rawClose == null || !rawClose.isFinite || rawClose <= 0) continue;
        final DateTime barDate = DateTime.fromMillisecondsSinceEpoch(
          timestamps[i] * 1000,
          isUtc: true,
        ).add(exchangeOffset);
        closesByDate[formatIsoDate(barDate)] = rawClose / divisor;
      }
      final double? rawLatest =
          meta?.regularMarketPrice ??
          meta?.previousClose ??
          meta?.chartPreviousClose;
      return Result<HistoricalPriceSeries>.success(
        HistoricalPriceSeries(
          symbol: ticker,
          closesByIsoDate: closesByDate,
          currency: currency,
          latestPrice: rawLatest != null && rawLatest.isFinite && rawLatest > 0
              ? rawLatest / divisor
              : null,
          name: meta?.displayName,
        ),
      );
    } on Object catch (error) {
      if (isOfflineError(error)) return Result<HistoricalPriceSeries>.offline();
      return Result<HistoricalPriceSeries>.failure(_describe(error));
    }
  }

  static String _describe(Object error) {
    final String message = error.toString();
    return message.isEmpty ? 'Price lookup failed' : message;
  }
}
