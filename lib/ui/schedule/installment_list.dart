import 'package:flutter/material.dart';

import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import 'schedule_copy.dart';
import 'schedule_figures.dart';

/// The past installments of a SIP, newest first, each with what it bought.
///
/// This is a sliver, so that only the rows on screen are built: a weekly SIP
/// can have hundreds. It stays folded until the user wants to see them all.
class InstallmentList extends StatefulWidget {
  const InstallmentList({
    required this.installments,
    required this.currency,
    this.latestPrice,
    required this.onSelected,
    super.key,
  });

  final List<SipLot> installments;
  final String currency;

  /// What to go by until the price of an installment is known.
  final double? latestPrice;
  final ValueChanged<SipLot> onSelected;

  @override
  State<InstallmentList> createState() => _InstallmentListState();
}

class _InstallmentListState extends State<InstallmentList> {
  static const int _foldedCount = 5;
  static const Radius _corner = Radius.circular(15);

  bool _unfolded = false;

  @override
  Widget build(BuildContext context) {
    final int total = widget.installments.length;
    final bool folded = !_unfolded && total > _foldedCount;
    final int rows = folded ? _foldedCount + 1 : total;
    return DecoratedSliver(
      decoration: scheduleBox(context, ScheduleType.sip),
      sliver: SliverList.separated(
        itemCount: rows,
        separatorBuilder: (BuildContext context, _) => Divider(
          height: 1,
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        itemBuilder: (BuildContext context, int i) {
          final BorderRadius corners = BorderRadius.vertical(
            top: i == 0 ? _corner : Radius.zero,
            bottom: i == rows - 1 ? _corner : Radius.zero,
          );
          if (folded && i == _foldedCount) {
            return _row(
              corners,
              onTap: () => setState(() => _unfolded = true),
              child: Text(
                'Show all {count}'.tr(context).replaceAll('{count}', '$total'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            );
          }
          final SipLot installment = widget.installments[i];
          return _row(
            corners,
            key: ValueKey<String>('installment-${installment.date}'),
            onTap: () => widget.onSelected(installment),
            child: _Installment(
              installment,
              currency: widget.currency,
              latestPrice: widget.latestPrice,
            ),
          );
        },
      ),
    );
  }

  Widget _row(
    BorderRadius corners, {
    Key? key,
    required VoidCallback onTap,
    required Widget child,
  }) => MergeSemantics(
    key: key,
    child: Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: corners,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(15, 9, 11, 9),
              child: Align(heightFactor: 1, child: child),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Installment extends StatelessWidget {
  const _Installment(
    this.installment, {
    required this.currency,
    this.latestPrice,
  });

  final SipLot installment;
  final String currency;
  final double? latestPrice;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final TextStyle? strong = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: colors.onSurface,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                scheduleDate(installment.date, Localizations.localeOf(context)),
                style: strong,
              ),
              const SizedBox(height: 1),
              Text(
                installmentBought(
                  installment,
                  currency: currency,
                  latestPrice: latestPrice,
                  localize: (String text) => text.tr(context),
                ),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: strong?.fontFeatures,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          CurrencyUtil.format(installment.investedAmount, currency),
          style: strong,
        ),
        const SizedBox(width: 4),
        Icon(Icons.chevron_right, size: 18, color: colors.onSurfaceVariant),
      ],
    );
  }
}
