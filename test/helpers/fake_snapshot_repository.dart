import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:okanzo/data/local/entity/portfolio_snapshot_entity.dart';
import 'package:okanzo/data/repository/portfolio_snapshot_repository.dart';

/// Lightweight in-memory snapshot repository for widget and ViewModel tests.
class FakeSnapshotRepository extends Fake
    implements PortfolioSnapshotRepository {
  FakeSnapshotRepository([Map<int, List<PortfolioSnapshotEntity>>? initial])
    : _byPortfolio = <int, List<PortfolioSnapshotEntity>>{
        if (initial != null)
          for (final MapEntry<int, List<PortfolioSnapshotEntity>> entry
              in initial.entries)
            entry.key: List<PortfolioSnapshotEntity>.of(entry.value),
      };

  final Map<int, List<PortfolioSnapshotEntity>> _byPortfolio;
  final StreamController<int?> _changes = StreamController<int?>.broadcast();

  int recordForPortfolioCalls = 0;
  int recordAllPortfoliosCalls = 0;
  int deleteAllCalls = 0;

  void setSnapshots(int portfolioId, List<PortfolioSnapshotEntity> snapshots) {
    _byPortfolio[portfolioId] = List<PortfolioSnapshotEntity>.of(snapshots);
    if (!_changes.isClosed) _changes.add(portfolioId);
  }

  bool get _hasAny => _byPortfolio.values.any(
    (List<PortfolioSnapshotEntity> list) => list.isNotEmpty,
  );

  List<PortfolioSnapshotEntity> _sorted(int portfolioId) {
    final List<PortfolioSnapshotEntity> list = List<PortfolioSnapshotEntity>.of(
      _byPortfolio[portfolioId] ?? const <PortfolioSnapshotEntity>[],
    );
    list.sort(
      (PortfolioSnapshotEntity a, PortfolioSnapshotEntity b) =>
          a.snapshotDate.compareTo(b.snapshotDate),
    );
    return List<PortfolioSnapshotEntity>.unmodifiable(list);
  }

  @override
  Stream<List<PortfolioSnapshotEntity>> observeForPortfolio(
    int portfolioId,
  ) async* {
    yield _sorted(portfolioId);
    await for (final int? changed in _changes.stream) {
      if (changed == null || changed == portfolioId) {
        yield _sorted(portfolioId);
      }
    }
  }

  @override
  Future<List<PortfolioSnapshotEntity>> getForPortfolio(
    int portfolioId,
  ) async => _sorted(portfolioId);

  @override
  Stream<bool> observeHasAny() async* {
    yield _hasAny;
    await for (final int? _ in _changes.stream) {
      yield _hasAny;
    }
  }

  @override
  Future<bool> hasAny() async => _hasAny;

  @override
  Future<int> deleteAll() async {
    deleteAllCalls++;
    final int count = _byPortfolio.values.fold<int>(
      0,
      (int sum, List<PortfolioSnapshotEntity> list) => sum + list.length,
    );
    _byPortfolio.clear();
    if (!_changes.isClosed) _changes.add(null);
    return count;
  }

  @override
  Future<void> recordForPortfolio(int portfolioId) async {
    recordForPortfolioCalls++;
  }

  @override
  Future<void> recordAllPortfolios() async {
    recordAllPortfoliosCalls++;
  }

  Future<void> dispose() => _changes.close();
}
