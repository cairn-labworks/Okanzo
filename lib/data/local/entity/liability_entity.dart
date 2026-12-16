import '../../../domain/model/holding_schedule.dart';
import '../../../domain/model/liability_type.dart';

/// Something owed, tracked inside a portfolio.
class LiabilityEntity {
  const LiabilityEntity({
    this.id = 0,
    required this.portfolioId,
    required this.type,
    required this.name,
    required this.currency,
    required this.amount,
    this.schedule,
    this.notes,
    this.position = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory LiabilityEntity.fromMap(Map<String, Object?> map) => LiabilityEntity(
    id: map['id'] as int,
    portfolioId: map['portfolioId'] as int,
    type: LiabilityType.fromName(map['type'] as String?),
    name: map['name'] as String,
    currency: map['currency'] as String,
    amount: (map['amount'] as num).toDouble(),
    schedule: HoldingSchedule.tryFromJsonString(map['scheduleJson']),
    notes: map['notes'] as String?,
    position: map['position'] as int? ?? 0,
    createdAt: map['createdAt'] as int,
    updatedAt: map['updatedAt'] as int,
  );

  final int id;
  final int portfolioId;
  final LiabilityType type;
  final String name;
  final String currency;

  /// Outstanding amount owed (or starting principal when [schedule] is active),
  /// in [currency].
  final double amount;

  /// Optional EMI repayment schedule for Loans and Mortgages.
  final HoldingSchedule? schedule;
  final String? notes;

  /// User-defined sort order within this liability's type. Lower shows first.
  final int position;
  final int createdAt;
  final int updatedAt;

  /// Evaluates the attached EMI [schedule] as of [asOf], or returns null when
  /// this liability has a static manual balance.
  ScheduleValuation? evaluateSchedule({DateTime? asOf}) {
    final HoldingSchedule? active = schedule;
    if (active == null) return null;
    if ((type == LiabilityType.loan || type == LiabilityType.mortgage) &&
        active.type == ScheduleType.loanEmi) {
      return ScheduleCalculator.evaluateLoanEmi(
        principal: amount,
        schedule: active,
        asOf: asOf,
      );
    }
    return null;
  }

  double valueAt(DateTime asOf) {
    final ScheduleValuation? evaluated = evaluateSchedule(asOf: asOf);
    if (evaluated != null && !evaluated.hasError) {
      return evaluated.currentValue;
    }
    return amount;
  }

  double get value => valueAt(DateTime.now());

  Map<String, Object?> toMap({bool includeId = true}) => <String, Object?>{
    if (includeId && id != 0) 'id': id,
    'portfolioId': portfolioId,
    'type': type.storageName,
    'name': name,
    'currency': currency,
    'amount': amount,
    'scheduleJson': schedule?.toJsonString(),
    'notes': notes,
    'position': position,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  LiabilityEntity copyWith({
    int? id,
    int? portfolioId,
    LiabilityType? type,
    String? name,
    String? currency,
    double? amount,
    HoldingSchedule? schedule,
    bool clearSchedule = false,
    String? notes,
    int? position,
    int? createdAt,
    int? updatedAt,
  }) => LiabilityEntity(
    id: id ?? this.id,
    portfolioId: portfolioId ?? this.portfolioId,
    type: type ?? this.type,
    name: name ?? this.name,
    currency: currency ?? this.currency,
    amount: amount ?? this.amount,
    schedule: clearSchedule ? null : (schedule ?? this.schedule),
    notes: notes ?? this.notes,
    position: position ?? this.position,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}
