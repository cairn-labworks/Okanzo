import '../../data/local/entity/liability_entity.dart';
import '../../domain/model/holding_schedule.dart';
import '../../domain/model/liability_type.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart'
    show
        formatInput,
        formatRoundedInput,
        losesInputPrecision,
        numberPrecisionError;

/// Editable state of the liability form (pure data + validation).
class LiabilityFormState {
  const LiabilityFormState({
    this.id = 0,
    this.position = 0,
    this.portfolioId = 0,
    this.type = LiabilityType.loan,
    this.name = '',
    this.currency = 'USD',
    this.amount = '',
    this.schedule,
    this.notes = '',
    this.loading = true,
    this.isSaving = false,
  });

  final int id;
  final int position;
  final int portfolioId;
  final LiabilityType type;
  final String name;
  final String currency;
  final String amount;
  final HoldingSchedule? schedule;
  final String notes;
  final bool loading;
  final bool isSaving;

  bool get isEditing => id != 0;

  bool get supportsSchedule => HoldingSchedule.supportsLiabilityType(type);

  bool get hasPrecisionLoss => losesInputPrecision(amount);

  ScheduleValuation? evaluateSchedule({DateTime? asOf}) {
    final HoldingSchedule? active = schedule;
    if (active == null || !supportsSchedule) return null;
    if (active.type != ScheduleType.loanEmi) return null;
    return ScheduleCalculator.evaluateLoanEmi(
      principal: double.tryParse(amount) ?? 0.0,
      schedule: active,
      asOf: asOf,
    );
  }

  /// Detaches the schedule while keeping the balance it has reached by [asOf],
  /// so money already repaid is not owed again. When nothing can be calculated
  /// the amount stays as it was entered.
  LiabilityFormState stopSchedule({DateTime? asOf}) {
    final ScheduleValuation? reached = evaluateSchedule(asOf: asOf);
    final LiabilityFormState detached = copyWith(clearSchedule: true);
    if (reached == null || reached.hasError) return detached;
    return detached.copyWith(
      amount: formatRoundedInput(
        reached.currentValue,
        CurrencyUtil.fractionDigits(currency),
      ),
    );
  }

  double get estimatedValue {
    final ScheduleValuation? evaluated = evaluateSchedule();
    if (evaluated != null && !evaluated.hasError) {
      return evaluated.currentValue;
    }
    return double.tryParse(amount) ?? 0.0;
  }

  /// Returns the first validation error, or null when the form can be saved.
  String? validate() {
    if (name.trim().isEmpty) return 'Give this liability a name';
    if (currency.trim().isEmpty) return 'Choose a currency';
    if (hasPrecisionLoss) return numberPrecisionError;
    final double? parsed = double.tryParse(amount);
    if (parsed == null || !parsed.isFinite) return 'Enter an amount';
    if (supportsSchedule && schedule != null) {
      if (parsed <= 0) return 'Enter a positive principal amount';
      final ScheduleValuation? evaluated = evaluateSchedule();
      if (evaluated != null && evaluated.hasError) {
        return evaluated.errorMessage;
      }
    }
    return null;
  }

  /// Mirrors the Android editor: both timestamps are stamped with the current
  /// time, and the repository re-stamps [updatedAt] when saving.
  LiabilityEntity toEntity({int? now}) {
    final int timestamp = now ?? DateTime.now().millisecondsSinceEpoch;
    return LiabilityEntity(
      id: id,
      position: position,
      portfolioId: portfolioId,
      type: type,
      name: name.trim(),
      currency: currency.trim().toUpperCase(),
      amount: double.tryParse(amount) ?? 0.0,
      schedule: supportsSchedule ? schedule : null,
      notes: notes.trim().isEmpty ? null : notes.trim(),
      createdAt: timestamp,
      updatedAt: timestamp,
    );
  }

  static LiabilityFormState fromEntity(LiabilityEntity liability) =>
      LiabilityFormState(
        id: liability.id,
        position: liability.position,
        portfolioId: liability.portfolioId,
        type: liability.type,
        name: liability.name,
        currency: liability.currency,
        amount: formatInput(liability.amount),
        schedule: liability.schedule,
        notes: liability.notes ?? '',
        loading: false,
      );

  LiabilityFormState copyWith({
    int? id,
    int? portfolioId,
    LiabilityType? type,
    String? name,
    String? currency,
    String? amount,
    HoldingSchedule? schedule,
    bool clearSchedule = false,
    String? notes,
    bool? loading,
    bool? isSaving,
  }) {
    return LiabilityFormState(
      id: id ?? this.id,
      position: position,
      portfolioId: portfolioId ?? this.portfolioId,
      type: type ?? this.type,
      name: name ?? this.name,
      currency: currency ?? this.currency,
      amount: amount ?? this.amount,
      schedule: clearSchedule ? null : (schedule ?? this.schedule),
      notes: notes ?? this.notes,
      loading: loading ?? this.loading,
      isSaving: isSaving ?? this.isSaving,
    );
  }
}
