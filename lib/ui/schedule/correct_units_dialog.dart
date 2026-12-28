import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../data/local/entity/asset_entity.dart';
import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart'
    show filterDecimal, formatInput, losesInputPrecision, numberPrecisionError;
import '../components/form_components.dart';
import '../home/category_groups.dart' show formatQuantity;
import '../theme/app_material.dart';

/// Prompts the user for their broker statement's exact total units for a SIP
/// holding, returning the entered positive/zero quantity or null on cancel.
Future<double?> showReconcileSipUnitsDialog(
  BuildContext context, {
  required AssetEntity asset,
  bool hideBalances = false,
}) async {
  final ScheduleValuation? ev = asset.evaluateSchedule();
  final double suggested = ev?.totalUnits ?? (asset.quantity ?? 0.0);
  final TextEditingController ctrl = TextEditingController(
    text: hideBalances
        ? ''
        : formatInput((suggested * 10000).round() / 10000.0),
  );
  String? errorText;

  try {
    return await showDialog<double>(
      context: context,
      barrierColor: appDialogBarrierColor(context),
      builder: (BuildContext dialogContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) {
          final ThemeData theme = Theme.of(context);
          final ColorScheme colors = theme.colorScheme;
          return BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
            child: AlertDialog(
              scrollable: true,
              backgroundColor: appDialogBackgroundColor(context),
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: canvasBoxBorderColor(colors)),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'SIP RECONCILIATION'.tr(context),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.35,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Reconcile actual units'.tr(context),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontSize: 21,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'Enter your broker statement’s exact total units for {name}. Future SIP installments will accrue from today without double-counting.'
                        .tr(context)
                        .replaceAll('{name}', asset.displayName),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (ev != null) ...<Widget>[
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Column(
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                Text(
                                  'Base units'.tr(context),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                Text(
                                  hideBalances
                                      ? CurrencyUtil.maskShort
                                      : formatQuantity(ev.baseUnits),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                Text(
                                  'SIP units ({count})'
                                      .tr(context)
                                      .replaceAll(
                                        '{count}',
                                        '${ev.completedCount}',
                                      ),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                Text(
                                  hideBalances
                                      ? CurrencyUtil.maskShort
                                      : '+${ev.sipUnits.toStringAsFixed(4)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  LabeledTextField(
                    canvas: true,
                    controller: ctrl,
                    label: 'Actual total units held'.tr(context),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    isError: errorText != null,
                    supportingText: errorText,
                    onChanged: (String v) {
                      final String cleaned = filterDecimal(v);
                      if (cleaned != v) {
                        ctrl.value = TextEditingValue(
                          text: cleaned,
                          selection: TextSelection.collapsed(
                            offset: cleaned.length,
                          ),
                        );
                      }
                      if (errorText != null) setState(() => errorText = null);
                    },
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text('Cancel'.tr(context)),
                ),
                FilledButton(
                  key: const ValueKey<String>('confirm-reconcile-sip-units'),
                  onPressed: () {
                    final String trimmed = ctrl.text.trim();
                    if (losesInputPrecision(trimmed)) {
                      setState(
                        () => errorText = numberPrecisionError.tr(context),
                      );
                      return;
                    }
                    final double? parsed = double.tryParse(trimmed);
                    if (parsed == null || !parsed.isFinite || parsed < 0) {
                      setState(
                        () => errorText =
                            'Enter a valid non-negative number of units'.tr(
                              context,
                            ),
                      );
                      return;
                    }
                    Navigator.of(dialogContext).pop(parsed);
                  },
                  child: Text('Save reconciled units'.tr(context)),
                ),
              ],
            ),
          );
        },
      ),
    );
  } finally {
    ctrl.dispose();
  }
}
