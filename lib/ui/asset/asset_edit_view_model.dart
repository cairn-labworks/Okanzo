import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/local/entity/asset_entity.dart';
import '../../data/remote/stock/stock_price_service.dart';
import '../../data/remote/stock/stock_search_service.dart';
import '../../data/repository/asset_repository.dart';
import '../../data/repository/settings_repository.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../domain/model/precious_metal.dart';
import '../../domain/model/stock_exchange.dart';
import '../../util/result.dart';
import 'asset_form_state.dart';

/// One-shot outcomes of the asset editor.
enum AssetEditEventType { saved, deleted, error }

class AssetEditEvent {
  const AssetEditEvent(
    this.type, [
    this.message,
    this.savedAsset,
    this.previousAsset,
  ]);

  final AssetEditEventType type;
  final String? message;
  final AssetEntity? savedAsset;
  final AssetEntity? previousAsset;
}

class AssetEditViewModel extends ChangeNotifier {
  AssetEditViewModel({
    required AssetRepository assetRepository,
    required SettingsRepository settingsRepository,
    required int portfolioId,
    required int assetId,
  }) : _assetRepository = assetRepository,
       _settingsRepository = settingsRepository,
       _portfolioId = portfolioId,
       _assetId = assetId,
       _form = AssetFormState(portfolioId: portfolioId) {
    unawaited(_load());
  }

  final AssetRepository _assetRepository;
  final SettingsRepository _settingsRepository;
  final int _portfolioId;
  final int _assetId;

  AssetFormState _form;
  AssetEntity? _loadedEntity;
  AssetEditEvent? _event;
  int _priceRequest = 0;
  bool _convertingCurrency = false;
  bool _cancelled = false;
  bool _disposed = false;
  Result<StockQuote>? _quoteAttempt;
  bool _metalOffline = false;

  AssetFormState get form => _form;

  AssetEditEvent? get event => _event;

  /// The schedule in the database, or null without one. The prices it recorded
  /// belong to the ticker and currency it was saved with, so they are left out
  /// once either has changed.
  HoldingSchedule? get savedSchedule {
    final AssetEntity? stored = _loadedEntity;
    if (stored == null) return null;
    final AssetFormState saved = AssetFormState.fromEntity(stored);
    return saved.quoteSymbol == _form.quoteSymbol &&
            saved.currency == _form.currency
        ? saved.schedule
        : saved.schedule?.copyWith(sipLots: const <SipLot>[]);
  }

  List<StockExchange> get preferredExchanges =>
      _settingsRepository.current.preferredExchanges;

  Future<void> savePreferredExchanges(List<StockExchange> exchanges) async {
    await _settingsRepository.setPreferredExchanges(exchanges);
    if (!_form.isEditing &&
        _form.symbol.trim().isEmpty &&
        !preferredExchanges.contains(_form.exchange)) {
      _form = _form.withExchange(
        preferredExchanges.firstOrNull ?? StockExchange.other,
      );
    }
    notifyListeners();
  }

  Future<void> _load() async {
    if (_assetId != 0) {
      final AssetEntity? asset = await _assetRepository.getById(_assetId);
      if (asset != null) {
        _loadedEntity = asset;
        _form = AssetFormState.fromEntity(asset);
        notifyListeners();
        return;
      }
    }
    final String base = _settingsRepository.current.baseCurrency;
    final StockExchange exchange =
        preferredExchanges.firstOrNull ?? StockExchange.other;
    _update(_form.copyWith(currency: base, exchange: exchange, loading: false));
  }

  void _update(AssetFormState next) {
    _form = next;
    notifyListeners();
  }

  void _updateQuoteInput(AssetFormState next) {
    _quoteAttempt = null;
    _metalOffline = false;
    _priceRequest++;
    _convertingCurrency = false;
    _update(next.copyWith(isFetchingPrice: false, isSaving: false));
  }

