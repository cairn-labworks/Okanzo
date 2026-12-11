import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:okanzo/data/local/app_database.dart';
import 'package:okanzo/data/local/dao/fx_rate_dao.dart';
import 'package:okanzo/data/local/entity/fx_rate_entity.dart';
import 'package:okanzo/data/remote/fx/fx_api.dart';
import 'package:okanzo/data/repository/currency_converter.dart';
import 'package:okanzo/data/repository/fx_repository.dart';
import 'package:okanzo/util/result.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'helpers/fx_test_helpers.dart';

class _BatchRecordingDb extends Fake implements Database {
  int directInsertCalls = 0;
  int batchCommitCalls = 0;
  bool? lastNoResult;
  final List<Map<String, Object?>> insertedRows = <Map<String, Object?>>[];

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => action(_BatchRecordingTxn(this));
}

class _BatchRecordingTxn extends Fake implements Transaction {
  _BatchRecordingTxn(this._db);

  final _BatchRecordingDb _db;

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    _db.directInsertCalls++;
    return 1;
  }

  @override
  Batch batch() => _BatchRecordingBatch(_db);
}

class _BatchRecordingBatch extends Fake implements Batch {
  _BatchRecordingBatch(this._db);

  final _BatchRecordingDb _db;
  final List<Map<String, Object?>> _queued = <Map<String, Object?>>[];

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _queued.add(values);
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    _db.batchCommitCalls++;
    _db.lastNoResult = noResult;
    _db.insertedRows.addAll(_queued);
    return const <Object?>[];
  }
}

class _CountingObserveFxRateDao extends FakeFxRateDao {
  _CountingObserveFxRateDao(super.rates, {required int timestamp})
    : _timestamp = timestamp;

  final int _timestamp;
  final StreamController<List<FxRateEntity>> controller =
      StreamController<List<FxRateEntity>>.broadcast();
  int observeAllCalls = 0;
  int latestTimestampCalls = 0;

  @override
  Stream<List<FxRateEntity>> observeAll() {
    observeAllCalls++;
    return (() async* {
      yield <FxRateEntity>[
        FxRateEntity(currency: 'EUR', unitsPerUsd: 0.5, timestamp: _timestamp),
      ];
      yield* controller.stream;
    })();
  }

  @override
  Future<int?> latestTimestamp() async {
    latestTimestampCalls++;
    return _timestamp;
  }

  Future<void> dispose() => controller.close();
}

class _DelayedObserveFxRateDao extends FakeFxRateDao {
  _DelayedObserveFxRateDao(super.rates);

  final Completer<List<FxRateEntity>> initialLoad =
      Completer<List<FxRateEntity>>();
  Completer<void>? upsertGate;
  Completer<List<FxRateEntity>>? getAllGate;
  Completer<int?>? latestTimestampGate;
  bool failNextUpsert = false;

  @override
  Stream<List<FxRateEntity>> observeAll() async* {
    yield await initialLoad.future;
  }

  @override
  Future<List<FxRateEntity>> getAll() async {
    if (getAllGate != null) return getAllGate!.future;
    return super.getAll();
  }

  @override
  Future<int?> latestTimestamp() async {
    if (latestTimestampGate != null) return latestTimestampGate!.future;
    return super.latestTimestamp();
  }

  @override
  Future<void> upsertAll(List<FxRateEntity> rates) async {
    if (upsertGate != null) await upsertGate!.future;
    if (failNextUpsert) {
      failNextUpsert = false;
      throw StateError('Disk write failed');
    }
    await super.upsertAll(rates);
  }
}

