import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;

import '../../data/remote/stock/stock_price_service.dart'
    show HistoricalPriceSeries;
import '../../data/repository/asset_repository.dart';
import '../../util/result.dart';
import 'schedule_draft.dart';

/// Looks up the past prices a [ScheduleDraft] needs while it is being edited:
/// after a pause in typing, one request at a time, and no date twice.
class SipPriceLoader {
  SipPriceLoader({
    required this.draft,
    required this.repository,
    required this.symbol,
    required this.onChanged,
  });

  final ScheduleDraft draft;
  final AssetRepository repository;
  final String symbol;

  /// Called when prices have arrived, or when [isLoading] or [hasFailed] may
  /// have changed.
  final void Function() onChanged;

  Timer? _pause;
  Future<void>? _lookup;
  HistoricalPriceSeries? _history;
  String _historyFrom = '';

  /// Dates that were looked up, including those without a closing price.
  final Set<String> _lookedUp = <String>{};
  bool _loading = false;
  bool _failed = false;
  bool _disposed = false;

  bool get isLoading => _loading;

  bool get hasFailed => _failed && _missing.isNotEmpty;

  /// The dates still to look up, earliest first.
  List<String> get _missing => <String>[
    for (final String date in draft.datesWithoutPrice)
      if (!_lookedUp.contains(date)) date,
  ];

  bool get _isPausing => _pause?.isActive ?? false;

  /// Call this after every edit. Prices at hand are used at once.
  void draftChanged() {
    _pause?.cancel();
    final List<String> missing = _missing;
    if (missing.isEmpty) return;
    if (_covers(missing.first)) {
      unawaited(load());
    } else {
      _pause = Timer(const Duration(milliseconds: 600), load);
    }
  }

  /// Looks up what is missing now, or joins the lookup that is running.
  Future<void> load() => _lookup ??= _run().whenComplete(() => _lookup = null);

  /// Lets a lookup that is due or running finish, but does not wait longer than
  /// [limit]. Prices that are not there by then have to do without.
  Future<void> settle(Duration limit) async {
    if (_isPausing) {
      _pause!.cancel();
      unawaited(load());
    }
    await _lookup?.timeout(limit, onTimeout: () {});
  }

  bool get isBusy => _isPausing || _lookup != null;

  void dispose() {
    _disposed = true;
    _pause?.cancel();
  }

  bool _covers(String from) =>
      _history != null && from.compareTo(_historyFrom) >= 0;

  Future<void> _run() async {
    // The draft can change during a request, so look again after each one.
    while (!_isPausing) {
      final List<String> missing = _missing;
      if (missing.isEmpty) break;
      final HistoricalPriceSeries? known = _covers(missing.first)
          ? _history
          : null;
      _failed = false;
      _loading = known == null;
      onChanged();
      final Result<SipPriceResolution> result = await repository
          .resolveSipSchedule(
            symbol: symbol,
            currency: draft.currency,
            schedule: draft.sipToPrice,
            fallbackPrice: draft.latestPrice,
            asOf: draft.today,
            prefetchedHistory: known,
          );
      if (_disposed) return;
      if (result.isSuccess) {
        if (known == null) {
          _history = result.value.history;
          _historyFrom = missing.first;
        }
        _lookedUp.addAll(missing);
        draft.addPrices(result.value);
      } else if (listEquals(_missing, missing)) {
        _failed = true;
        break;
      }
    }
    _loading = false;
    onChanged();
  }
}