  void onTypeChange(AssetType type) {
    if (type == _form.type) return;
    final bool wasMarket = _form.type.isMarketLinked;
    final bool isMarket = type.isMarketLinked;
    final String nextName = switch ((wasMarket, isMarket)) {
      (true, true) => '',
      (true, false) => _form.customName,
      (false, true) => '',
      (false, false) => _form.name,
    };
    final String nextCustomName = switch ((wasMarket, isMarket)) {
      (false, true) =>
        _form.customName.trim().isNotEmpty ? _form.customName : _form.name,
      _ => _form.customName,
    };
    final bool keepSchedule =
        _form.schedule != null &&
        ((_form.schedule!.type == ScheduleType.sip &&
                (type == AssetType.stock || type == AssetType.mutualFund)) ||
            ((_form.schedule!.type == ScheduleType.fixedDeposit ||
                    _form.schedule!.type == ScheduleType.recurringDeposit) &&
                type == AssetType.bankDeposit));
    // Stop first: the value depends on the type and quote cleared below.
    final AssetFormState current = keepSchedule ? _form : _form.stopSchedule();
    _updateQuoteInput(
      current.copyWith(
        type: type,
        name: nextName,
        customName: nextCustomName,
        clearMetal: true,
        customPrice: false,
        useTotalValue: false,
        pricePerUnit: type == AssetType.metals || _form.type == AssetType.metals
            ? ''
            : null,
        manualValue: type == AssetType.metals || _form.type == AssetType.metals
            ? ''
            : null,
        quantity:
            type == AssetType.metals && _form.type != AssetType.gold ||
                _form.type == AssetType.metals
            ? ''
            : null,
        exchange: _form.usesStockExchange
            ? _form.exchange
            : StockExchange.fromSymbol(_form.symbol),
        clearLastPrice: true,
      ),
    );
  }

  void onNameChange(String value) => _update(_form.copyWith(name: value));

  void onCustomNameChange(String value) =>
      _update(_form.copyWith(customName: value));

  Future<void> onCurrencyChange(String value) async {
    if (_form.type == AssetType.metals && value != _form.currency) {
      _updateQuoteInput(
        _form.copyWith(
          currency: value,
          clearLastPrice: true,
          pricePerUnit: _form.customPrice ? null : '',
        ),
      );
      if (!_form.customPrice && !_form.useTotalValue) await fetchMetalPrice();
      return;
    }
    if (value == _form.currency) {
      if (_convertingCurrency) {
        _priceRequest++;
        _convertingCurrency = false;
        _update(_form.copyWith(isFetchingPrice: false));
      }
      return;
    }
    final int request = ++_priceRequest;
    _quoteAttempt = null;
    final double? price = _form.lastPrice;
    if (!_form.type.isMarketLinked || price == null) {
      _convertingCurrency = false;
      final HoldingSchedule? nextSchedule =
          _form.schedule?.type == ScheduleType.sip &&
              _form.schedule!.sipLots.isNotEmpty
          ? _form.schedule!.copyWith(sipLots: const <SipLot>[])
          : _form.schedule;
      _update(
        _form.copyWith(
          currency: value,
          schedule: nextSchedule,
          isFetchingPrice: false,
          isSaving: false,
        ),
      );
      return;
    }
    final String from = _form.currency;
    _convertingCurrency = true;
    _update(_form.copyWith(isFetchingPrice: true, isSaving: false));
    final Result<double> converted = await _assetRepository.convertPrice(
      price,
      from,
      value,
    );
    if (_disposed || request != _priceRequest) return;
    _convertingCurrency = false;
    if (converted.isSuccess) {
      final HoldingSchedule? nextSchedule =
          _form.schedule?.type == ScheduleType.sip
          ? _form.schedule!.copyWith(sipLots: const <SipLot>[])
          : _form.schedule;
      _update(
        _form.copyWith(
          currency: value,
          lastPrice: converted.value,
          schedule: nextSchedule,
          isFetchingPrice: false,
        ),
      );
    } else {
      _update(_form.copyWith(isFetchingPrice: false));
      _emit(
        AssetEditEvent(
          AssetEditEventType.error,
          "Couldn't convert currency: ${converted.errorMessage}",
        ),
      );
    }
  }

  void onQuantityChange(String value) =>
      _update(_form.copyWith(quantity: filterDecimal(value)));

  void onMetalChange(PreciousMetal metal) {
    if (metal == _form.metal) return;
    _updateQuoteInput(
      _form.copyWith(
        metal: metal,
        clearPurity: true,
        clearLastPrice: true,
        pricePerUnit: '',
        customPrice: false,
        useTotalValue: !metal.hasPurity,
        quantity: '',
        manualValue: '',
      ),
    );
  }

  Future<void> onPurityChange(String purity) async {
    if (_form.metal?.grades[purity] == null || purity == _form.purity) return;
    _updateQuoteInput(
      _form.copyWith(
        purity: purity,
        clearLastPrice: !_form.customPrice,
        pricePerUnit: _form.customPrice ? null : '',
      ),
    );
    if (!_form.customPrice && !_form.useTotalValue) await fetchMetalPrice();
  }

  void onTotalValueChange(bool value) {
    if (_form.useTotalValue == value) return;
    _updateQuoteInput(_form.copyWith(useTotalValue: value));
    if (!value && !_form.customPrice && _form.lastPrice == null) {
      unawaited(fetchMetalPrice());
    }
  }

