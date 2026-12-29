import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/repository/asset_repository.dart';
import '../../domain/model/holding_schedule.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../components/form_components.dart';
import '../components/holding_editor_chrome.dart';
import '../components/holding_editor_guard.dart';
import '../theme/theme.dart';
import 'installment_dialog.dart';
import 'installment_list.dart';
import 'schedule_copy.dart';
import 'schedule_curve.dart';
import 'schedule_draft.dart';
import 'schedule_figures.dart';
import 'sip_price_loader.dart';

/// What the user decided in the Builder Sheet. Leaving without deciding
/// returns nothing.
class ScheduleBuilderResult {
  const ScheduleBuilderResult.applied(
    this.schedule, {
    this.updatedAmountText,
    this.updatedUnitsText,
    this.resolvedLatestPrice,
    this.resolvedAssetName,
  }) : stopped = false;

  const ScheduleBuilderResult.stopped()
    : schedule = null,
      updatedAmountText = null,
      updatedUnitsText = null,
      resolvedLatestPrice = null,
      resolvedAssetName = null,
      stopped = true;

  final HoldingSchedule? schedule;
  final String? updatedAmountText;

  /// The units to keep on the holding beside its SIP, unless they stay the same.
  final String? updatedUnitsText;
  final double? resolvedLatestPrice;
  final String? resolvedAssetName;
  final bool stopped;
}

/// Opens the Builder Sheet to fill in [draft]. The past prices of a SIP in
/// [symbol] are looked up in [assetRepository].
Future<ScheduleBuilderResult?> showScheduleBuilderSheet(
  BuildContext context,
  ScheduleDraft draft, {
  String? symbol,
  AssetRepository? assetRepository,
}) => Navigator.of(context).push<ScheduleBuilderResult>(
  MaterialPageRoute<ScheduleBuilderResult>(
    builder: (_) => ScheduleBuilderScreen(
      draft: draft,
      symbol: symbol,
      assetRepository: assetRepository,
    ),
  ),
);

/// The Builder Sheet: a full-height page that asks for the terms of an FD, RD,
/// SIP or EMI, and explains below what they add up to. See
/// [showScheduleBuilderSheet].
class ScheduleBuilderScreen extends StatefulWidget {
  const ScheduleBuilderScreen({
    required this.draft,
    this.symbol,
    this.assetRepository,
    super.key,
  });

  final ScheduleDraft draft;
  final String? symbol;
  final AssetRepository? assetRepository;

  @override
  State<ScheduleBuilderScreen> createState() => _ScheduleBuilderScreenState();
}

/// Unlike unfocusing the scope, this also keeps the keyboard from returning
/// when a picker closes.
void _hideKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

/// A box to fill in, and the label that belongs above it.
typedef _Field = ({String label, Widget box});

