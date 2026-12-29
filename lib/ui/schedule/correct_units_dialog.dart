import 'package:flutter/material.dart';

import '../../data/local/entity/asset_entity.dart';
import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../asset/asset_form_state.dart'
    show formatRoundedInput, losesInputPrecision, numberPrecisionError;
import '../components/form_components.dart';
import 'schedule_copy.dart' show scheduleDate;
import 'schedule_dialog.dart';

/// Asks how many units of a SIP holding the user really has, showing what the
/// app counts on the day [asOf]. Returns null when that is right already or they
/// change their mind.
Future<double?> showCorrectUnitsDialog(
  BuildContext context, {
  required AssetEntity asset,
  required DateTime asOf,
}) => showScheduleDialog<double>(
  context,
  _CorrectUnitsDialog(
    holding: asset.symbol ?? asset.displayName,
    valuation: asset.evaluateSchedule(asOf: asOf)!,
    lastInstallment:
        ScheduleCalculator.scheduledSipDates(
          asset.schedule!,
          asOf: asOf,
        ).lastOrNull ??
        formatIsoDate(asOf),
  ),
);

class _CorrectUnitsDialog extends StatefulWidget {
  const _CorrectUnitsDialog({
    required this.holding,
    required this.valuation,
    required this.lastInstallment,
  });

  final String holding;
  final ScheduleValuation valuation;
  final String lastInstallment;

  @override
  State<_CorrectUnitsDialog> createState() => _CorrectUnitsDialogState();
}

class _CorrectUnitsDialogState extends State<_CorrectUnitsDialog> {
  /// What the app counts, or nothing while an installment has no price.
  late final String _counted =
      widget.valuation.completedCount == 0 ||
          widget.valuation.sipMarketValue != null
      ? _units(widget.valuation.totalUnits)
      : '';
  late final TextEditingController _total = TextEditingController(
    text: _counted,
  );
  String? _error;

  /// Statements list units with up to four decimals.
  static String _units(double units) => formatRoundedInput(units, 4);

  @override
  void dispose() {
    _total.dispose();
    super.dispose();
  }

  void _save() {
    final String input = _total.text.trim();
    if (input.isNotEmpty && input == _counted) {
      Navigator.of(context).pop();
      return;
    }
    final double? units = double.tryParse(input);
    final String? error = losesInputPrecision(input)
        ? numberPrecisionError
        : units == null || !units.isFinite || units < 0
        ? 'Enter a valid non-negative number of units'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(units);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final ScheduleValuation valuation = widget.valuation;
    return ScheduleDialog(
      eyebrow: widget.holding,
      title: 'Correct units'.tr(context),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel'.tr(context)),
        ),
        FilledButton(
          key: const ValueKey<String>('confirm-correct-units'),
          onPressed: _save,
          child: Text('Save'.tr(context)),
        ),
      ],
      children: <Widget>[
        Text(
          'Enter all units you hold today, including every installment up to {date}. Later ones are added automatically.'
              .tr(context)
              .replaceAll(
                '{date}',
                scheduleDate(
                  widget.lastInstallment,
                  Localizations.localeOf(context),
                ),
              ),
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 13.5,
            height: 1.55,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Column(
              children: <Widget>[
                _UnitsRow(
                  label: 'Existing units'.tr(context),
                  units: _units(valuation.existingUnits),
                ),
                Divider(height: 1, color: colors.outlineVariant),
                _UnitsRow(
                  label: 'SIP units ({count})'
                      .tr(context)
                      .replaceAll('{count}', '${valuation.completedCount}'),
                  // Unknown until there is a price to divide by.
                  units: valuation.sipMarketValue == null
                      ? '—'
                      : '+${_units(valuation.sipUnits)}',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        LabeledTextField(
          canvas: true,
          controller: _total,
          label: 'Total units held'.tr(context),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          isError: _error != null,
          supportingText: _error?.tr(context),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
      ],
    );
  }
}

class _UnitsRow extends StatelessWidget {
  const _UnitsRow({required this.label, required this.units});

  final String label;
  final String units;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final TextStyle? style = theme.textTheme.bodySmall?.copyWith(fontSize: 13);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: <Widget>[
            Expanded(
              flex: 3,
              child: Text(
                label,
                style: style?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Text(
                  units,
                  // The plus sign comes before the number in every language.
                  textDirection: TextDirection.ltr,
                  style: style?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
