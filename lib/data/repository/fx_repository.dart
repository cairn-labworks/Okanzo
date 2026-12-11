import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;

import '../../util/result.dart';
import '../local/dao/fx_rate_dao.dart';
import '../local/entity/fx_rate_entity.dart';
import '../remote/api_client.dart';
import '../remote/fx/fx_api.dart';
import 'currency_converter.dart';

class FxRepository {
  FxRepository(this._dao, this._api, {Future<void> Function()? onRatesUpdated})
    : _onRatesUpdated = onRatesUpdated;

  static const int _defaultMaxAgeMillis = 12 * 60 * 60 * 1000; // 12 hours

  final FxRateDao _dao;
  final FxApi _api;
  final Future<void> Function()? _onRatesUpdated;
  CurrencyConverter? _cachedConverter;
  int? _cachedLatestTimestamp;
  int _writeRevision = 0;
  Future<CurrencyConverter>? _inFlightLoad;
  Future<Result<void>>? _inFlightRefresh;
  StreamController<CurrencyConverter>? _converterController;
  StreamSubscription<List<FxRateEntity>>? _daoSub;

  /// Emits the cached converter immediately when available and shares a single
  /// database observation across all active listeners without an async gap.
  Stream<CurrencyConverter> get converter => Stream<CurrencyConverter>.multi((
    MultiStreamController<CurrencyConverter> sub,
  ) {
    final CurrencyConverter? initial = _cachedConverter;
    CurrencyConverter? lastDelivered;
    final StreamSubscription<CurrencyConverter> sharedSub =
        _sharedConverterStream.listen(
          (CurrencyConverter next) {
            if (lastDelivered != null &&
                mapEquals(lastDelivered!.unitsPerUsd, next.unitsPerUsd)) {
              return;
            }
            lastDelivered = next;
            sub.add(next);
          },
          onError: sub.addError,
          onDone: sub.close,
        );
    if (initial != null && lastDelivered == null) {
      lastDelivered = initial;
      sub.add(initial);
    }
    sub.onCancel = sharedSub.cancel;
  });

  Stream<CurrencyConverter> get _sharedConverterStream {
    StreamController<CurrencyConverter>? controller = _converterController;
    if (controller == null) {
      controller = StreamController<CurrencyConverter>.broadcast(
        onListen: _startDaoObservation,
        onCancel: _stopDaoObservation,
      );
      _converterController = controller;
    }
    return controller.stream;
  }

  void _startDaoObservation() {
    if (_daoSub != null) return;
    final int startedWriteRevision = _writeRevision;
    bool isFirstEvent = true;
    _daoSub = _dao.observeAll().listen(
      (List<FxRateEntity> rates) {
        final bool first = isFirstEvent;
        isFirstEvent = false;
        // If refreshRates() committed newer rates while the initial DAO query
        // was still in flight, do not overwrite the cache with the older read.
        if (first && _writeRevision != startedWriteRevision) {
          return;
        }
        final CurrencyConverter next = _toConverter(rates);
        _broadcastConverter(next);
      },
      onError: (Object error, StackTrace stackTrace) {
        final StreamController<CurrencyConverter>? controller =
            _converterController;
        if (controller != null && !controller.isClosed) {
          controller.addError(error, stackTrace);
        }
      },
      onDone: () {
        _daoSub = null;
      },
    );
  }

  void _broadcastConverter(CurrencyConverter next) {
    final StreamController<CurrencyConverter>? controller =
        _converterController;
    if (controller != null && controller.hasListener && !controller.isClosed) {
      controller.add(next);
    }
  }

  void _stopDaoObservation() {
    final StreamSubscription<List<FxRateEntity>>? sub = _daoSub;
    _daoSub = null;
    if (sub != null) unawaited(sub.cancel());
  }

  Future<CurrencyConverter> currentConverter() {
    final CurrencyConverter? cached = _cachedConverter;
    if (cached != null) return Future<CurrencyConverter>.value(cached);
    final Future<CurrencyConverter>? pending = _inFlightLoad;
    if (pending != null) return pending;
    final int startedWriteRevision = _writeRevision;
    final Future<CurrencyConverter> load = _dao.getAll().then((
      List<FxRateEntity> rates,
    ) {
      if (_writeRevision != startedWriteRevision) {
        final CurrencyConverter? fresher = _cachedConverter;
        if (fresher != null) return fresher;
      }
      return _toConverter(rates);
    });
    _inFlightLoad = load;
    return load.whenComplete(() {
      if (identical(_inFlightLoad, load)) {
        _inFlightLoad = null;
      }
    });
  }

