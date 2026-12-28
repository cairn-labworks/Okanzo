import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../data/repository/asset_repository.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../components/form_components.dart';
import '../components/holding_editor_chrome.dart';
import '../components/holding_editor_guard.dart';
import '../theme/theme.dart';
import 'schedule_copy.dart';
import 'schedule_curve.dart';
import 'schedule_draft.dart';
import 'schedule_figure_grid.dart';
import 'sip_price_loader.dart';

/// What the user decided in the Builder Sheet. Leaving without deciding
/// returns nothing.
class ScheduleBuilderResult {
  const ScheduleBuilderResult.saved(
    this.schedule, {
    this.updatedAmountText,
    this.resolvedLatestPrice,
    this.resolvedAssetName,
  }) : removed = false;

  const ScheduleBuilderResult.removed()
    : schedule = null,
      updatedAmountText = null,
      resolvedLatestPrice = null,
      resolvedAssetName = null,
      removed = true;

  final HoldingSchedule? schedule;
  final String? updatedAmountText;
  final double? resolvedLatestPrice;
  final String? resolvedAssetName;
  final bool removed;
}

/// Opens the Builder Sheet for an asset of [assetType], or for a loan or
/// mortgage when that is null.
///
/// [initialSchedule] is the one in the editor. [savedSchedule] is the one in
/// the database, which tells a SIP that was really paid from one being set up.
Future<ScheduleBuilderResult?> showScheduleBuilderSheet(
  BuildContext context, {
  AssetType? assetType,
  required String currency,
  required String baseAmountText,
  double baseUnits = 0.0,
  String? symbol,
  double? currentPrice,
  HoldingSchedule? initialSchedule,
  HoldingSchedule? savedSchedule,
  AssetRepository? assetRepository,
  DateTime? asOf,
}) => Navigator.of(context).push<ScheduleBuilderResult>(
  MaterialPageRoute<ScheduleBuilderResult>(
    builder: (_) => ScheduleBuilderScreen(
      assetType: assetType,
      currency: currency,
      baseAmountText: baseAmountText,
      baseUnits: baseUnits,
      symbol: symbol,
      currentPrice: currentPrice,
      initialSchedule: initialSchedule,
      savedSchedule: savedSchedule,
      assetRepository: assetRepository,
      asOf: asOf,
    ),
  ),
);

/// The Builder Sheet: a full-height page that asks for the terms of an FD, RD,
/// SIP or EMI, and explains below what they add up to. See
/// [showScheduleBuilderSheet].
class ScheduleBuilderScreen extends StatefulWidget {
  const ScheduleBuilderScreen({
    this.assetType,
    required this.currency,
    required this.baseAmountText,
    this.baseUnits = 0.0,
    this.symbol,
    this.currentPrice,
    this.initialSchedule,
    this.savedSchedule,
    this.assetRepository,
    this.asOf,
    super.key,
  });

  final AssetType? assetType;
  final String currency;
  final String baseAmountText;
  final double baseUnits;
  final String? symbol;
  final double? currentPrice;
  final HoldingSchedule? initialSchedule;
  final HoldingSchedule? savedSchedule;
  final AssetRepository? assetRepository;
  final DateTime? asOf;

  @override
  State<ScheduleBuilderScreen> createState() => _ScheduleBuilderScreenState();
}

/// A box to fill in, and the label that belongs above it.
typedef _Field = ({String label, Widget box});