  Future<void> fetchMetalPrice() async {
    final metal = _form.metal;
    final purity = _form.purity;
    if (_form.type != AssetType.metals ||
        _form.useTotalValue ||
        metal?.ticker == null ||
        purity == null) {
      return;
    }
    final int request = ++_priceRequest;
    _update(_form.copyWith(isFetchingPrice: true));
    final Result<double> result = await _assetRepository.fetchMetalPrice(
      metal!,
      purity,
      currency: _form.currency,
    );
    if (_disposed || _cancelled || request != _priceRequest) return;
    _metalOffline = result.isOffline;
    _update(
      _form.copyWith(
        lastPrice: result.isSuccess ? result.value : null,
        pricePerUnit: result.isSuccess ? formatInput(result.value) : null,
        customPrice: result.isSuccess ? false : null,
        lastPriceTimestamp: result.isSuccess
            ? DateTime.now().millisecondsSinceEpoch
            : null,
        isFetchingPrice: false,
      ),
    );
    if (result.isFailure) {
      _emit(
        AssetEditEvent(
          AssetEditEventType.error,
          "Couldn't fetch price: ${result.errorMessage}",
        ),
      );
    }
  }

  void onPricePerUnitChange(String value) {
    if (_form.type == AssetType.metals) {
      _updateQuoteInput(_form.copyWith(pricePerUnit: value, customPrice: true));
    } else {
      _update(_form.copyWith(pricePerUnit: filterDecimal(value)));
    }
  }

  void onSymbolChange(String value) =>
      _updateQuoteInput(_form.withSymbol(value));

  void onExchangeChange(StockExchange value) {
    if (value != _form.exchange) {
      _updateQuoteInput(_form.withExchange(value));
    }
  }

  void onStockSelected(StockSearchResult result) {
    final StockExchange nextExchange = _form.usesStockExchange
        ? StockExchange.fromSymbol(result.symbol)
        : _form.exchange;
    final String nextQuoteSymbol = _form.usesStockExchange
        ? nextExchange.qualify(result.symbol)
        : result.symbol.trim().toUpperCase();
    final HoldingSchedule? nextSchedule =
        nextQuoteSymbol != _form.quoteSymbol &&
            _form.schedule?.type == ScheduleType.sip &&
            _form.schedule!.sipLots.isNotEmpty
        ? _form.schedule!.copyWith(sipLots: const <SipLot>[])
        : _form.schedule;
    _updateQuoteInput(
      _form.copyWith(
        symbol: result.symbol,
        exchange: nextExchange,
        name: result.name,
        schedule: nextSchedule,
        clearLastPrice: true,
      ),
    );
  }

  void onManualValueChange(String value) => _update(
    _form.copyWith(
      manualValue: _form.type == AssetType.metals
          ? value
          : filterDecimal(value),
    ),
  );

  /// Applies [schedule], or stops the current one when it is null.
  void onScheduleChange(
    HoldingSchedule? schedule, {
    String? updatedManualValue,
    double? resolvedLatestPrice,
    String? resolvedAssetName,
  }) {
    final String? cleanName = resolvedAssetName?.trim();
    final AssetFormState current = schedule == null
        ? _form.stopSchedule()
        : _form;
    _update(
      current.copyWith(
        schedule: schedule,
        manualValue: updatedManualValue != null
            ? filterDecimal(updatedManualValue)
            : null,
        lastPrice: resolvedLatestPrice,
        lastPriceTimestamp: resolvedLatestPrice != null
            ? DateTime.now().millisecondsSinceEpoch
            : null,
        name:
            _form.type.isMarketLinked &&
                cleanName != null &&
                cleanName.isNotEmpty &&
                _form.name.trim().isEmpty
            ? cleanName
            : null,
      ),
    );
  }

  void onNotesChange(String value) => _update(_form.copyWith(notes: value));

  Future<void> fetchPrice() async {
    final String symbol = _form.quoteSymbol;
    final AssetType type = _form.type;
    final StockExchange exchange = _form.exchange;
    final String currency = _form.currency;
    if (symbol.isEmpty) {
      _emit(
        const AssetEditEvent(
          AssetEditEventType.error,
          'Enter a ticker symbol first',
        ),
      );
      return;
    }
    final int request = ++_priceRequest;
    _convertingCurrency = false;
    _update(_form.copyWith(isFetchingPrice: true));
    final Result<StockQuote> result = await _assetRepository.fetchQuote(
      symbol,
      currency: currency,
      isCrypto: type == AssetType.crypto,
    );
    if (_disposed) return;
    if (request != _priceRequest) {
      if (!_form.isFetchingPrice &&
          _form.type == type &&
          _form.exchange != exchange) {
        _emit(
          const AssetEditEvent(
            AssetEditEventType.error,
            'Ticker or exchange changed; fetch the price again',
          ),
        );
      }
      return;
    }
    if (result.isSuccess) {
      _quoteAttempt = result;
      final StockQuote quote = result.value;
      final String? fetchedName = quote.name?.trim();
      _update(
        _form.copyWith(
          isFetchingPrice: false,
          lastPrice: quote.price,
          lastPriceTimestamp: DateTime.now().millisecondsSinceEpoch,
          name: fetchedName != null && fetchedName.isNotEmpty
              ? fetchedName
              : null,
        ),
      );
    } else {
      _quoteAttempt = result;
      _update(_form.copyWith(isFetchingPrice: false));
      _emit(
        AssetEditEvent(
          AssetEditEventType.error,
          "Couldn't fetch price: ${result.errorMessage}",
        ),
      );
    }
  }