  Future<int?> latestTimestamp() async {
    final int? cached = _cachedLatestTimestamp;
    if (cached != null) return cached;
    final int startedWriteRevision = _writeRevision;
    final int? latest = await _dao.latestTimestamp();
    if (_writeRevision != startedWriteRevision) {
      return _cachedLatestTimestamp;
    }
    if (latest != null) _cachedLatestTimestamp = latest;
    return latest;
  }

  /// Converts using cached rates, fetching them if either currency is missing.
  /// Unlike approximate portfolio totals, a stored price must never use 1:1.
  Future<Result<double>> convertAmount(
    double amount,
    String from,
    String to,
  ) async {
    if (!amount.isFinite || from.isEmpty || to.isEmpty) {
      return Result<double>.failure('Invalid currency conversion');
    }
    if (from == to) return Result<double>.success(amount);
    Result<void>? pendingResult;
    final Future<Result<void>>? pending = _inFlightRefresh;
    if (pending != null) {
      pendingResult = await pending;
    }
    CurrencyConverter rates = await currentConverter();
    if (!rates.canConvert(from) || !rates.canConvert(to)) {
      if (pendingResult != null) {
        if (pendingResult.isFailure) {
          return Result<double>.failure(
            pendingResult.errorMessage!,
            isOffline: pendingResult.isOffline,
          );
        }
      } else {
        final Result<void> refreshed = await refreshRates();
        if (refreshed.isFailure) {
          return Result<double>.failure(
            refreshed.errorMessage!,
            isOffline: refreshed.isOffline,
          );
        }
        rates = await currentConverter();
      }
    }
    if (!rates.canConvert(from) || !rates.canConvert(to)) {
      return Result<double>.failure('Exchange rates unavailable for $from/$to');
    }
    final double converted = rates.convert(amount, from, to);
    return converted.isFinite
        ? Result<double>.success(converted)
        : Result<double>.failure('Invalid currency conversion');
  }

  /// Fetches and caches the latest USD-based exchange rates.
  Future<Result<void>> refreshRates() {
    final Future<Result<void>>? existing = _inFlightRefresh;
    if (existing != null) return existing;
    final Future<Result<void>> future = _doRefreshRates();
    _inFlightRefresh = future;
    return future.whenComplete(() {
      if (identical(_inFlightRefresh, future)) {
        _inFlightRefresh = null;
      }
    });
  }

  Future<Result<void>> _doRefreshRates() async {
    try {
      final FxResponse response = await _api.getLatest('USD');
      final Map<String, double>? rates = response.rates;
      if (response.result != 'success' || rates == null || rates.isEmpty) {
        return Result<void>.failure('Exchange rates unavailable');
      }
      final int now = DateTime.now().millisecondsSinceEpoch;
      final List<FxRateEntity> entities = <FxRateEntity>[
        for (final MapEntry<String, double> rate in rates.entries)
          FxRateEntity(
            currency: rate.key,
            unitsPerUsd: rate.value,
            timestamp: now,
          ),
      ];
      await _dao.upsertAll(entities);
      _writeRevision++;
      final CurrencyConverter fresh = _toConverter(entities);
      _cachedLatestTimestamp = now;
      _broadcastConverter(fresh);
      if (_onRatesUpdated != null) {
        try {
          await _onRatesUpdated();
        } on Object {
          // Snapshot recording must never fail an FX refresh.
        }
      }
      return Result<void>.success(null);
    } on Object catch (error) {
      if (isOfflineError(error)) return Result<void>.offline();
      return Result<void>.failure(error.toString());
    }
  }

  /// Refreshes only if the cache is empty or older than [maxAgeMillis].
  Future<Result<void>> ensureFreshRates([
    int maxAgeMillis = _defaultMaxAgeMillis,
  ]) async {
    final Future<Result<void>>? existing = _inFlightRefresh;
    if (existing != null) return existing;
    final int? latest = await latestTimestamp();
    final bool fresh =
        latest != null &&
        DateTime.now().millisecondsSinceEpoch - latest < maxAgeMillis;
    return fresh ? Result<void>.success(null) : refreshRates();
  }

  CurrencyConverter _toConverter(List<FxRateEntity> rates) {
    int? maxTimestamp;
    final Map<String, double> unitsPerUsd = <String, double>{};
    for (final FxRateEntity rate in rates) {
      unitsPerUsd[rate.currency] = rate.unitsPerUsd;
      if (maxTimestamp == null || rate.timestamp > maxTimestamp) {
        maxTimestamp = rate.timestamp;
      }
    }
    _cachedLatestTimestamp = maxTimestamp;
    return _cachedConverter = CurrencyConverter(unitsPerUsd);
  }
}
