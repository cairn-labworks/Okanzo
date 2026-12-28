import 'dart:convert';

import 'package:okanzo/data/backup/backup_mapper.dart';
import 'package:okanzo/data/local/entity/asset_entity.dart';
import 'package:okanzo/data/local/entity/liability_entity.dart';
import 'package:okanzo/domain/model/asset_type.dart';
import 'package:okanzo/domain/model/holding_schedule.dart';
import 'package:okanzo/domain/model/liability_type.dart';
import 'package:okanzo/domain/model/stock_exchange.dart';
import 'package:okanzo/ui/asset/asset_form_state.dart';
import 'package:okanzo/ui/liability/liability_form_state.dart';
import 'package:test/test.dart';

void main() {
  test('holding editors reject decimal inputs that would change on save', () {
    const String sixteenNines = '9999999999999999';
    const String exactLargeAmount = '9999999999999998';
    const asset = AssetFormState(type: AssetType.cash, name: 'Cash');
    const liability = LiabilityFormState(name: 'Loan');
    expect(
      asset.copyWith(manualValue: sixteenNines).validate(),
      numberPrecisionError,
    );
    expect(
      liability.copyWith(amount: sixteenNines).validate(),
      numberPrecisionError,
    );
    expect(asset.copyWith(manualValue: exactLargeAmount).validate(), isNull);
    expect(liability.copyWith(amount: '000.12500').validate(), isNull);
  });

  test('blocks whole inputs whose printed double hides storage rounding', () {
    const asset = AssetFormState(type: AssetType.cash, name: 'Cash');
    const liability = LiabilityFormState(name: 'Loan');
    // The double prints as ...0100, but represents ...0128.
    expect(
      asset.copyWith(manualValue: '1000000000000000100').validate(),
      numberPrecisionError,
    );
    expect(
      liability.copyWith(amount: '1000000000000000100.00').validate(),
      numberPrecisionError,
    );
    expect(
      asset.copyWith(manualValue: '1000000000000000000').validate(),
      isNull,
    );
  });

  test('NSE qualifies bare symbols and recognizes existing Yahoo tickers', () {
    expect(StockExchange.nse.qualify(' reliance '), 'RELIANCE.NS');
    expect(StockExchange.nse.qualify('RELIANCE.NS'), 'RELIANCE.NS');
    expect(StockExchange.fromSymbol('RELIANCE.NS'), StockExchange.nse);
    expect(StockExchange.fromSymbol('RELIANCE.BO'), StockExchange.bse);
    expect(StockExchange.nse.currency, 'INR');
  });

  group('Valuables valuation', () {
    AssetEntity holding({bool total = false, String item = 'gold'}) =>
        AssetEntity.fromMap({
          'id': 42,
          'portfolioId': 1,
          'type': 'METALS',
          'name': 'Valuable',
          'currency': 'USD',
          'metal': item,
          'purity': item == 'gold' ? '22K' : null,
          'quantity': 10.5,
          'pricePerUnit': 8750.25,
          'lastPrice': 10000.0,
          'manualValue': 98000.5,
          'customPrice': 1,
          'useTotalValue': total ? 1 : 0,
          'createdAt': 0,
          'updatedAt': 0,
        });

    test('custom rate takes precedence over fetched rate after editing', () {
      final form = AssetFormState.fromEntity(holding());
      expect(form.validate(), isNull);
      expect(form.estimatedValue, 91877.625);
      expect(form.toEntity().value, 91877.625);
      expect(form.toEntity().toMap()['customPrice'], 1);
    });

    test('total replaces multiplication and retains inactive inputs', () {
      final form = AssetFormState.fromEntity(holding(total: true));
      expect(form.validate(), isNull);
      expect(form.estimatedValue, 98000.5);
      final restored = AssetFormState.fromEntity(
        AssetEntity.fromMap(form.toEntity().copyWith(id: 42).toMap()),
      );
      expect(restored.estimatedValue, 98000.5);
      expect(restored.quantity, '10.5');
      expect(restored.pricePerUnit, '8750.25');
      expect(restored.toEntity().toMap()['useTotalValue'], 1);
    });

    test('invalid custom decimals cannot fall back to an old quote', () {
      final form = AssetFormState.fromEntity(holding());
      for (final input in ['', '-5', '0', 'NaN', 'Infinity', '1e3', '1.2.3']) {
        expect(
          form.copyWith(pricePerUnit: input).validate(),
          isNotNull,
          reason: input,
        );
      }
      expect(form.copyWith(pricePerUnit: '.5').estimatedValue, 5.25);
      expect(form.copyWith(pricePerUnit: '.5').validate(), isNull);
    });

    test('gemstones and jewellery use total values without purity', () {
      for (final item in [
        'diamond',
        'gemstone',
        'jewellery',
        'otherPrecious',
      ]) {
        final form = AssetFormState.fromEntity(
          holding(total: true, item: item),
        );
        expect(form.validate(), isNull, reason: item);
        expect(form.toEntity().value, 98000.5);
        expect(form.toEntity().toMap()['metal'], item);
      }
    });
    test(
      'small fractional rates and large totals reopen as valid decimals',
      () {
        final tiny = AssetFormState.fromEntity(
          holding().copyWith(pricePerUnit: 1e-9),
        );
        expect(tiny.pricePerUnit, '0.000000001');
        expect(tiny.validate(), isNull);
        final large = AssetFormState.fromEntity(
          holding(total: true).copyWith(manualValue: 1e20),
        );
        expect(large.manualValue, '100000000000000000000');
        expect(large.toEntity().value, 1e20);
      },
    );
    test('nonfinite inactive inputs cannot poison a valid backup', () {
      final total = AssetFormState.fromEntity(holding(total: true))
          .copyWith(pricePerUnit: 'Infinity');
      final weighted = AssetFormState.fromEntity(holding())
          .copyWith(manualValue: 'Infinity');
      expect(total.validate(), isNull);
      expect(weighted.validate(), isNull);
      expect(total.toEntity().pricePerUnit, isNull);
      expect(weighted.toEntity().manualValue, isNull);
      for (final form in [total, weighted]) {
        expect(
          () => jsonEncode(assetToBackup(form.toEntity()).toJson()),
          returnsNormally,
        );
      }
    });

    test(
      'automatic holdings reopen with refreshed rate rather than cached input',
      () {
        final automatic = holding().copyWith(
          customPrice: false,
          quantity: 2,
          pricePerUnit: 80,
          lastPrice: 100,
        );
        final form = AssetFormState.fromEntity(automatic);
        expect(form.pricePerUnit, '100');
        expect(form.estimatedValue, 200);
        expect(
          form
              .copyWith(customPrice: true, pricePerUnit: '100.0')
              .toEntity()
              .value,
          200,
        );
      },
    );
  });
  test('editing a holding preserves its saved custom arrangement', () {
    const AssetEntity asset = AssetEntity(
      id: 1,
      position: 7,
      portfolioId: 1,
      type: AssetType.cash,
      name: 'Cash',
      currency: 'USD',
      manualValue: 10,
      createdAt: 0,
      updatedAt: 0,
    );
    const LiabilityEntity liability = LiabilityEntity(
      id: 2,
      position: 5,
      portfolioId: 1,
      type: LiabilityType.loan,
      name: 'Loan',
      currency: 'USD',
      amount: 10,
      createdAt: 0,
      updatedAt: 0,
    );
    expect(
      AssetFormState.fromEntity(asset)
          .copyWith(manualValue: '20')
          .toEntity()
          .position,
      7,
    );
    expect(
      LiabilityFormState.fromEntity(liability)
          .copyWith(amount: '20')
          .toEntity()
          .position,
      5,
    );
  });
  group('AssetFormState exchange selection', () {
    test('exchange suffixes and currencies match Yahoo coverage', () {
      const Map<StockExchange, (String, String?)> expected =
          <StockExchange, (String, String?)>{
            StockExchange.us: ('', 'USD'),
            StockExchange.shanghai: ('.SS', 'CNY'),
            StockExchange.euronextParis: ('.PA', 'EUR'),
            StockExchange.euronextAmsterdam: ('.AS', 'EUR'),
            StockExchange.euronextBrussels: ('.BR', 'EUR'),
            StockExchange.euronextLisbon: ('.LS', 'EUR'),
            StockExchange.euronextDublin: ('.IR', 'EUR'),
            StockExchange.euronextOslo: ('.OL', 'NOK'),
            StockExchange.euronextMilan: ('.MI', 'EUR'),
            StockExchange.tokyo: ('.T', 'JPY'),
            StockExchange.hongKong: ('.HK', 'HKD'),
            StockExchange.bse: ('.BO', 'INR'),
            StockExchange.nse: ('.NS', 'INR'),
            StockExchange.other: ('', null),
          };

      expect(expected.keys, unorderedEquals(StockExchange.values));
      for (final MapEntry<StockExchange, (String, String?)> entry
          in expected.entries) {
        expect(entry.key.suffix, entry.value.$1);
        expect(entry.key.currency, entry.value.$2);
      }
    });

    test('adds each exchange suffix when saving stocks and funds', () {
      for (final AssetType type in <AssetType>[
        AssetType.stock,
        AssetType.mutualFund,
      ]) {
        for (final StockExchange exchange in StockExchange.values) {
          final AssetFormState form = AssetFormState(
            type: type,
            name: 'Holding',
            quantity: '1',
          ).withExchange(exchange).withSymbol(exchange.example);
          final String symbol = exchange.qualify(exchange.example);

          expect(form.validate(), isNull);
          expect(form.quoteSymbol, symbol);
          expect(form.toEntity().symbol, symbol);
        }
      }
    });

    test(
      'preserves leading zeros and accepts full tickers without doubling',
      () {
        final AssetFormState form = const AssetFormState()
            .withExchange(StockExchange.hongKong)
            .withSymbol(' 0700.hk ');

        expect(form.exchange, StockExchange.hongKong);
        expect(form.quoteSymbol, '0700.HK');
        expect(form.toEntity().symbol, '0700.HK');
      },
    );

    test('a full ticker selects its exchange and currency', () {
      final AssetFormState form = const AssetFormState(currency: 'USD')
          .withSymbol('reliance.bo');

      expect(form.exchange, StockExchange.bse);
      expect(form.currency, 'INR');
      expect(form.quoteSymbol, 'RELIANCE.BO');
    });

    test('changing exchange replaces the suffix and clears the quote', () {
      final AssetFormState form = const AssetFormState(
        symbol: 'RELIANCE.BO',
        exchange: StockExchange.bse,
        currency: 'INR',
        lastPrice: 100,
        lastPriceTimestamp: 10,
      ).withExchange(StockExchange.euronextParis);

      expect(form.symbol, 'RELIANCE');
      expect(form.quoteSymbol, 'RELIANCE.PA');
      expect(form.currency, 'EUR');
      expect(form.lastPrice, isNull);
      expect(form.lastPriceTimestamp, isNull);
    });

    test('other mode keeps the full ticker, including unlisted exchanges', () {
      final AssetFormState form = const AssetFormState(
        symbol: '0700',
        exchange: StockExchange.hongKong,
      ).withExchange(StockExchange.other);

      expect(form.symbol, '0700.HK');
      expect(form.quoteSymbol, '0700.HK');
      expect(form.withSymbol(' vod.l ').quoteSymbol, 'VOD.L');
      expect(form.withSymbol(' vod.l ').exchange, StockExchange.other);
      expect(
        form.withSymbol('VOD.L').withExchange(StockExchange.bse).quoteSymbol,
        'VOD.BO',
      );
    });

    test('existing listings round-trip without a storage migration', () {
      for (final String symbol in <String>[
        'AAPL',
        '0700.HK',
        'RELIANCE.BO',
        'AIR.PA',
        'VOD.L',
        '000001.SZ',
      ]) {
        final AssetEntity entity = AssetEntity(
          portfolioId: 1,
          type: AssetType.stock,
          name: symbol,
          currency: 'USD',
          symbol: symbol,
          createdAt: 1,
          updatedAt: 2,
        );
        final AssetFormState form = AssetFormState.fromEntity(entity);

        expect(form.exchange, StockExchange.fromSymbol(symbol));
        expect(form.toEntity().symbol, symbol);
        expect(form.currency, entity.currency);
      }
    });

    test('exchange selection does not qualify cryptocurrency symbols', () {
      final AssetFormState form = const AssetFormState(
        type: AssetType.crypto,
        symbol: ' btc-usd ',
        exchange: StockExchange.hongKong,
      );

      expect(form.usesStockExchange, isFalse);
      expect(form.quoteSymbol, 'BTC-USD');
      expect(form.toEntity().symbol, 'BTC-USD');
    });

    test('blank local tickers remain invalid after selecting an exchange', () {
      final AssetFormState form = const AssetFormState(
        name: 'Holding',
        quantity: '1',
      ).withExchange(StockExchange.bse);

      expect(form.quoteSymbol, isEmpty);
      expect(form.validate(), 'Enter a ticker symbol');
      expect(form.toEntity().symbol, isNull);
    });
  });

  group('AssetFormState.validate', () {
    test(
      'requires a name for non-market assets and a currency for all assets',
      () {
        for (final AssetType type in AssetType.values) {
          final AssetFormState unnamed = AssetFormState(
            type: type,
            name: '  ',
            symbol: 'AAPL',
            quantity: '2',
            pricePerUnit: '10',
            manualValue: '100',
          );
          expect(
            unnamed.validate(),
            type.isMarketLinked ? isNull : 'Give this asset a name',
            reason: type.name,
          );
        }
        expect(
          const AssetFormState(
            type: AssetType.cash,
            name: 'Wallet',
            currency: ' ',
          ).validate(),
          'Choose a currency',
        );
        expect(
          const AssetFormState(
            symbol: 'AAPL',
            quantity: '1',
            currency: ' ',
          ).validate(),
          'Choose a currency',
        );
      },
    );

    test('market assets need a valid symbol and a positive quantity', () {
      const AssetFormState base = AssetFormState(
        name: 'Apple',
        type: AssetType.stock,
      );
      expect(base.validate(), 'Enter a ticker symbol');
      expect(
        base.copyWith(symbol: 'APPLE INC', quantity: '1').validate(),
        'Enter a valid ticker symbol',
      );
      expect(
        base.copyWith(symbol: 'AAPL..BO', quantity: '1').validate(),
        'Enter a valid ticker symbol',
      );
      expect(base.copyWith(symbol: 'AAPL').validate(), 'Enter a quantity');
      expect(
        base.copyWith(symbol: 'AAPL', quantity: '0').validate(),
        'Enter a quantity',
      );
      expect(
        base.copyWith(symbol: 'AAPL', quantity: '-2').validate(),
        'Enter a quantity',
      );
      expect(
        base.copyWith(symbol: 'AAPL', quantity: '0.25').validate(),
        isNull,
      );
      expect(
        base.copyWith(symbol: '7203.T', quantity: '1.5').validate(),
        isNull,
      );
      expect(
        const AssetFormState(
          type: AssetType.crypto,
          symbol: 'BTC-USD',
          quantity: '0.125',
        ).validate(),
        isNull,
      );
    });

    test('sanitizes market search queries and validates ticker symbols', () {
      expect(
        sanitizeMarketQuery('Apple @#\$% Inc. & Co.'),
        'Apple  Inc. & Co.',
      );
      expect(sanitizeMarketQuery('S&P 500 / BTC-USD!'), 'S&P 500 / BTC-USD');
      expect(isValidTickerSymbol('AAPL'), isTrue);
      expect(isValidTickerSymbol('7203.T'), isTrue);
      expect(isValidTickerSymbol('0700.HK'), isTrue);
      expect(isValidTickerSymbol('BRK.B'), isTrue);
      expect(isValidTickerSymbol('BTC-USD', isCrypto: true), isTrue);
      expect(isValidTickerSymbol('1INCH', isCrypto: true), isTrue);
      expect(isValidTickerSymbol('Apple Inc'), isFalse);
      expect(isValidTickerSymbol('AAPL.'), isFalse);
      expect(isValidTickerSymbol('BTC.PA', isCrypto: true), isFalse);
    });

    test('quantity assets need a quantity and a unit price', () {
      const AssetFormState base = AssetFormState(
        name: 'Bars',
        type: AssetType.gold,
      );
      expect(base.validate(), 'Enter a quantity');
      expect(
        base.copyWith(quantity: '10').validate(),
        'Enter a price per unit',
      );
      expect(
        base.copyWith(quantity: '10', pricePerUnit: '65').validate(),
        isNull,
      );
    });

    test('flat assets accept any parsable value, including zero', () {
      const AssetFormState base = AssetFormState(
        name: 'Wallet',
        type: AssetType.cash,
      );
      expect(base.validate(), 'Enter a value');
      expect(base.copyWith(manualValue: '0').validate(), isNull);
      expect(base.copyWith(manualValue: '-5').validate(), isNull);
      expect(base.copyWith(manualValue: 'abc').validate(), 'Enter a value');
    });
  });

  group('AssetFormState.estimatedValue', () {
    test('market uses the fetched price, not the typed one', () {
      const AssetFormState state = AssetFormState(
        type: AssetType.stock,
        quantity: '3',
        pricePerUnit: '999',
        lastPrice: 10.0,
      );
      expect(state.estimatedValue, 30.0);
    });

    test('quantity multiplies the two typed numbers', () {
      const AssetFormState state = AssetFormState(
        type: AssetType.gold,
        quantity: '2.5',
        pricePerUnit: '40',
      );
      expect(state.estimatedValue, 100.0);
    });

    test('flat reads the manual value and tolerates junk', () {
      expect(
        const AssetFormState(
          type: AssetType.cash,
          manualValue: '12.5',
        ).estimatedValue,
        12.5,
      );
      expect(
        const AssetFormState(
          type: AssetType.cash,
          manualValue: 'x',
        ).estimatedValue,
        0.0,
      );
    });
  });

  group('AssetFormState.toEntity', () {
    test('trims text, upper-cases the ticker and nulls empty fields', () {
      final AssetEntity entity = const AssetFormState(
        id: 7,
        portfolioId: 3,
        type: AssetType.stock,
        name: '  Apple  ',
        currency: ' usd ',
        quantity: '2',
        symbol: ' aapl ',
        notes: '   ',
        lastPrice: 190.5,
      ).toEntity(now: 1000);

      expect(entity.id, 7);
      expect(entity.portfolioId, 3);
      expect(entity.name, 'Apple');
      expect(entity.currency, 'USD');
      expect(entity.symbol, 'AAPL');
      expect(entity.notes, isNull);
      expect(entity.quantity, 2.0);
      expect(entity.pricePerUnit, isNull);
      expect(entity.lastPrice, 190.5);
      expect(entity.createdAt, 1000);
      expect(entity.updatedAt, 1000);
    });

    test('falls back to ticker when fetched name is empty and overrides display with customName', () {
      final AssetEntity fallback = const AssetFormState(
        portfolioId: 1,
        type: AssetType.stock,
        symbol: ' aapl ',
        quantity: '5',
      ).toEntity(now: 10);
      expect(fallback.name, 'AAPL');
      expect(fallback.customName, isNull);
      expect(fallback.displayName, 'AAPL');

      final AssetEntity overridden = const AssetFormState(
        portfolioId: 1,
        type: AssetType.mutualFund,
        name: 'Vanguard S&P 500 ETF',
        customName: '  Retirement S&P 500  ',
        symbol: 'voo',
        quantity: '3',
      ).toEntity(now: 20);
      expect(overridden.name, 'Vanguard S&P 500 ETF');
      expect(overridden.customName, 'Retirement S&P 500');
      expect(overridden.displayName, 'Retirement S&P 500');

      final AssetFormState roundTrip = AssetFormState.fromEntity(overridden);
      expect(roundTrip.name, 'Vanguard S&P 500 ETF');
      expect(roundTrip.customName, 'Retirement S&P 500');
      expect(
        roundTrip.copyWith(customName: '   ').toEntity(now: 30).displayName,
        'Vanguard S&P 500 ETF',
      );
    });

    test('round-trips through fromEntity', () {
      final AssetEntity entity = AssetEntity(
        id: 4,
        portfolioId: 1,
        type: AssetType.gold,
        name: 'Coins',
        currency: 'INR',
        quantity: 12.5,
        pricePerUnit: 6000.0,
        notes: 'safe',
        createdAt: 1,
        updatedAt: 2,
      );
      final AssetFormState form = AssetFormState.fromEntity(entity);

      expect(form.loading, isFalse);
      expect(form.quantity, '12.5');
      expect(form.pricePerUnit, '6000');
      expect(form.notes, 'safe');

      final AssetEntity again = form.toEntity(now: 9);
      expect(again.quantity, 12.5);
      expect(again.pricePerUnit, 6000.0);
      expect(again.type, AssetType.gold);
    });
  });

  group('LiabilityFormState', () {
    test('validates name, currency and amount', () {
      expect(
        const LiabilityFormState().validate(),
        'Give this liability a name',
      );
      expect(
        const LiabilityFormState(name: 'Car', currency: '').validate(),
        'Choose a currency',
      );
      expect(
        const LiabilityFormState(name: 'Car').validate(),
        'Enter an amount',
      );
      expect(
        const LiabilityFormState(name: 'Car', amount: '0').validate(),
        isNull,
      );
    });

    test('converts to an entity with trimmed fields', () {
      final LiabilityEntity entity = const LiabilityFormState(
        portfolioId: 2,
        type: LiabilityType.mortgage,
        name: ' House ',
        currency: 'eur',
        amount: '250000',
        notes: ' fixed ',
      ).toEntity(now: 55);

      expect(entity.name, 'House');
      expect(entity.currency, 'EUR');
      expect(entity.amount, 250000.0);
      expect(entity.notes, 'fixed');
      expect(entity.createdAt, 55);
      expect(entity.value, 250000.0);
    });

    test('an unparsable amount becomes zero in the entity', () {
      expect(
        const LiabilityFormState(name: 'X', amount: 'nope').toEntity().amount,
        0.0,
      );
    });
  });

  group('stopping a schedule keeps the value it had reached', () {
    AssetFormState deposit(
      ScheduleType type, {
      required String amount,
      String startDate = '2023-06-15',
      String currency = 'INR',
    }) => AssetFormState(
      type: AssetType.bankDeposit,
      name: 'Deposit',
      currency: currency,
      manualValue: amount,
      schedule: HoldingSchedule(
        type: type,
        startDate: startDate,
        annualRatePercent: type == ScheduleType.fixedDeposit ? 7.25 : 6.7,
        durationValue: type == ScheduleType.fixedDeposit ? 24 : 36,
      ),
      loading: false,
    );

    test('a Fixed Deposit keeps its interest, also after maturity', () {
      final AssetFormState form = deposit(
        ScheduleType.fixedDeposit,
        amount: '500000',
      );
      final AssetFormState halfway = form.stopSchedule(
        asOf: DateTime.utc(2024, 6, 15),
      );
      expect(halfway.schedule, isNull);
      expect(halfway.manualValue, '537247.51');
      expect(halfway.estimatedValue, 537247.51);
      expect(halfway.validate(), isNull);
      expect(
        form.stopSchedule(asOf: DateTime.utc(2030)).manualValue,
        '577269.77',
      );
      // Yen have no smaller unit.
      expect(
        deposit(
          ScheduleType.fixedDeposit,
          amount: '500000',
          currency: 'JPY',
        ).stopSchedule(asOf: DateTime.utc(2024, 6, 15)).manualValue,
        '537248',
      );
    });

    test('a Recurring Deposit keeps every installment, not just one', () {
      final AssetFormState form = deposit(
        ScheduleType.recurringDeposit,
        amount: '10000',
        startDate: '2025-10-01',
      );
      final AssetFormState stopped = form.stopSchedule(
        asOf: DateTime.utc(2026, 12, 1),
      );
      expect(stopped.schedule, isNull);
      expect(stopped.manualValue, '155972.71');
      // Nothing had been paid in before the first due date.
      expect(
        form.stopSchedule(asOf: DateTime.utc(2025, 9, 30)).manualValue,
        '0',
      );
    });

    AssetFormState sip({
      required String quantity,
      double? lastPrice = 280,
      List<SipLot> lots = const <SipLot>[
        SipLot(
          date: '2026-04-06',
          investedAmount: 10000,
          executionPrice: 200,
          units: 50,
          priceDate: '2026-04-06',
        ),
        SipLot(
          date: '2026-05-06',
          investedAmount: 10000,
          executionPrice: 260,
          units: 38.46153846153846,
          priceDate: '2026-05-06',
        ),
      ],
    }) => AssetFormState(
      type: AssetType.mutualFund,
      symbol: 'NIFTYBEES',
      exchange: StockExchange.nse,
      currency: 'INR',
      quantity: quantity,
      lastPrice: lastPrice,
      schedule: HoldingSchedule(
        type: ScheduleType.sip,
        startDate: '2026-04-06',
        contributionAmount: 10000,
        sipLots: lots,
      ),
      loading: false,
    );
    final DateTime lateMay = DateTime.utc(2026, 5, 20);

    test('a SIP keeps the units it bought on top of the existing ones', () {
      final AssetFormState stopped = sip(quantity: '100')
          .stopSchedule(asOf: lateMay);
      expect(stopped.schedule, isNull);
      expect(stopped.quantity, '188.4615');

      // A SIP that started from nothing can still be saved afterwards.
      final AssetFormState fromZero = sip(quantity: '')
          .stopSchedule(asOf: lateMay);
      expect(fromZero.quantity, '88.4615');
      expect(fromZero.validate(), isNull);
    });

    test('what was entered stays when nothing can be calculated', () {
      // Never priced, so what the installments bought is unknown.
      expect(
        sip(
          quantity: '120.123456',
          lastPrice: null,
          lots: const <SipLot>[],
        ).stopSchedule(asOf: lateMay).quantity,
        '120.123456',
      );
      // Recorded installments bought known units, with or without a quote.
      expect(
        sip(
          quantity: '100',
          lastPrice: null,
        ).stopSchedule(asOf: lateMay).quantity,
        '188.4615',
      );
      // Not started yet, so there is nothing to add or round.
      expect(
        sip(quantity: '120.123456')
            .stopSchedule(asOf: DateTime.utc(2026, 4, 5))
            .quantity,
        '120.123456',
      );
      for (final String unfinished in <String>['', '.']) {
        final AssetFormState stopped = deposit(
          ScheduleType.recurringDeposit,
          amount: unfinished,
        ).stopSchedule(asOf: lateMay);
        expect(stopped.schedule, isNull);
        expect(stopped.manualValue, unfinished);
      }
      final AssetFormState tooLong = deposit(
        ScheduleType.fixedDeposit,
        amount: '500000.5',
      );
      expect(
        tooLong
            .copyWith(schedule: tooLong.schedule!.copyWith(durationValue: 1201))
            .stopSchedule(asOf: lateMay)
            .manualValue,
        '500000.5',
      );
    });

    test('a loan keeps the balance its EMIs have reached', () {
      LiabilityFormState loan({double emi = 34500}) => LiabilityFormState(
        type: LiabilityType.mortgage,
        name: 'Home loan',
        currency: 'INR',
        amount: '3200000',
        schedule: HoldingSchedule(
          type: ScheduleType.loanEmi,
          startDate: '2026-06-05',
          emiAmount: emi,
          durationValue: 144,
        ),
        loading: false,
      );
      final LiabilityFormState stopped = loan().stopSchedule(
        asOf: DateTime.utc(2026, 12, 9),
      );
      expect(stopped.schedule, isNull);
      expect(stopped.amount, '3118399.57');
      expect(stopped.estimatedValue, 3118399.57);

      final LiabilityFormState paidOff = loan().stopSchedule(
        asOf: DateTime.utc(2039),
      );
      expect(paidOff.amount, '0');
      expect(paidOff.validate(), isNull);

      // An EMI that never repays the loan has no balance to keep.
      final LiabilityFormState impossible = loan(emi: 100)
          .stopSchedule(asOf: DateTime.utc(2026, 12, 9));
      expect(impossible.schedule, isNull);
      expect(impossible.amount, '3200000');
    });
  });

  group('text field helpers', () {
    test('filterDecimal keeps digits and a single dot', () {
      expect(filterDecimal('12a.3b4'), '12.34');
      expect(filterDecimal('1.2.3'), '1.23');
      expect(filterDecimal('-5'), '5');
      expect(filterDecimal('.'), '.');
      expect(filterDecimal(''), '');
    });

    test('formatInput drops a trailing .0', () {
      expect(formatInput(12.0), '12');
      expect(formatInput(12.5), '12.5');
      expect(formatInput(0.0), '0');
      expect(formatInput(-3.0), '-3');
    });
  });
}