class _ScheduleBuilderScreenState extends State<ScheduleBuilderScreen> {
  late final ScheduleDraft _draft = widget.draft;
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
      // The units a price stands for can be part of a number on screen.
      onChanged: () => setState(_showEntries),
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
    _hideKeyboard();
    change();
    _onTypingPaused();
    _showEntries();
    _prices?.draftChanged();
  }

  void _showEntries() {
    for (final ScheduleField field in ScheduleField.values) {
      final String text = _draft.text(field);
      if (_inputs[field]!.text.trim() != text) _inputs[field]!.text = text;
    }
  }

  Future<void> _pickDate(String title) async {
    _hideKeyboard();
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
    _hideKeyboard();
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

  /// Adds an installment to the list, or changes the one that is [listed].
  Future<void> _editInstallment([SipLot? listed]) async {
    _hideKeyboard();
    final bool changed = await showInstallmentDialog(
      context,
      _draft,
      listed: listed,
    );
    if (changed && mounted) _change(() {});
  }

  Future<void> _apply() async {
    _hideKeyboard();
    final SipPriceLoader? prices = _prices;
    if (prices != null && prices.isBusy) {
      setState(() => _applying = true);
      await prices.settle(const Duration(seconds: 3));
      if (!mounted) return;
    }
    await _leave(
      ScheduleBuilderResult.applied(
        _draft.schedule,
        updatedAmountText: _draft.holdingAmount,
        updatedUnitsText: _draft.holdingUnits,
        resolvedLatestPrice: _draft.lookedUp?.latestPrice,
        resolvedAssetName: _draft.lookedUp?.name,
      ),
    );
  }

  Future<void> _leave(ScheduleBuilderResult result) =>
      _guard.currentState!.close(result: result);

  String _localize(String source) => source.tr(context);

  String _formatDate(String iso) =>
      scheduleDate(iso, Localizations.localeOf(context));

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
                  currency: _draft.currency,
                  unitPrice: _draft.latestPrice,
                  localize: _localize,
                ),
          currency: _draft.currency,
          ready: valuation != null,
          saving: _applying,
          actionLabel: 'Apply schedule'.tr(context),
          actionKey: const ValueKey<String>('apply-schedule-button'),
          compact: true,
          onSave: _apply,
        ),
        body: AbsorbPointer(
          absorbing: _applying,
          child: Theme(
            // Half the width of a small phone is not much for a message.
            data: theme.copyWith(
              inputDecorationTheme: theme.inputDecorationTheme.copyWith(
                helperMaxLines: 6,
                errorMaxLines: 6,
              ),
            ),
            child: CustomScrollView(
              slivers: <Widget>[
                SliverPadding(
                  padding:
                      const EdgeInsets.fromLTRB(24, 10, 24, 24) +
                      sideInsetsOf(context),
                  sliver: SliverMainAxisGroup(
                    slivers: <Widget>[
                      _section(<Widget>[
                        if (_draft.isDeposit)
                          SegmentedChoice<ScheduleType>(
                            options: <ScheduleType, String>{
                              ScheduleType.fixedDeposit: 'Fixed deposit (FD)'
                                  .tr(context),
                              ScheduleType.recurringDeposit: 'Recurring (RD)'
                                  .tr(context),
                            },
                            selected: _draft.type,
                            onSelected: (ScheduleType type) =>
                                _change(() => _draft.type = type),
                          ),
                        ..._fields(),
                        if (_draft.asksAboutPast) ..._past(),
                        // Above the list, which can be long. The short wait
                        // below stays there, to not move rows from a finger.
                        if (_prices case final SipPriceLoader prices)
                          if (prices.hasFailed && !prices.isLoading)
                            _PricesUnavailable(onRetry: prices.load),
                      ]),
                      if (_listsInstallments) ..._installments(),
                      const SliverToBoxAdapter(child: SizedBox(height: 16)),
                      _section(<Widget>[
                        if (_prices?.isLoading ?? false)
                          Text(
                            'Getting past prices…'.tr(context),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        if (valuation != null) ..._explanation(valuation),
                        if (_draft.canBeStopped)
                          TextButton(
                            key: const ValueKey<String>('stop-schedule-button'),
                            onPressed: () =>
                                _leave(const ScheduleBuilderResult.stopped()),
                            style: TextButton.styleFrom(
                              foregroundColor:
                                  theme.colorScheme.onSurfaceVariant,
                            ),
                            child: Text(
                              'Stop schedule, keep today’s value'.tr(context),
                              textAlign: TextAlign.center,
                            ),
                          ),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(List<Widget> children) => SliverToBoxAdapter(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: children,
    ),
  );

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
    prefix: CurrencyUtil.symbol(_draft.currency),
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
    bool showLabel = false,
  }) {
    final String name = label.tr(context);
    final String? error = _draft.errorOf(field);
    final Map<FocusNode, TextEditingController> required =
        <FocusNode, TextEditingController>{
          for (final ScheduleField needed in _draft.requiredFields)
            _focus[needed]!: _inputs[needed]!,
        };
    // Beside another field a message can run to five lines, below it to two.
    final int messageLines = usesLargeText(context) ? 2 : 5;
    return (
      label: name,
      box: LabeledTextField(
        key: ValueKey<ScheduleField>(field),
        canvas: true,
        showLabel: showLabel,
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
          18 + MediaQuery.textScalerOf(context).scale(16) * messageLines,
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
    box: PickerField(
      label: label,
      showLabel: showLabel,
      value: value,
      icon: icon,
      supportingText: hint,
      onPressed: onPressed,
    ),
  );

  bool get _listsInstallments =>
      _draft.asksAboutPast && _draft.listsInstallments;

  /// Asks what the SIP bought before today, one way or the other.
  List<Widget> _past() => <Widget>[
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 7,
      children: <Widget>[
        Text(
          'Units held so far'.tr(context),
          style: Theme.of(context).textTheme.labelMedium,
        ),
        SegmentedChoice<bool>(
          options: <bool, String>{
            false: 'Total units'.tr(context),
            true: 'Each installment'.tr(context),
          },
          selected: _draft.listsInstallments,
          onSelected: (bool each) =>
              _change(() => _draft.listsInstallments = each),
        ),
      ],
    ),
    if (!_draft.listsInstallments)
      _number(
        ScheduleField.totalUnits,
        'Total units held',
        placeholder: _example('412.35'),
        hint: 'Enter all units you hold today, including every installment up to {date}. Later ones are added automatically.'
            .tr(context)
            .replaceAll('{date}', _formatDate(_draft.lastInstallment)),
      ).box
    else if (_draft.asksForExistingUnits)
      _number(
        ScheduleField.existingUnits,
        'Existing units',
        placeholder: _example('0'),
        hint: _draft.lacksOldest
            ? 'Units from before the oldest listed installment. Use 0 if you had none.'
            : 'Units from before this SIP. Use 0 if you had none.',
        showLabel: true,
      ).box,
  ];

  /// The past installments one by one, and the ways to add more.
  List<Widget> _installments() {
    final TextStyle? quiet = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final List<SipLot> installments = _draft.installments;
    final int unlisted = _draft.unlistedDates.length;
    return <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: 12)),
      if (installments.isEmpty)
        SliverToBoxAdapter(
          child: DecoratedBox(
            decoration: scheduleBox(context, ScheduleType.sip),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
              child: Text(
                'Add each past installment with its date and amount. The closing price on that date is looked up for you.'
                    .tr(context),
                style: quiet,
              ),
            ),
          ),
        )
      else
        InstallmentList(
          installments: installments,
          currency: _draft.currency,
          latestPrice: _draft.latestPrice,
          onSelected: _editInstallment,
        ),
      if (installments.isNotEmpty && unlisted > 0)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 10, 15, 0),
            child: Text(
              (_draft.existingMayHoldNext
                      ? 'The installment of {date} is not on the list. If you paid it, add it or include its units in the existing units.'
                      : 'The installment of {date} is not on the list, so it does not count.')
                  .tr(context)
                  .replaceAll('{date}', _formatDate(_draft.nextUnlisted!)),
              style: quiet,
            ),
          ),
        ),
      SliverToBoxAdapter(
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: <Widget>[
            TextButton.icon(
              onPressed: _editInstallment,
              icon: const Icon(Icons.add, size: 18),
              label: Text('Add installment'.tr(context)),
            ),
            if (unlisted > 1)
              TextButton(
                onPressed: _draft.canAddScheduledInstallments
                    ? () => _change(_draft.addScheduledInstallments)
                    : null,
                child: Text(
                  'Add all {count} as scheduled'
                      .tr(context)
                      .replaceAll('{count}', '$unlisted'),
                ),
              ),
            if (installments.length > 1)
              TextButton(
                onPressed: () => _change(_draft.removeInstallments),
                child: Text('Remove all'.tr(context)),
              ),
            if (_draft.canRestoreInstallments)
              TextButton(
                onPressed: () => _change(_draft.restoreInstallments),
                child: Text('Undo'.tr(context)),
              ),
          ],
        ),
      ),
    ];
  }

  /// What the entries add up to: only what the user did not just type.
  List<Widget> _explanation(ScheduleValuation valuation) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final HoldingSchedule schedule = _draft.schedule!;
    final List<ScheduleFigure> figures = scheduleFigures(
      valuation,
      schedule,
      currency: _draft.currency,
      details: false,
      formatDate: _formatDate,
      localize: _localize,
    );
    return <Widget>[
      if (figures.isNotEmpty)
        DecoratedBox(
          decoration: scheduleBox(context, schedule.type),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: <Widget>[
                if (valuation.curvePoints.isNotEmpty) ...<Widget>[
                  ScheduleCurve(
                    schedule: schedule,
                    valuation: valuation,
                    today: _draft.today,
                  ),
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
      onOpened: _hideKeyboard,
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
    final bool largeText = usesLargeText(context);
    final Widget message = Text(
      'Past prices unavailable. Using the latest price for now.'.tr(context),
      style: theme.textTheme.bodySmall,
    );
    final Widget retry = TextButton(
      onPressed: onRetry,
      style: largeText
          ? TextButton.styleFrom(
              padding: EdgeInsets.zero,
              alignment: AlignmentDirectional.centerStart,
            )
          : null,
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