  Future<void> save() async {
    if (_form.isSaving) return;
    if (_form.isFetchingPrice) {
      _emit(
        const AssetEditEvent(
          AssetEditEventType.error,
          'Wait for the price update to finish',
        ),
      );
      return;
    }
    final String? error = _form.validate();
    if (error != null) {
      _emit(AssetEditEvent(AssetEditEventType.error, error));
      return;
    }
    _update(_form.copyWith(isSaving: true));
    String? notice;
    if (_form.type == AssetType.metals && !_form.toEntity().isPriced) {
      notice = _metalOffline
          ? 'No internet connection. Saved without latest price — refresh when online.'
          : 'Saved without a metal price. Refresh when available.';
    }
    if (_form.valuationMode == ValuationMode.market &&
        _form.lastPrice == null) {
      final int request = ++_priceRequest;
      _convertingCurrency = false;
      final Result<StockQuote> quote =
          _quoteAttempt ??
          await _assetRepository.fetchQuote(
            _form.quoteSymbol,
            currency: _form.currency,
            isCrypto: _form.type == AssetType.crypto,
          );
      if (_cancelled || _disposed || request != _priceRequest) {
        if (!_cancelled && !_disposed && _form.isSaving) {
          _update(_form.copyWith(isSaving: false));
        }
        return;
      }
      if (quote.isSuccess) {
        final String? fetchedName = quote.value.name?.trim();
        _form = _form.copyWith(
          lastPrice: quote.value.price,
          lastPriceTimestamp: DateTime.now().millisecondsSinceEpoch,
          name: fetchedName != null && fetchedName.isNotEmpty
              ? fetchedName
              : null,
        );
      } else {
        notice = quote.isOffline
            ? 'No internet connection. Saved without latest price — refresh when online.'
            : 'Saved without latest price: ${quote.errorMessage}';
      }
    }
    if (_form.hasActiveSip && _form.schedule != null) {
      final int request = ++_priceRequest;
      final Result<SipPriceResolution> sipResolved = await _assetRepository
          .resolveSipSchedule(
            symbol: _form.quoteSymbol,
            currency: _form.currency,
            schedule: _form.schedule!,
            isCrypto: _form.type == AssetType.crypto,
            fallbackPrice: _form.lastPrice,
          );
      if (_cancelled || _disposed || request != _priceRequest) {
        if (!_cancelled && !_disposed && _form.isSaving) {
          _update(_form.copyWith(isSaving: false));
        }
        return;
      }
      if (sipResolved.isSuccess) {
        final String? fetchedName = sipResolved.value.name?.trim();
        _form = _form.copyWith(
          schedule: sipResolved.value.schedule,
          lastPrice: _form.lastPrice ?? sipResolved.value.latestPrice,
          lastPriceTimestamp:
              (_form.lastPrice ?? sipResolved.value.latestPrice) != null
              ? DateTime.now().millisecondsSinceEpoch
              : null,
          name:
              fetchedName != null &&
                  fetchedName.isNotEmpty &&
                  _form.name.trim().isEmpty
              ? fetchedName
              : null,
        );
      }
    }
    if (_cancelled || _disposed) return;
    final AssetEntity toSave = _form.toEntity();
    final int savedId = await _assetRepository.save(toSave);
    if (_cancelled || _disposed) return;
    _emit(
      AssetEditEvent(
        AssetEditEventType.saved,
        notice,
        toSave.copyWith(id: savedId),
        _loadedEntity,
      ),
    );
  }

  void cancel() {
    _cancelled = true;
    _priceRequest++;
    _convertingCurrency = false;
  }

  Future<void> delete() async {
    if (_assetId == 0) return;
    await _assetRepository.delete(_assetId);
    _emit(const AssetEditEvent(AssetEditEventType.deleted));
  }

  void consumeEvent() {
    _event = null;
  }

  void _emit(AssetEditEvent event) {
    _event = event;
    notifyListeners();
  }

  int get portfolioId => _portfolioId;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