void main() {
  test('converts from cached rates without a network request', () async {
    final FxRepository repository = fxRepositoryForTest(
      client: MockClient((_) async => throw StateError('Unexpected request')),
    );

    expect((await repository.convertAmount(100, 'USD', 'EUR')).value, 50);
    expect((await repository.convertAmount(50, 'EUR', 'GBP')).value, 75);
    expect((await repository.convertAmount(75, 'GBP', 'USD')).value, 100);
  });

  test('same currency needs neither cached rates nor network', () async {
    final FxRepository repository = fxRepositoryForTest(
      rates: const <String, double>{},
      client: MockClient((_) async => throw StateError('Unexpected request')),
    );

    expect((await repository.convertAmount(100, 'EUR', 'EUR')).value, 100);
  });

  test(
    'fetches missing rates and caches them for subsequent conversions',
    () async {
      int requests = 0;
      final FxRepository repository = fxRepositoryForTest(
        rates: const <String, double>{},
        client: MockClient((http.Request request) async {
          requests++;
          expect(request.url.path, '/v6/latest/USD');
          return http.Response(
            jsonEncode(<String, Object>{
              'result': 'success',
              'rates': <String, double>{'EUR': 0.5, 'GBP': 0.75},
            }),
            200,
          );
        }),
      );

      expect((await repository.convertAmount(100, 'USD', 'EUR')).value, 50);
      expect((await repository.convertAmount(50, 'EUR', 'GBP')).value, 75);
      expect(requests, 1);
      expect((await repository.currentConverter()).canConvert('GBP'), isTrue);
    },
  );

  test('missing rates plus a failed fetch never return a 1:1 price', () async {
    final result = await fxRepositoryForTest(rates: const <String, double>{})
        .convertAmount(100, 'USD', 'EUR');

    expect(result.isFailure, isTrue);
    expect(result.errorMessage, contains('503'));
  });

  for (final double rate in <double>[0, -1, double.nan, double.infinity]) {
    test('rejects unusable cached FX rate $rate', () async {
      final result = await fxRepositoryForTest(
        rates: <String, double>{'EUR': rate},
      ).convertAmount(100, 'USD', 'EUR');

      expect(result.isFailure, isTrue);
    });
  }

  test(
    'a successful response must contain both conversion currencies',
    () async {
      final result = await fxRepositoryForTest(
        rates: const <String, double>{},
        client: MockClient(
          (_) async =>
              http.Response('{"result":"success","rates":{"GBP":0.75}}', 200),
        ),
      ).convertAmount(100, 'USD', 'EUR');

      expect(result.isFailure, isTrue);
      expect(result.errorMessage, 'Exchange rates unavailable for USD/EUR');
    },
  );

  test(
    'caches CurrencyConverter in memory across repeated conversions',
    () async {
      final FakeFxRateDao dao = FakeFxRateDao(const <String, double>{
        'EUR': 0.5,
        'GBP': 0.75,
      });
      final FxRepository repository = FxRepository(
        dao,
        FxApi(client: MockClient((_) async => throw StateError('No network'))),
      );

      expect((await repository.convertAmount(100, 'USD', 'EUR')).value, 50);
      expect((await repository.convertAmount(50, 'EUR', 'GBP')).value, 75);
      expect((await repository.convertAmount(75, 'GBP', 'USD')).value, 100);
      expect(dao.getAllCalls, 1);
    },
  );

  test(
    'deduplicates concurrent refreshRates and ensureFreshRates calls',
    () async {
      int requests = 0;
      final Completer<http.Response> gate = Completer<http.Response>();
      final FakeFxRateDao dao = FakeFxRateDao(const <String, double>{});
      final FxRepository repository = FxRepository(
        dao,
        FxApi(
          client: MockClient((_) {
            requests++;
            return gate.future;
          }),
        ),
      );

      final Future<Result<void>> first = repository.ensureFreshRates();
      final Future<Result<void>> second = repository.ensureFreshRates();
      final Future<Result<void>> third = repository.refreshRates();

      gate.complete(
        http.Response(
          '{"result":"success","rates":{"EUR":0.5,"GBP":0.75}}',
          200,
        ),
      );
      final List<Result<void>> results = await Future.wait(
        <Future<Result<void>>>[first, second, third],
      );

      expect(results.every((Result<void> r) => r.isSuccess), isTrue);
      expect(requests, 1);
      expect(dao.upsertCalls, 1);
    },
  );

  test(
    'FxRateDao.upsertAll batches all rate inserts into a single Batch.commit',
    () async {
      final _BatchRecordingDb db = _BatchRecordingDb();
      final FxRateDao dao = FxRateDao(AppDatabase(db));
      final List<FxRateEntity> rates = <FxRateEntity>[
        for (int i = 0; i < 50; i++)
          FxRateEntity(currency: 'C$i', unitsPerUsd: 1.0 + i, timestamp: 100),
      ];

      await dao.upsertAll(rates);

      expect(db.directInsertCalls, 0);
      expect(db.batchCommitCalls, 1);
      expect(db.lastNoResult, isTrue);
      expect(db.insertedRows, hasLength(50));

      // Empty batch does not start a transaction at all.
      await dao.upsertAll(const <FxRateEntity>[]);
      expect(db.batchCommitCalls, 1);
    },
  );

  test('FxRepository.converter shares one DAO subscription and caches latestTimestamp', () async {
    final int freshNow = DateTime.now().millisecondsSinceEpoch;
    final _CountingObserveFxRateDao dao = _CountingObserveFxRateDao(
      const <String, double>{'EUR': 0.5},
      timestamp: freshNow,
    );
    addTearDown(dao.dispose);
    final FxRepository repository = FxRepository(
      dao,
      FxApi(client: MockClient((_) async => throw StateError('No network'))),
    );

    final List<CurrencyConverter> firstEvents = <CurrencyConverter>[];
    final List<CurrencyConverter> secondEvents = <CurrencyConverter>[];
    final StreamSubscription<CurrencyConverter> sub1 = repository.converter
        .listen(firstEvents.add);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final StreamSubscription<CurrencyConverter> sub2 = repository.converter
        .listen(secondEvents.add);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(dao.observeAllCalls, 1);
    expect(firstEvents, hasLength(1));
    expect(secondEvents, hasLength(1));
    expect(secondEvents.first.convert(100, 'USD', 'EUR'), 50);

    // ensureFreshRates uses the cached timestamp without querying the DB.
    final Result<void> fresh = await repository.ensureFreshRates();
    expect(fresh.isSuccess, isTrue);
    expect(dao.latestTimestampCalls, 0);

    await sub1.cancel();
    await sub2.cancel();
  });

  test('FxRepository.convertAmount awaits an in-flight refresh and avoids retrying an immediate failure', () async {
    int requests = 0;
    final Completer<http.Response> gate = Completer<http.Response>();
    final FakeFxRateDao dao = FakeFxRateDao(const <String, double>{'EUR': 0.5});
    final FxRepository repository = FxRepository(
      dao,
      FxApi(
        client: MockClient((_) {
          requests++;
          return gate.future;
        }),
      ),
    );

    final Future<Result<void>> refreshFuture = repository.refreshRates();
    final Future<Result<double>> convertFuture = repository.convertAmount(
      100,
      'USD',
      'EUR',
    );
    gate.complete(
      http.Response('{"result":"success","rates":{"EUR":0.8}}', 200),
    );
    await refreshFuture;
    final Result<double> converted = await convertFuture;

    expect(converted.isSuccess, isTrue);
    expect(converted.value, 80);
    expect(requests, 1);

    // Failed in-flight refresh short-circuits missing-rate conversion without a second request.
    int failedRequests = 0;
    final Completer<http.Response> failGate = Completer<http.Response>();
    final FxRepository failingRepo = FxRepository(
      FakeFxRateDao(const <String, double>{}),
      FxApi(
        client: MockClient((_) {
          failedRequests++;
          return failGate.future;
        }),
      ),
    );
    final Future<Result<void>> failRefresh = failingRepo.refreshRates();
    final Future<Result<double>> failConvert = failingRepo.convertAmount(
      100,
      'USD',
      'EUR',
    );
    failGate.complete(http.Response('Offline', 503));
    await failRefresh;
    final Result<double> failed = await failConvert;
    expect(failed.isFailure, isTrue);
    expect(failedRequests, 1);
  });

  test('FxRepository.converter delivers fresh refreshRates even when initial DAO read completes late with stale rows', () async {
    final _DelayedObserveFxRateDao dao = _DelayedObserveFxRateDao(
      const <String, double>{'EUR': 0.5},
    );
    final FxRepository repository = FxRepository(
      dao,
      FxApi(
        client: MockClient(
          (_) async =>
              http.Response('{"result":"success","rates":{"EUR":0.9}}', 200),
        ),
      ),
    );

    // Seed cache via currentConverter() before attaching a stream listener.
    expect(
      (await repository.currentConverter()).convert(100, 'USD', 'EUR'),
      50,
    );

    final List<double> seen = <double>[];
    final StreamSubscription<CurrencyConverter> sub = repository.converter
        .listen(
          (CurrencyConverter c) => seen.add(c.convert(100, 'USD', 'EUR')),
        );

    // Refresh completes while the initial DAO query is still pending.
    expect((await repository.refreshRates()).isSuccess, isTrue);
    await Future<void>.delayed(Duration.zero);

    // Late stale initial DAO read arrives AFTER refreshRates() committed 0.9.
    dao.initialLoad.complete(const <FxRateEntity>[
      FxRateEntity(currency: 'EUR', unitsPerUsd: 0.5, timestamp: 1),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(seen.last, 90);
    expect(
      (await repository.currentConverter()).convert(100, 'USD', 'EUR'),
      90,
    );
    await sub.cancel();
  });

  test('FxRepository.converter delivers rates to new subscribers during unchanged-rate refresh and after failed upsertAll', () async {
    final _DelayedObserveFxRateDao dao = _DelayedObserveFxRateDao(
      const <String, double>{'EUR': 0.5},
    );
    final Completer<void> upsertGate = Completer<void>();
    dao.upsertGate = upsertGate;
    final FxRepository repository = FxRepository(
      dao,
      FxApi(
        client: MockClient(
          (_) async =>
              http.Response('{"result":"success","rates":{"EUR":0.5}}', 200),
        ),
      ),
    );

    final List<double> first = <double>[];
    final StreamSubscription<CurrencyConverter> sub1 = repository.converter
        .listen(
          (CurrencyConverter c) => first.add(c.convert(100, 'USD', 'EUR')),
        );
    dao.initialLoad.complete(const <FxRateEntity>[
      FxRateEntity(currency: 'EUR', unitsPerUsd: 0.5, timestamp: 1),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(first, <double>[50]);

    // Start an unchanged-rate refresh and subscribe a second listener mid-upsert.
    final Future<Result<void>> refresh = repository.refreshRates();
    await Future<void>.delayed(Duration.zero);

    final List<double> second = <double>[];
    final StreamSubscription<CurrencyConverter> sub2 = repository.converter
        .listen(
          (CurrencyConverter c) => second.add(c.convert(100, 'USD', 'EUR')),
        );
    upsertGate.complete();
    expect((await refresh).isSuccess, isTrue);
    await Future<void>.delayed(Duration.zero);

    expect(second, <double>[50]);
    await sub1.cancel();
    await sub2.cancel();

    // Failed upsertAll preserves cached rates and does not stall later subscribers.
    dao.upsertGate = null;
    dao.failNextUpsert = true;
    expect((await repository.refreshRates()).isFailure, isTrue);
    final List<double> third = <double>[];
    final StreamSubscription<CurrencyConverter> sub3 = repository.converter
        .listen(
          (CurrencyConverter c) => third.add(c.convert(100, 'USD', 'EUR')),
        );
    await Future<void>.delayed(Duration.zero);
    expect(third, <double>[50]);
    await sub3.cancel();
  });

  test('currentConverter and latestTimestamp do not overwrite fresher refreshRates cache with stale in-flight reads', () async {
    final _DelayedObserveFxRateDao dao = _DelayedObserveFxRateDao(
      const <String, double>{'EUR': 0.5},
    );
    final Completer<List<FxRateEntity>> getAllGate =
        Completer<List<FxRateEntity>>();
    final Completer<int?> tsGate = Completer<int?>();
    dao.getAllGate = getAllGate;
    dao.latestTimestampGate = tsGate;

    final FxRepository repository = FxRepository(
      dao,
      FxApi(
        client: MockClient(
          (_) async =>
              http.Response('{"result":"success","rates":{"EUR":0.9}}', 200),
        ),
      ),
    );

    final Future<CurrencyConverter> staleConverterFuture = repository
        .currentConverter();
    final Future<int?> staleTsFuture = repository.latestTimestamp();

    // Concurrent refresh commits newer rate (0.9) and fresh timestamp.
    expect((await repository.refreshRates()).isSuccess, isTrue);
    final int? freshTs = await repository.latestTimestamp();
    expect(freshTs, greaterThan(1000));

    // Now the older DAO reads complete with stale data.
    getAllGate.complete(const <FxRateEntity>[
      FxRateEntity(currency: 'EUR', unitsPerUsd: 0.5, timestamp: 1),
    ]);
    tsGate.complete(1);

    expect((await staleConverterFuture).convert(100, 'USD', 'EUR'), 90);
    expect(await staleTsFuture, freshTs);
    expect(
      (await repository.currentConverter()).convert(100, 'USD', 'EUR'),
      90,
    );
    expect(await repository.latestTimestamp(), freshTs);
  });

  test('convertAmount does not fire a second refreshRates call when awaited refresh succeeded without target currency', () async {
    int requests = 0;
    final Completer<http.Response> gate = Completer<http.Response>();
    final FxRepository repository = FxRepository(
      FakeFxRateDao(const <String, double>{}),
      FxApi(
        client: MockClient((_) {
          requests++;
          return gate.future;
        }),
      ),
    );

    final Future<Result<void>> refreshFuture = repository.refreshRates();
    final Future<Result<double>> convertFuture = repository.convertAmount(
      100,
      'USD',
      'XYZ',
    );
    gate.complete(
      http.Response('{"result":"success","rates":{"EUR":0.5}}', 200),
    );
    expect((await refreshFuture).isSuccess, isTrue);
    final Result<double> result = await convertFuture;

    expect(result.isFailure, isTrue);
    expect(result.errorMessage, 'Exchange rates unavailable for USD/XYZ');
    expect(requests, 1);
  });
}
