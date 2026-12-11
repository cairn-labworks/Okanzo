import '../local/dao/liability_dao.dart';
import '../local/entity/liability_entity.dart';

class LiabilityRepository {
  const LiabilityRepository(
    this._dao, {
    Future<void> Function(int portfolioId)? onPortfolioChanged,
  }) : _onPortfolioChanged = onPortfolioChanged;

  final LiabilityDao _dao;
  final Future<void> Function(int portfolioId)? _onPortfolioChanged;

  Future<void> _notifyPortfolioChanged(int portfolioId) async {
    final Future<void> Function(int portfolioId)? callback =
        _onPortfolioChanged;
    if (callback == null) return;
    try {
      await callback(portfolioId);
    } on Object {
      // Snapshot recording must never interrupt holding writes.
    }
  }

  Stream<List<LiabilityEntity>> observeForPortfolio(int portfolioId) =>
      _dao.observeForPortfolio(portfolioId);

  Future<List<LiabilityEntity>> getForPortfolio(int portfolioId) =>
      _dao.getForPortfolio(portfolioId);

  Stream<LiabilityEntity?> observeById(int id) => _dao.observeById(id);

  Future<LiabilityEntity?> getById(int id) => _dao.getById(id);

  Future<int> save(LiabilityEntity liability) async {
    final LiabilityEntity stamped = liability.copyWith(
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    final int id;
    if (liability.id == 0) {
      final int position =
          await _dao.maxPosition(liability.portfolioId, liability.type) + 1;
      id = await _dao.insert(stamped.copyWith(position: position));
    } else {
      await _dao.update(stamped);
      id = liability.id;
    }
    await _notifyPortfolioChanged(liability.portfolioId);
    return id;
  }

  Future<void> delete(int id) async {
    final LiabilityEntity? existing = await _dao.getById(id);
    await _dao.deleteById(id);
    if (existing != null) {
      await _notifyPortfolioChanged(existing.portfolioId);
    }
  }

  /// Persists a new custom order for a set of liabilities (typically one type).
  Future<void> updateOrder(List<int> orderedIds) =>
      _dao.updatePositions(orderedIds);
}
