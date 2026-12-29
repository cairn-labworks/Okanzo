import 'package:flutter/material.dart';

import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart'
    show
        formatInput,
        isPositiveDecimal,
        losesInputPrecision,
        numberPrecisionError;
import '../components/form_components.dart';
import 'schedule_copy.dart';
import 'schedule_dialog.dart';
import 'schedule_draft.dart';

/// Asks for the day and amount of one more past installment in [draft], or
/// changes the one that is [listed] already. Returns whether the list changed.
Future<bool> showInstallmentDialog(
  BuildContext context,
  ScheduleDraft draft, {
  SipLot? listed,
}) async =>
    await showScheduleDialog<bool>(
      context,
      _InstallmentDialog(draft: draft, listed: listed),
    ) ??
    false;

class _InstallmentDialog extends StatefulWidget {
  const _InstallmentDialog({required this.draft, this.listed});

  final ScheduleDraft draft;
  final SipLot? listed;

  @override
  State<_InstallmentDialog> createState() => _InstallmentDialogState();
}

class _InstallmentDialogState extends State<_InstallmentDialog> {
  late String _date;
  late final TextEditingController _amount;
  String? _dateError;
  String? _amountError;

  @override
  void initState() {
    super.initState();
    final (:String date, :String amount) = switch (widget.listed) {
      null => widget.draft.nextInstallment,
      final SipLot lot => (
        date: lot.date,
        amount: formatInput(lot.investedAmount),
      ),
    };
    _date = date;
    // The amount is what differs most often, so typing replaces it.
    _amount = TextEditingController(text: amount)
      ..selection = TextSelection(baseOffset: 0, extentOffset: amount.length);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDate(String title) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final DateTime current = parseIsoDate(_date)!;
    final DateTime earliest = DateTime.utc(1990);
    final DateTime? picked = await showDatePicker(
      context: context,
      helpText: title,
      currentDate: widget.draft.today,
      initialDate: current,
      firstDate: current.isBefore(earliest) ? current : earliest,
      lastDate: widget.draft.today,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = formatIsoDate(picked);
      _dateError = null;
    });
  }

  void _save() {
    final String amount = _amount.text.trim();
    final String? replaced = widget.listed?.date;
    setState(() {
      _dateError = _date != replaced && widget.draft.isListed(_date)
          ? 'This date is already on the list.'
          : null;
      _amountError = losesInputPrecision(amount)
          ? numberPrecisionError
          : isPositiveDecimal(amount)
          ? null
          : 'Enter an amount greater than 0';
    });
    if (_dateError != null || _amountError != null) return;
    widget.draft.setInstallment(
      _date,
      double.parse(amount),
      replaced: replaced,
    );
    Navigator.of(context).pop(true);
  }

  void _remove() {
    widget.draft.removeInstallment(widget.listed!.date);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final bool isNew = widget.listed == null;
    final String date = 'Date'.tr(context);
    return ScheduleDialog(
      title: (isNew ? 'Add installment' : 'Past installment').tr(context),
      lesserAction: isNew
          ? null
          : TextButton(
              onPressed: _remove,
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              child: Text('Remove'.tr(context)),
            ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel'.tr(context)),
        ),
        FilledButton(onPressed: _save, child: Text('Save'.tr(context))),
      ],
      children: <Widget>[
        PickerField(
          label: date,
          value: scheduleDate(_date, Localizations.localeOf(context)),
          icon: Icons.calendar_today_outlined,
          supportingText: _dateError?.tr(context),
          isError: _dateError != null,
          onPressed: () => _pickDate(date),
        ),
        const SizedBox(height: 10),
        LabeledTextField(
          canvas: true,
          autofocus: true,
          controller: _amount,
          label: 'Amount'.tr(context),
          prefix: CurrencyUtil.symbol(widget.draft.currency),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          supportingText: _amountError?.tr(context),
          isError: _amountError != null,
          onSubmitted: (_) => _save(),
          onChanged: (_) {
            if (_amountError != null) setState(() => _amountError = null);
          },
        ),
      ],
    );
  }
}