class _ScheduleBuilderScreenState extends State<ScheduleBuilderScreen> {
  late final ScheduleDraft _draft = ScheduleDraft(
    assetType: widget.assetType,
    currency: widget.currency,
    amount: widget.baseAmountText,
    today: widget.asOf ?? DateTime.now(),
    heldUnits: widget.baseUnits,
    latestPrice: widget.currentPrice,
    applied: widget.initialSchedule,
    saved: widget.savedSchedule,
  );
  late final Map<ScheduleField, TextEditingController> _inputs =
      <ScheduleField, TextEditingController>{
        for (final ScheduleField field in ScheduleField.values)
          field: TextEditingController(text: _draft.text(field)),
      };
  late final Map<ScheduleField, FocusNode> _focus = <ScheduleField, FocusNode>{
    for (final ScheduleField field in ScheduleField.values)
      field: FocusNode()..addListener(_onTypingPaused),
  };
  final GlobalKey<HoldingEditorGuardState> _guard =
      GlobalKey<HoldingEditorGuardState>();
  Timer? _typingPause;
  SipPriceLoader? _prices;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    final AssetRepository? repository = widget.assetRepository;
    final String symbol = widget.symbol?.trim() ?? '';
    if (repository == null || symbol.isEmpty) return;
    _prices = SipPriceLoader(
      draft: _draft,
      repository: repository,
      symbol: symbol,
      onChanged: () => setState(() {}),
    )..load();
  }

  @override
  void dispose() {
    _prices?.dispose();
    _typingPause?.cancel();
    for (final TextEditingController input in _inputs.values) {
      input.dispose();
    }
    for (final FocusNode node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _onTyped(ScheduleField field, String text) {
    setState(() => _draft.enter(field, text));
    _typingPause?.cancel();
    _typingPause = Timer(const Duration(milliseconds: 700), _onTypingPaused);
    _prices?.draftChanged();
  }

  void _onTypingPaused() {
    _typingPause?.cancel();
    setState(_draft.finishTyping);
  }

  /// Makes a change other than typing. It may fill in numbers as well.
  void _change(VoidCallback change) {
    FocusScope.of(context).unfocus();
    change();
    _onTypingPaused();
    for (final ScheduleField field in ScheduleField.values) {
      final String text = _draft.text(field);
      if (_inputs[field]!.text.trim() != text) _inputs[field]!.text = text;
    }
    _prices?.draftChanged();
  }

  Future<void> _pickDate(String title) async {
    FocusScope.of(context).unfocus();
    final DateTime current = parseIsoDate(_draft.startDate) ?? _draft.today;
    final DateTime earliest = DateTime.utc(1990);
    final DateTime latest = DateTime.utc(_draft.today.year + 30, 12, 31);
    final DateTime? picked = await showDatePicker(
      context: context,
      helpText: title,
      currentDate: _draft.today,
      initialDate: current,
      firstDate: current.isBefore(earliest) ? current : earliest,
      lastDate: current.isAfter(latest) ? current : latest,
    );
    if (picked == null || !mounted) return;
    _change(() => _draft.startDate = formatIsoDate(picked));
  }

  Future<void> _pickOption<T extends Object>(
    String title, {
    required T selected,
    required List<T> options,
    required String Function(T) labelOf,
    required ValueChanged<T> onPicked,
  }) async {
    FocusScope.of(context).unfocus();
    final T? picked = await showSelectionPickerDialog<T>(
      context,
      title: title,
      selected: selected,
      options: options,
      optionLabel: labelOf,
      searchable: false,
    );
    if (picked != null && mounted) _change(() => onPicked(picked));
  }

  Future<void> _apply() async {
    FocusScope.of(context).unfocus();
    final SipPriceLoader? prices = _prices;
    if (prices != null && prices.isBusy) {
      setState(() => _applying = true);
      await prices.settle(const Duration(seconds: 3));
      if (!mounted) return;
    }
    await _leave(
      ScheduleBuilderResult.saved(
        _draft.schedule,
        updatedAmountText: _draft.holdingAmount,
        resolvedLatestPrice: _draft.prices?.latestPrice,
        resolvedAssetName: _draft.prices?.name,
      ),
    );
  }

  Future<void> _leave(ScheduleBuilderResult result) =>
      _guard.currentState!.close(result: result);

  String _localize(String source) => source.tr(context);

  String _formatDate(String iso) {
    final DateTime? date = parseIsoDate(iso);
    return date == null
        ? iso
        : DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
              .format(date);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ScheduleValuation? valuation = _draft.valuation;
    return HoldingEditorGuard(
      key: _guard,
      dirty: _draft.isChanged || _applying,
      message: 'This schedule has not been applied.',
      onDiscard: () {},
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 56,
          title: Text(
            switch (_draft.type) {
              ScheduleType.fixedDeposit ||
              ScheduleType.recurringDeposit => 'Deposit schedule',
              ScheduleType.sip => 'SIP schedule',
              ScheduleType.loanEmi => 'EMI repayment schedule',
            }.tr(context),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        bottomNavigationBar: HoldingEditorFooter(
          asset: _draft.type != ScheduleType.loanEmi,
          amount: valuation?.currentValue,
          calculation: valuation == null
              ? null
              : scheduleCaption(
                  valuation,
                  currency: widget.currency,
                  unitPrice: _draft.latestPrice,
                  localize: _localize,
                ),
          currency: widget.currency,
          ready: valuation != null,
          saving: _applying,
          actionLabel: 'Apply schedule'.tr(context),
          actionKey: const ValueKey<String>('apply-schedule-button'),
          compact: true,
          onSave: _apply,
        ),
        body: AbsorbPointer(
          absorbing: _applying,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
            child: Theme(
              // Half the width of a small phone is not much for a message.
              data: theme.copyWith(
                inputDecorationTheme: theme.inputDecorationTheme.copyWith(
                  helperMaxLines: 6,
                  errorMaxLines: 6,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: <Widget>[
                  if (widget.assetType == AssetType.bankDeposit)
                    SegmentedChoice<ScheduleType>(
                      options: <ScheduleType, String>{
                        ScheduleType.fixedDeposit: 'Fixed deposit (FD)'.tr(
                          context,
                        ),
                        ScheduleType.recurringDeposit: 'Recurring (RD)'.tr(
                          context,
                        ),
                      },
                      selected: _draft.type,
                      onSelected: (ScheduleType type) =>
                          _change(() => _draft.type = type),
                    ),
                  ..._fields(),
                  if (_draft.asksAboutPastInstallments) _pastInstallments(),
                  if (_draft.asksAboutNewAmount) _newAmount(),
                  if (_prices case final SipPriceLoader prices)
                    if (prices.isLoading)
                      Text(
                        'Getting past prices…'.tr(context),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    else if (prices.hasFailed)
                      _PricesUnavailable(onRetry: prices.load),
                  if (valuation != null) ..._explanation(valuation),
                  if (widget.initialSchedule != null)
                    TextButton(
                      key: const ValueKey<String>('remove-schedule-button'),
                      onPressed: () =>
                          _leave(const ScheduleBuilderResult.removed()),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                      ),
                      child: Text(
                        'Stop schedule, keep today’s value'.tr(context),
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _fields() {
    switch (_draft.type) {
      case ScheduleType.fixedDeposit:
        return <Widget>[
          _pair(
            _amount(ScheduleField.principal, 'Deposit amount'),
            _date('Deposit date'),
          ),
          _pair(_rate(example: '7.25'), _duration('Duration (optional)')),
          _compounding(showLabel: true).box,
        ];
      case ScheduleType.recurringDeposit:
        return <Widget>[
          _pair(
            _amount(ScheduleField.installment, 'Installment'),
            _frequency(),
          ),
          _pair(_date('First deposit date'), _duration('Duration')),
          _pair(_rate(example: '7.25'), _compounding()),
        ];
      case ScheduleType.sip:
        return <Widget>[
          _pair(_amount(ScheduleField.sipAmount, 'SIP amount'), _frequency()),
          _pair(
            _date('SIP start date'),
            _duration(
              'Duration (optional)',
              placeholder: 'Ongoing'.tr(context),
            ),
          ),
        ];
      case ScheduleType.loanEmi:
        final bool rateMode = _draft.loanInputMode == LoanInputMode.rate;
        return <Widget>[
          _pair(
            _amount(ScheduleField.principal, 'Outstanding principal'),
            _date('As of'),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _pair(
                rateMode
                    ? _rate(example: '8.5')
                    : _amount(ScheduleField.emi, 'Monthly EMI'),
                _duration(
                  'Time left',
                  placeholder: _example('120'),
                  hint: 'Counted from the date above',
                ),
              ),
              TextButton(
                key: const ValueKey<String>('toggle-loan-input-mode'),
                onPressed: () => _change(_draft.switchLoanInput),
                style: TextButton.styleFrom(
                  foregroundColor: FinanceColors.of(context).negative,
                  padding: EdgeInsets.zero,
                ),
                child: Text(
                  (rateMode ? 'Enter EMI instead' : 'Enter rate instead').tr(
                    context,
                  ),
                ),
              ),
            ],
          ),
        ];
    }
  }

  Widget _pair(_Field first, _Field second) => FormFieldPair(
    firstLabel: first.label,
    first: first.box,
    secondLabel: second.label,
    second: second.box,
  );

  String _example(String number) =>
      'e.g. {symbol}'.tr(context).replaceAll('{symbol}', number);

  _Field _amount(ScheduleField field, String label) => _number(
    field,
    label,
    placeholder: '0.00',
    prefix: CurrencyUtil.symbol(widget.currency),
  );

  _Field _rate({required String example}) => _number(
    ScheduleField.rate,
    'Interest (% p.a.)',
    placeholder: _example(example),
  );

  _Field _duration(String label, {String? placeholder, String? hint}) =>
      _number(
        ScheduleField.duration,
        label,
        placeholder: placeholder ?? _example('24'),
        hint: hint,
        keyboardType: TextInputType.number,
        inputFormatters: <TextInputFormatter>[
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(4),
        ],
        trailing: _UnitMenu(
          selected: _draft.durationUnit,
          onSelected: (DurationUnit unit) =>
              _change(() => _draft.durationUnit = unit),
        ),
      );

  _Field _number(
    ScheduleField field,
    String label, {
    required String placeholder,
    String? prefix,
    String? hint,
    Widget? trailing,
    TextInputType keyboardType = const TextInputType.numberWithOptions(
      decimal: true,
    ),
    List<TextInputFormatter>? inputFormatters,
  }) {
    final String name = label.tr(context);
    final String? error = _draft.errorOf(field);
    final Map<FocusNode, TextEditingController> required =
        <FocusNode, TextEditingController>{
          for (final ScheduleField needed in _draft.requiredFields)
            _focus[needed]!: _inputs[needed]!,
        };
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    // Beside another field a message can run to five lines, below it to two.
    final int messageLines = scaler.scale(14) > 18 ? 2 : 5;
    return (
      label: name,
      box: LabeledTextField(
        key: ValueKey<ScheduleField>(field),
        canvas: true,
        showLabel: false,
        label: name,
        controller: _inputs[field]!,
        focusNode: _focus[field],
        placeholder: placeholder,
        prefix: prefix,
        trailing: trailing,
        supportingText: (error ?? hint)?.tr(context),
        isError: error != null,
        // Keeps the message from ending up behind the footer.
        scrollPadding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          18 + scaler.scale(16) * messageLines,
        ),
        keyboardType: keyboardType,
        inputFormatters: inputFormatters,
        textInputAction: requiredFieldInputAction(
          required,
          current: _focus[field],
        ),
        onSubmitted: (_) => focusNextRequiredField(context, required),
        onChanged: (String text) => _onTyped(field, text),
      ),
    );
  }

  _Field _date(String label) {
    final String name = label.tr(context);
    return _picker(
      name,
      value: _formatDate(_draft.startDate),
      icon: Icons.calendar_today_outlined,
      onPressed: () => _pickDate(name),
    );
  }

  _Field _frequency() {
    final String name = 'Frequency'.tr(context);
    String labelOf(ScheduleFrequency option) => option.label.tr(context);
    return _picker(
      name,
      value: labelOf(_draft.frequency),
      onPressed: () => _pickOption<ScheduleFrequency>(
        name,
        selected: _draft.frequency,
        options: ScheduleFrequency.values,
        labelOf: labelOf,
        onPicked: (ScheduleFrequency picked) => _draft.frequency = picked,
      ),
    );
  }

  _Field _compounding({bool showLabel = false}) {
    final String name = 'Compounding'.tr(context);
    String labelOf(CompoundingFrequency option) => option.label.tr(context);
    return _picker(
      name,
      showLabel: showLabel,
      value: labelOf(_draft.compounding),
      hint: 'How often interest is added'.tr(context),
      onPressed: () => _pickOption<CompoundingFrequency>(
        name,
        selected: _draft.compounding,
        options: CompoundingFrequency.values,
        labelOf: labelOf,
        onPicked: (CompoundingFrequency picked) => _draft.compounding = picked,
      ),
    );
  }

  _Field _picker(
    String label, {
    required String value,
    required VoidCallback onPressed,
    IconData icon = Icons.expand_more,
    String? hint,
    bool showLabel = false,
  }) => (
    label: label,
    box: PickerChip.besideTextField(
      showLabel: showLabel,
      fieldLabel: label,
      label: value,
      trailingIcon: icon,
      supportingText: hint,
      onPressed: onPressed,
    ),
  );

  Widget _pastInstallments() {
    final ThemeData theme = Theme.of(context);
    final String? through = _draft.includedThrough;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 15),
        title: Text(
          'My units already include past installments'.tr(context),
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            (through == null
                    ? 'Installments since {date} are added to your units.'
                    : 'Only installments after {date} are added.')
                .tr(context)
                .replaceAll('{date}', _formatDate(through ?? _draft.startDate)),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        value: _draft.pastIncluded,
        onChanged: (bool included) =>
            _change(() => _draft.pastIncluded = included),
      ),
    );
  }

  Widget _newAmount() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 7,
    children: <Widget>[
      Text(
        'Use the new amount for'.tr(context),
        style: Theme.of(context).textTheme.labelMedium,
      ),
      SegmentedChoice<bool>(
        options: <bool, String>{
          false: 'Future installments'.tr(context),
          true: 'All installments'.tr(context),
        },
        selected: _draft.newAmountForAll,
        onSelected: (bool forAll) =>
            _change(() => _draft.newAmountForAll = forAll),
      ),
    ],
  );

  /// What the entries add up to: only what the user did not just type.
  List<Widget> _explanation(ScheduleValuation valuation) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final HoldingSchedule schedule = _draft.schedule!;
    final bool loan = schedule.type == ScheduleType.loanEmi;
    final List<ScheduleFigure> figures = scheduleFigures(
      valuation,
      schedule,
      currency: widget.currency,
      details: false,
      formatDate: _formatDate,
      localize: _localize,
    );
    return <Widget>[
      if (figures.isNotEmpty)
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: loan
                  ? Color.lerp(
                      colors.outlineVariant,
                      FinanceColors.of(context).negative,
                      0.28,
                    )!
                  : colors.outlineVariant,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: <Widget>[
                if (valuation.curvePoints.isNotEmpty) ...<Widget>[
                  _curve(schedule, valuation),
                  Divider(height: 1, color: colors.outlineVariant),
                ],
                ScheduleFigures(figures),
              ],
            ),
          ),
        ),
      if (schedule.type == ScheduleType.fixedDeposit && valuation.isCompleted)
        OutlinedButton(
          onPressed: () => _change(_draft.renew),
          style: OutlinedButton.styleFrom(
            backgroundColor: colors.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
            ),
          ),
          child: Text(
            'Renew from {date}'
                .tr(context)
                .replaceAll('{date}', _formatDate(valuation.endDate!)),
            textAlign: TextAlign.center,
          ),
        ),
    ];
  }

  Widget _curve(HoldingSchedule schedule, ScheduleValuation valuation) {
    final FinanceColors finance = FinanceColors.of(context);
    final bool sip = schedule.type == ScheduleType.sip;
    final String? end = valuation.endDate;
    return ScheduleCurve(
      points: valuation.curvePoints,
      todayFraction: valuation.todayFraction,
      color: schedule.type == ScheduleType.loanEmi
          ? finance.negative
          : finance.trendLine,
      // A SIP is drawn from its first counted installment up to today.
      startLabel: _formatDate(
        sip
            ? ScheduleCalculator.dueSipCycleDates(
                schedule,
                asOf: _draft.today,
              ).first
            : schedule.startDate,
      ),
      endLabel: sip
          ? 'Today'.tr(context)
          : end == null
          ? 'In 1 year'.tr(context)
          : _formatDate(end),
    );
  }
}

/// Months or years, written in full at the end of a duration field.
class _UnitMenu extends StatelessWidget {
  const _UnitMenu({required this.selected, required this.onSelected});

  final DurationUnit selected;
  final ValueChanged<DurationUnit> onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color color = theme.colorScheme.primary;
    return PopupMenuButton<DurationUnit>(
      initialValue: selected,
      position: PopupMenuPosition.under,
      onOpened: () => FocusScope.of(context).unfocus(),
      onSelected: onSelected,
      itemBuilder: (BuildContext context) => <PopupMenuEntry<DurationUnit>>[
        for (final DurationUnit unit in DurationUnit.values)
          PopupMenuItem<DurationUnit>(
            value: unit,
            child: Semantics(
              selected: unit == selected,
              child: Text(unit.label.tr(context)),
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 13),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              selected.label.tr(context),
              style: theme.textTheme.labelMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
            Icon(
              Icons.expand_more,
              size: 16,
              applyTextScaling: true,
              color: color,
            ),
          ],
        ),
      ),
    );
  }
}

class _PricesUnavailable extends StatelessWidget {
  const _PricesUnavailable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color tone = FinanceColors.of(context).negative;
    final bool largeText = MediaQuery.textScalerOf(context).scale(14) > 18;
    final Widget message = Text(
      'Past prices unavailable. Using the latest price for now.'.tr(context),
      style: theme.textTheme.bodySmall,
    );
    final Widget retry = TextButton(
      onPressed: onRetry,
      child: Text('Retry'.tr(context)),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            tone.withValues(alpha: 0.12),
            theme.colorScheme.surfaceContainerLow,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 2, 6),
          child: Row(
            spacing: 10,
            children: <Widget>[
              Icon(Icons.info_outline, size: 18, color: tone),
              Expanded(
                child: largeText
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[message, retry],
                      )
                    : message,
              ),
              if (!largeText) retry,
            ],
          ),
        ),
      ),
    );
  }
}
