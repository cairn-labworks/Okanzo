import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../data/repository/asset_repository.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/holding_schedule.dart';
import '../../domain/model/liability_type.dart';
import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../../util/result.dart';
import '../asset/asset_form_state.dart' show formatInput;
import '../components/form_components.dart';
import '../theme/theme.dart';
import 'schedule_figure_grid.dart';

/// Result returned by [ScheduleBuilderScreen].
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

/// Opens the dedicated Option 2 Schedule Builder Sheet as a full-height route.
Future<ScheduleBuilderResult?> showScheduleBuilderSheet(
  BuildContext context, {
  required bool isAsset,
  AssetType? assetType,
  LiabilityType? liabilityType,
  required String currency,
  required String baseAmountText,
  double baseUnits = 0.0,
  String? symbol,
  double? currentPrice,
  HoldingSchedule? initialSchedule,
  AssetRepository? assetRepository,
}) => Navigator.of(context).push<ScheduleBuilderResult>(
  MaterialPageRoute<ScheduleBuilderResult>(
    builder: (_) => ScheduleBuilderScreen(
      isAsset: isAsset,
      assetType: assetType,
      liabilityType: liabilityType,
      currency: currency,
      baseAmountText: baseAmountText,
      baseUnits: baseUnits,
      symbol: symbol,
      currentPrice: currentPrice,
      initialSchedule: initialSchedule,
      assetRepository: assetRepository,
    ),
  ),
);

/// Focused full-height Builder Sheet (Option 2) for configuring FD, RD, SIP,
/// or Loan EMI schedules with a live growth/payoff curve and real historical
/// SIP price syncing.
class ScheduleBuilderScreen extends StatefulWidget {
  const ScheduleBuilderScreen({
    required this.isAsset,
    this.assetType,
    this.liabilityType,
    required this.currency,
    required this.baseAmountText,
    this.baseUnits = 0.0,
    this.symbol,
    this.currentPrice,
    this.initialSchedule,
    this.assetRepository,
    super.key,
  });

  final bool isAsset;
  final AssetType? assetType;
  final LiabilityType? liabilityType;
  final String currency;
  final String baseAmountText;
  final double baseUnits;
  final String? symbol;
  final double? currentPrice;
  final HoldingSchedule? initialSchedule;
  final AssetRepository? assetRepository;

  @override
  State<ScheduleBuilderScreen> createState() => _ScheduleBuilderScreenState();
}

class _ScheduleBuilderScreenState extends State<ScheduleBuilderScreen> {
  late ScheduleType _type;
  late String _startDate;
  late CompoundingFrequency _compounding;
  late ScheduleFrequency _frequency;
  late DurationUnit _durationUnit;
  late LoanInputMode _loanInputMode;

  late final TextEditingController _amountCtrl;
  late final TextEditingController _rateCtrl;
  late final TextEditingController _durationCtrl;
  late final TextEditingController _sipAmountCtrl;
  late final TextEditingController _emiCtrl;

  List<SipLot> _sipLots = const <SipLot>[];
  String? _reconciledDate;
  double? _latestPrice;
  String? _resolvedAssetName;
  bool _syncingSip = false;
  String? _sipSyncNotice;
  int _sipSyncSeq = 0;

  bool get _isDeposit =>
      widget.isAsset && widget.assetType == AssetType.bankDeposit;
  bool get _isSip =>
      widget.isAsset &&
      (widget.assetType == AssetType.stock ||
          widget.assetType == AssetType.mutualFund);
  bool get _isLoan => !widget.isAsset;

  @override
  void initState() {
    super.initState();
    final HoldingSchedule? init = widget.initialSchedule;
    final String today = formatIsoDate(DateTime.now());
    _latestPrice = widget.currentPrice;

    if (_isDeposit) {
      _type = init?.type == ScheduleType.recurringDeposit
          ? ScheduleType.recurringDeposit
          : ScheduleType.fixedDeposit;
    } else if (_isSip) {
      _type = ScheduleType.sip;
    } else {
      _type = ScheduleType.loanEmi;
    }

    _startDate = init?.startDate ?? today;
    _compounding = init?.compounding ?? CompoundingFrequency.quarterly;
    _frequency = init?.frequency ?? ScheduleFrequency.monthly;
    _durationUnit = init?.durationUnit ?? DurationUnit.months;
    _loanInputMode = init?.loanInputMode ?? LoanInputMode.emi;
    _sipLots = init?.sipLots ?? const <SipLot>[];
    _reconciledDate = init?.reconciledDate;

    _amountCtrl = TextEditingController(text: widget.baseAmountText);
    _rateCtrl = TextEditingController(
      text: init?.annualRatePercent != null
          ? formatInput(init!.annualRatePercent!)
          : (_isLoan ? '8.5' : '7.25'),
    );
    _durationCtrl = TextEditingController(
      text: init?.durationValue != null
          ? '${init!.durationValue}'
          : (_isSip ? '' : (_isLoan ? '120' : '24')),
    );
    _sipAmountCtrl = TextEditingController(
      text: init?.contributionAmount != null
          ? formatInput(init!.contributionAmount!)
          : '',
    );
    _emiCtrl = TextEditingController(
      text: init?.emiAmount != null ? formatInput(init!.emiAmount!) : '',
    );

    // Pre-suggest a realistic EMI when opening Loan EMI builder for the first time
    // and principal is already entered.
    if (_isLoan && init == null && _emiCtrl.text.isEmpty) {
      final double principal = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
      if (principal > 0) {
        final double? est = ScheduleCalculator.computeEmiFromRate(
          principal: principal,
          annualRatePercent: 8.5,
          tenureMonths: 120,
        );
        if (est != null && est.isFinite) {
          _emiCtrl.text = _formatSuggestedEmi(est, widget.currency);
        }
      }
    }

    if (_isSip &&
        widget.assetRepository != null &&
        (widget.symbol?.trim().isNotEmpty ?? false) &&
        (double.tryParse(_sipAmountCtrl.text.trim()) ?? 0) > 0) {
      unawaited(_syncHistoricalSipPrices(silent: true));
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _rateCtrl.dispose();
    _durationCtrl.dispose();
    _sipAmountCtrl.dispose();
    _emiCtrl.dispose();
    super.dispose();
  }

  HoldingSchedule _buildDraftSchedule() {
    final int? duration = int.tryParse(_durationCtrl.text.trim());
    final double? rate = double.tryParse(_rateCtrl.text.trim());
    final double? sipAmount = double.tryParse(_sipAmountCtrl.text.trim());
    final double? emi = double.tryParse(_emiCtrl.text.trim());
    return HoldingSchedule(
      type: _type,
      startDate: _startDate,
      annualRatePercent:
          (_type == ScheduleType.fixedDeposit ||
              _type == ScheduleType.recurringDeposit ||
              (_type == ScheduleType.loanEmi &&
                  _loanInputMode == LoanInputMode.rate))
          ? rate
          : null,
      durationValue: duration != null && duration > 0 ? duration : null,
      durationUnit: _durationUnit,
      compounding: _compounding,
      frequency: _frequency,
      contributionAmount: _type == ScheduleType.sip ? sipAmount : null,
      reconciledDate: _type == ScheduleType.sip ? _reconciledDate : null,
      sipLots: _type == ScheduleType.sip ? _sipLots : const <SipLot>[],
      loanInputMode: _loanInputMode,
      emiAmount:
          _type == ScheduleType.loanEmi && _loanInputMode == LoanInputMode.emi
          ? emi
          : null,
    );
  }

  ScheduleValuation _evaluate(HoldingSchedule schedule) {
    final double baseAmt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    return switch (schedule.type) {
      ScheduleType.fixedDeposit => ScheduleCalculator.evaluateFixedDeposit(
        principal: baseAmt,
        schedule: schedule,
        includeCurve: true,
      ),
      ScheduleType.recurringDeposit =>
        ScheduleCalculator.evaluateRecurringDeposit(
          installmentAmount: baseAmt,
          schedule: schedule,
          includeCurve: true,
        ),
      ScheduleType.sip => ScheduleCalculator.evaluateSip(
        baseUnits: widget.baseUnits,
        currentPrice: _latestPrice,
        schedule: schedule,
        includeCurve: true,
      ),
      ScheduleType.loanEmi => ScheduleCalculator.evaluateLoanEmi(
        principal: baseAmt,
        schedule: schedule,
        includeCurve: true,
      ),
    };
  }

  String? _validate(HoldingSchedule schedule, ScheduleValuation valuation) {
    if (parseIsoDate(schedule.startDate) == null) {
      return 'Choose a valid date';
    }
    if (schedule.durationMonths != null &&
        schedule.durationMonths! > ScheduleCalculator.maxDurationMonths) {
      return _isLoan
          ? 'Tenure cannot exceed 100 years (1,200 months).'
          : 'Duration cannot exceed 100 years (1,200 months).';
    }
    switch (schedule.type) {
      case ScheduleType.fixedDeposit:
        final double principal = double.tryParse(_amountCtrl.text.trim()) ?? -1;
        if (principal <= 0) return 'Enter a deposit principal greater than 0';
        final double? rate = schedule.annualRatePercent;
        if (rate == null || !rate.isFinite || rate < 0 || rate > 100) {
          return 'Enter an interest rate between 0% and 100% p.a.';
        }
        if (_durationCtrl.text.trim().isNotEmpty &&
            (schedule.durationValue == null || schedule.durationValue! <= 0)) {
          return 'Enter a valid duration or leave blank';
        }
        if (valuation.hasError) return valuation.errorMessage;
        return null;
      case ScheduleType.recurringDeposit:
        final double inst = double.tryParse(_amountCtrl.text.trim()) ?? -1;
        if (inst <= 0) return 'Enter an installment amount greater than 0';
        final double? rate = schedule.annualRatePercent;
        if (rate == null || !rate.isFinite || rate < 0 || rate > 100) {
          return 'Enter an interest rate between 0% and 100% p.a.';
        }
        if (schedule.durationValue == null || schedule.durationValue! <= 0) {
          return 'Enter a duration for this recurring deposit';
        }
        if (valuation.hasError) return valuation.errorMessage;
        return null;
      case ScheduleType.sip:
        final double? sipAmt = schedule.contributionAmount;
        if (sipAmt == null || !sipAmt.isFinite || sipAmt <= 0) {
          return 'Enter a SIP contribution amount greater than 0';
        }
        if (_durationCtrl.text.trim().isNotEmpty &&
            (schedule.durationValue == null || schedule.durationValue! <= 0)) {
          return 'Enter a valid duration or leave blank';
        }
        if (valuation.hasError) return valuation.errorMessage;
        return null;
      case ScheduleType.loanEmi:
        final double principal = double.tryParse(_amountCtrl.text.trim()) ?? -1;
        if (principal <= 0) return 'Enter an outstanding principal';
        if (schedule.durationValue == null || schedule.durationValue! <= 0) {
          return 'Enter the remaining loan tenure';
        }
        if (valuation.hasError) return valuation.errorMessage;
        return null;
    }
  }

  String _formatSuggestedEmi(double emi, String currency) {
    if (!emi.isFinite || emi <= 0) return '0';
    final int digits = CurrencyUtil.fractionDigits(currency);
    final double factor = math.pow(10, digits).toDouble();
    final double ceiled = (emi * factor - 1e-9).ceilToDouble() / factor;
    return formatInput(ceiled);
  }

  Future<void> _syncHistoricalSipPrices({bool silent = false}) async {
    final AssetRepository? repo = widget.assetRepository;
    final String symbol = widget.symbol?.trim() ?? '';
    if (!_isSip || repo == null || symbol.isEmpty) return;
    final HoldingSchedule draft = _buildDraftSchedule();
    if ((draft.contributionAmount ?? 0) <= 0) return;
    final int seq = ++_sipSyncSeq;
    setState(() {
      _syncingSip = true;
      if (!silent) _sipSyncNotice = null;
    });
    final Result<SipPriceResolution> result = await repo.resolveSipSchedule(
      symbol: symbol,
      currency: widget.currency,
      schedule: draft,
      fallbackPrice: _latestPrice,
    );
    if (!mounted || seq != _sipSyncSeq) return;
    if (result.isSuccess) {
      setState(() {
        _syncingSip = false;
        _sipLots = result.value.schedule.sipLots;
        if (result.value.latestPrice != null) {
          _latestPrice = result.value.latestPrice;
        }
        if (result.value.name != null) {
          _resolvedAssetName = result.value.name;
        }
        _sipSyncNotice = _sipLots.isEmpty
            ? 'No past SIP cycles due yet.'.tr(context)
            : 'Synced historical close prices for {resolved} of {total} cycle(s).'
                  .tr(context)
                  .replaceAll(
                    '{resolved}',
                    '${_sipLots.where((SipLot l) => l.isHistorical).length}',
                  )
                  .replaceAll('{total}', '${_sipLots.length}');
      });
    } else {
      setState(() {
        _syncingSip = false;
        if (!silent) {
          _sipSyncNotice = result.isOffline
              ? 'Offline — using latest price until online refresh.'.tr(context)
              : result.errorMessage;
        }
      });
    }
  }

  Future<void> _pickStartDate() async {
    final DateTime initial = parseIsoDate(_startDate) ?? DateTime.now();
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(1990, 1, 1),
      lastDate: DateTime(now.year + 30, 12, 31),
    );
    if (picked == null || !mounted) return;
    final String nextIso = formatIsoDate(picked);
    if (nextIso == _startDate) return;
    setState(() {
      _startDate = nextIso;
      if (_isSip) {
        _sipLots = const <SipLot>[];
        _reconciledDate = null;
      }
    });
    if (_isSip) unawaited(_syncHistoricalSipPrices(silent: true));
  }

  void _toggleLoanInputMode() {
    final HoldingSchedule current = _buildDraftSchedule();
    final ScheduleValuation ev = _evaluate(current);
    setState(() {
      if (_loanInputMode == LoanInputMode.emi) {
        if (!ev.hasError && ev.annualRatePercent != null) {
          _rateCtrl.text = ev.annualRatePercent!.toStringAsFixed(2);
        }
        _loanInputMode = LoanInputMode.rate;
      } else {
        if (!ev.hasError && ev.monthlyEmi != null) {
          _emiCtrl.text = _formatSuggestedEmi(ev.monthlyEmi!, widget.currency);
        }
        _loanInputMode = LoanInputMode.emi;
      }
    });
  }

  Future<void> _apply() async {
    final HoldingSchedule draft = _buildDraftSchedule();
    final ScheduleValuation ev = _evaluate(draft);
    if (_validate(draft, ev) != null) return;
    // Resolve missing historical SIP lots before applying when online.
    HoldingSchedule finalSchedule = draft;
    if (_isSip &&
        widget.assetRepository != null &&
        (widget.symbol?.trim().isNotEmpty ?? false) &&
        ev.estimatedCycleCount > 0 &&
        !_syncingSip) {
      await _syncHistoricalSipPrices(silent: true);
      if (!mounted) return;
      finalSchedule = _buildDraftSchedule();
    }
    Navigator.of(context).pop(
      ScheduleBuilderResult.saved(
        finalSchedule,
        updatedAmountText: _isSip ? null : _amountCtrl.text.trim(),
        resolvedLatestPrice: _latestPrice,
        resolvedAssetName: _resolvedAssetName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final HoldingSchedule draft = _buildDraftSchedule();
    final ScheduleValuation ev = _evaluate(draft);
    final String? validationError = _validate(draft, ev);
    final bool isLiab = _isLoan;
    final Color tone = isLiab ? finance.negative : colors.primary;

    final String title = _isDeposit
        ? 'Deposit schedule'.tr(context)
        : _isSip
        ? 'SIP schedule'.tr(context)
        : 'Loan EMI schedule'.tr(context);
    final String eyebrow = _isDeposit
        ? 'BANK / DEPOSIT · OPTIONAL'.tr(context)
        : _isSip
        ? '${(widget.assetType?.displayName ?? 'Stock').tr(context)} · ${'OPTIONAL'.tr(context)}'
              .toUpperCase()
        : '${(widget.liabilityType?.displayName ?? 'Loan').tr(context)} · ${'OPTIONAL'.tr(context)}'
              .toUpperCase();

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(24, 12, 24, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (validationError != null) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      validationError.tr(context),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                ],
                FilledButton(
                  key: const ValueKey<String>('apply-schedule-button'),
                  onPressed: validationError == null && !_syncingSip
                      ? _apply
                      : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                  child: Text('Apply schedule'.tr(context)),
                ),
                if (widget.initialSchedule != null) ...<Widget>[
                  const SizedBox(height: 4),
                  TextButton(
                    key: const ValueKey<String>('remove-schedule-button'),
                    onPressed: () =>
                        Navigator.of(context)
                            .pop(const ScheduleBuilderResult.removed()),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.onSurfaceVariant,
                      minimumSize: const Size(double.infinity, 44),
                    ),
                    child: Text(
                      'Remove schedule (use manual value)'.tr(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        children: <Widget>[
          Text(
            eyebrow,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.35,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _ScheduleHeroCard(
            schedule: draft,
            valuation: ev,
            currency: widget.currency,
            isLiability: isLiab,
            syncingSip: _syncingSip,
          ),
          const SizedBox(height: 18),
          if (_isDeposit) ...<Widget>[
            _SegmentedModeBar<ScheduleType>(
              options: <(ScheduleType, String)>[
                (ScheduleType.fixedDeposit, 'Fixed deposit (FD)'.tr(context)),
                (ScheduleType.recurringDeposit, 'Recurring (RD)'.tr(context)),
              ],
              selected: _type,
              accent: tone,
              onSelected: (ScheduleType next) {
                setState(() => _type = next);
              },
            ),
            const SizedBox(height: 16),
          ],
          if (!_isSip) ...<Widget>[
            LabeledTextField(
              canvas: true,
              controller: _amountCtrl,
              label: switch (_type) {
                ScheduleType.fixedDeposit =>
                  'Deposit principal ({currency})'
                      .tr(context)
                      .replaceAll('{currency}', widget.currency),
                ScheduleType.recurringDeposit =>
                  'Installment amount ({currency})'
                      .tr(context)
                      .replaceAll('{currency}', widget.currency),
                _ =>
                  'Outstanding principal ({currency})'
                      .tr(context)
                      .replaceAll('{currency}', widget.currency),
              },
              placeholder: '0.00',
              prefix: CurrencyUtil.symbol(widget.currency),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              supportingText: switch (_type) {
                ScheduleType.fixedDeposit =>
                  'Initial one-time deposit amount'.tr(context),
                ScheduleType.recurringDeposit => switch (_frequency) {
                  ScheduleFrequency.monthly => 'Paid monthly'.tr(context),
                  ScheduleFrequency.quarterly => 'Paid quarterly'.tr(context),
                  ScheduleFrequency.weekly => 'Paid weekly'.tr(context),
                  ScheduleFrequency.biweekly => 'Paid every 2 weeks'.tr(
                    context,
                  ),
                },
                _ => 'Balance as of the start date below'.tr(context),
              },
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
          ],
          if (_isDeposit) ..._buildDepositFields(context, tone),
          if (_isSip) ..._buildSipFields(context, draft, ev, tone),
          if (_isLoan) ..._buildLoanFields(context, ev, tone),
        ],
      ),
    );
  }

  List<Widget> _buildDepositFields(BuildContext context, Color tone) =>
      <Widget>[
        FormFieldPair(
          first: LabeledTextField(
            canvas: true,
            controller: _rateCtrl,
            label: 'Interest (% p.a.)'.tr(context),
            placeholder: 'e.g. 7.25',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
          ),
          second: _DurationInputField(
            controller: _durationCtrl,
            label: _type == ScheduleType.fixedDeposit
                ? 'Duration (optional)'.tr(context)
                : 'Duration'.tr(context),
            unit: _durationUnit,
            accent: tone,
            onUnitChanged: (DurationUnit u) =>
                setState(() => _durationUnit = u),
            onChanged: () => setState(() {}),
          ),
        ),
        const SizedBox(height: 12),
        FormFieldPair(
          first: _DatePickerField(
            label: _type == ScheduleType.fixedDeposit
                ? 'Deposit date'.tr(context)
                : 'First deposit date'.tr(context),
            isoDate: _startDate,
            onTap: _pickStartDate,
          ),
          second: _type == ScheduleType.recurringDeposit
              ? _DropdownChipField<ScheduleFrequency>(
                  label: 'Frequency'.tr(context),
                  selected: _frequency,
                  options: ScheduleFrequency.values,
                  labelOf: (ScheduleFrequency f) => f.label.tr(context),
                  onSelected: (ScheduleFrequency f) =>
                      setState(() => _frequency = f),
                )
              : _DropdownChipField<CompoundingFrequency>(
                  label: 'Compounding'.tr(context),
                  selected: _compounding,
                  options: CompoundingFrequency.values,
                  labelOf: (CompoundingFrequency c) => c.label.tr(context),
                  onSelected: (CompoundingFrequency c) =>
                      setState(() => _compounding = c),
                ),
        ),
        if (_type == ScheduleType.recurringDeposit) ...<Widget>[
          const SizedBox(height: 12),
          _DropdownChipField<CompoundingFrequency>(
            label: 'Compounding'.tr(context),
            selected: _compounding,
            options: CompoundingFrequency.values,
            labelOf: (CompoundingFrequency c) => c.label.tr(context),
            onSelected: (CompoundingFrequency c) =>
                setState(() => _compounding = c),
          ),
        ],
      ];

  List<Widget> _buildSipFields(
    BuildContext context,
    HoldingSchedule draft,
    ScheduleValuation ev,
    Color tone,
  ) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool hasSymbol = widget.symbol?.trim().isNotEmpty ?? false;
    return <Widget>[
      FormFieldPair(
        first: LabeledTextField(
          canvas: true,
          controller: _sipAmountCtrl,
          label: 'SIP amount ({currency})'
              .tr(context)
              .replaceAll('{currency}', widget.currency),
          placeholder: 'e.g. 15000',
          prefix: CurrencyUtil.symbol(widget.currency),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() => _sipLots = const <SipLot>[]),
        ),
        second: _DropdownChipField<ScheduleFrequency>(
          label: 'Frequency'.tr(context),
          selected: _frequency,
          options: ScheduleFrequency.values,
          labelOf: (ScheduleFrequency f) => f.label.tr(context),
          onSelected: (ScheduleFrequency f) {
            if (f == _frequency) return;
            setState(() {
              _frequency = f;
              _sipLots = const <SipLot>[];
              _reconciledDate = null;
            });
            unawaited(_syncHistoricalSipPrices(silent: true));
          },
        ),
      ),
      const SizedBox(height: 12),
      FormFieldPair(
        first: _DatePickerField(
          label: 'SIP start date'.tr(context),
          isoDate: _startDate,
          onTap: _pickStartDate,
        ),
        second: _DurationInputField(
          controller: _durationCtrl,
          label: 'Duration (optional)'.tr(context),
          unit: _durationUnit,
          accent: tone,
          placeholder: 'Ongoing'.tr(context),
          onUnitChanged: (DurationUnit u) => setState(() => _durationUnit = u),
          onChanged: () => setState(() {}),
        ),
      ),
      if (_reconciledDate != null) ...<Widget>[
        const SizedBox(height: 10),
        DecoratedBox(
          key: const ValueKey<String>('sip-reconciled-banner'),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Reconciled on {date} — earlier cycles are included in your base units.'
                        .tr(context)
                        .replaceAll('{date}', () {
                          final DateTime? d = parseIsoDate(_reconciledDate);
                          if (d == null) return _reconciledDate!;
                          final String locale = Localizations.localeOf(context)
                              .toLanguageTag();
                          return DateFormat.yMMMd(locale)
                              .format(DateTime(d.year, d.month, d.day));
                        }()),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey<String>('clear-sip-reconciled-button'),
                  onPressed: () {
                    setState(() {
                      _reconciledDate = null;
                      _sipLots = const <SipLot>[];
                    });
                    unawaited(_syncHistoricalSipPrices(silent: true));
                  },
                  child: Text('Reset'.tr(context)),
                ),
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 12),
      if (hasSymbol && widget.assetRepository != null) ...<Widget>[
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: const ValueKey<String>('sync-sip-history-button'),
            onPressed: _syncingSip
                ? null
                : () => unawaited(_syncHistoricalSipPrices()),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            icon: _syncingSip
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.history, size: 18),
            label: Text(
              (_syncingSip
                      ? 'Fetching historical SIP prices...'
                      : 'Fetch historical SIP prices')
                  .tr(context),
            ),
          ),
        ),
        if (_sipSyncNotice != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            _sipSyncNotice!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 8),
      ],
      Text(
        'Each SIP installment buys units at that cycle’s historical closing price, then values total accumulated units at today’s market price. Reconcile anytime with your broker statement.'
            .tr(context),
        style: theme.textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
          height: 1.45,
        ),
      ),
    ];
  }

  List<Widget> _buildLoanFields(
    BuildContext context,
    ScheduleValuation ev,
    Color tone,
  ) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool isRateMode = _loanInputMode == LoanInputMode.rate;
    final String derivedValue = ev.hasError
        ? '—'
        : isRateMode
        ? CurrencyUtil.format(ev.monthlyEmi ?? 0, widget.currency)
        : '${(ev.annualRatePercent ?? 0).toStringAsFixed(2)}%';

    return <Widget>[
      Row(
        children: <Widget>[
          Expanded(
            child: Text(
              (isRateMode
                      ? 'Enter rate & tenure → EMI calculated'
                      : 'Enter EMI & tenure → rate implied')
                  .tr(context),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(
            key: const ValueKey<String>('toggle-loan-input-mode'),
            onPressed: _toggleLoanInputMode,
            style: TextButton.styleFrom(
              foregroundColor: tone,
              minimumSize: const Size(44, 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Text(
              (isRateMode ? 'Enter EMI instead' : 'Enter rate instead').tr(
                context,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      FormFieldPair(
        first: isRateMode
            ? LabeledTextField(
                canvas: true,
                controller: _rateCtrl,
                label: 'Interest (% p.a.)'.tr(context),
                placeholder: 'e.g. 8.5',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
              )
            : LabeledTextField(
                canvas: true,
                controller: _emiCtrl,
                label: 'Monthly EMI ({currency})'
                    .tr(context)
                    .replaceAll('{currency}', widget.currency),
                placeholder: 'e.g. 34500',
                prefix: CurrencyUtil.symbol(widget.currency),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
        second: _DurationInputField(
          controller: _durationCtrl,
          label: 'Outstanding tenure'.tr(context),
          unit: _durationUnit,
          accent: tone,
          onUnitChanged: (DurationUnit u) => setState(() => _durationUnit = u),
          onChanged: () => setState(() {}),
        ),
      ),
      const SizedBox(height: 12),
      FormFieldPair(
        first: _DatePickerField(
          label: 'Principal as-of date'.tr(context),
          isoDate: _startDate,
          supportingText: 'EMIs after this date reduce balance'.tr(context),
          onTap: _pickStartDate,
        ),
        second: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              (isRateMode ? 'Calculated EMI' : 'Implied rate').tr(context),
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 7),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 14,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      (isRateMode ? 'Per month' : 'Effective p.a.').tr(context),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      derivedValue,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ];
  }
}

class _ScheduleHeroCard extends StatelessWidget {
  const _ScheduleHeroCard({
    required this.schedule,
    required this.valuation,
    required this.currency,
    required this.isLiability,
    this.syncingSip = false,
  });

  final HoldingSchedule schedule;
  final ScheduleValuation valuation;
  final String currency;
  final bool isLiability;
  final bool syncingSip;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final Color accent = isLiability ? finance.negative : colors.primary;

    if (valuation.hasError) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.errorContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.error.withValues(alpha: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.info_outline, size: 18, color: colors.error),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  valuation.errorMessage!.tr(context),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurface,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final String locale = Localizations.localeOf(context).toLanguageTag();
    String fmtDate(String? iso) {
      final DateTime? parsed = parseIsoDate(iso);
      if (parsed == null) return '—';
      return DateFormat.yMMMd(locale)
          .format(DateTime(parsed.year, parsed.month, parsed.day));
    }

    final String headlineLabel;
    final String headlineValue;
    final List<(String, String, Color?)> metrics;
    String? startLabel;
    String? endLabel;

    switch (schedule.type) {
      case ScheduleType.fixedDeposit:
        headlineLabel = valuation.isCompleted
            ? 'Maturity value (matured)'.tr(context)
            : 'Accrued value today'.tr(context);
        headlineValue = CurrencyUtil.format(valuation.currentValue, currency);
        metrics = <(String, String, Color?)>[
          (
            'Principal'.tr(context),
            CurrencyUtil.format(valuation.principalOrInvested, currency),
            null,
          ),
          (
            'Interest accrued'.tr(context),
            '+${CurrencyUtil.format(valuation.interestOrGain, currency)}',
            finance.positive,
          ),
          (
            valuation.maturityOrPayoffDate != null
                ? '${'Matures'.tr(context)} ${fmtDate(valuation.maturityOrPayoffDate)}'
                : '1Y projected'.tr(context),
            CurrencyUtil.format(
              valuation.maturityValue ?? valuation.currentValue,
              currency,
            ),
            null,
          ),
          (
            'Compounding'.tr(context),
            '${schedule.compounding.label.tr(context)} · ${formatInput(valuation.annualRatePercent ?? 0)}%',
            null,
          ),
        ];
        startLabel = fmtDate(schedule.startDate);
        endLabel = valuation.maturityOrPayoffDate != null
            ? fmtDate(valuation.maturityOrPayoffDate)
            : 'Open-ended'.tr(context);
      case ScheduleType.recurringDeposit:
        headlineLabel = valuation.isCompleted
            ? 'Maturity value (matured)'.tr(context)
            : 'Accrued RD value today'.tr(context);
        headlineValue = CurrencyUtil.format(valuation.currentValue, currency);
        final String countStr = valuation.totalCount != null
            ? '${valuation.completedCount}/${valuation.totalCount}'
            : '${valuation.completedCount}';
        metrics = <(String, String, Color?)>[
          (
            'Deposited so far'.tr(context),
            '${CurrencyUtil.format(valuation.principalOrInvested, currency)} ($countStr)',
            null,
          ),
          (
            'Interest accrued'.tr(context),
            '+${CurrencyUtil.format(valuation.interestOrGain, currency)}',
            finance.positive,
          ),
          (
            valuation.maturityOrPayoffDate != null
                ? '${'Matures'.tr(context)} ${fmtDate(valuation.maturityOrPayoffDate)}'
                : 'Next deposit'.tr(context),
            valuation.maturityValue != null
                ? CurrencyUtil.format(valuation.maturityValue!, currency)
                : fmtDate(valuation.nextEventDate),
            null,
          ),
          (
            'Rate & comp.'.tr(context),
            '${formatInput(valuation.annualRatePercent ?? 0)}% · ${schedule.compounding.label.tr(context)}',
            null,
          ),
        ];
        startLabel = fmtDate(schedule.startDate);
        endLabel = valuation.maturityOrPayoffDate != null
            ? fmtDate(valuation.maturityOrPayoffDate)
            : 'Ongoing'.tr(context);
      case ScheduleType.sip:
        final bool hasMarket = valuation.sipMarketValue != null;
        headlineLabel = hasMarket
            ? 'Est. total market value'.tr(context)
            : 'SIP invested so far'.tr(context);
        headlineValue = CurrencyUtil.format(
          hasMarket ? valuation.currentValue : valuation.principalOrInvested,
          currency,
        );
        final double gain = valuation.interestOrGain;
        final String gainSign = gain >= 0 ? '+' : '-';
        final String gainPctText = valuation.gainPercent != null
            ? ' ($gainSign${valuation.gainPercent!.abs().toStringAsFixed(1)}%)'
            : '';
        metrics = <(String, String, Color?)>[
          (
            'SIP invested'.tr(context),
            '${CurrencyUtil.format(valuation.principalOrInvested, currency)} (${valuation.completedCount})',
            null,
          ),
          (
            'SIP market value'.tr(context),
            hasMarket
                ? CurrencyUtil.format(valuation.sipMarketValue!, currency)
                : 'Quote pending'.tr(context),
            null,
          ),
          (
            'SIP gain / loss'.tr(context),
            hasMarket
                ? '$gainSign${CurrencyUtil.format(gain.abs(), currency)}$gainPctText'
                : '—',
            hasMarket
                ? (gain >= 0 ? finance.positive : finance.negative)
                : null,
          ),
          (
            'SIP units / avg'.tr(context),
            valuation.sipUnits > 0
                ? '+${valuation.sipUnits.toStringAsFixed(2)} · ${valuation.averageBuyPrice != null ? CurrencyUtil.format(valuation.averageBuyPrice!, currency) : ''}'
                : '0',
            null,
          ),
        ];
        startLabel = fmtDate(schedule.startDate);
        endLabel = valuation.totalCount != null
            ? '${valuation.totalCount} ${'cycles'.tr(context)}'
            : 'Ongoing'.tr(context);
      case ScheduleType.loanEmi:
        headlineLabel = valuation.isCompleted
            ? 'Balance today (paid off)'.tr(context)
            : 'Remaining principal today'.tr(context);
        headlineValue = CurrencyUtil.format(valuation.currentValue, currency);
        metrics = <(String, String, Color?)>[
          (
            'Principal paid down'.tr(context),
            '↓ ${CurrencyUtil.format(valuation.principalPaid, currency)} (${valuation.completedCount}/${valuation.totalCount ?? 0})',
            finance.positive,
          ),
          (
            'Implied interest'.tr(context),
            '${(valuation.annualRatePercent ?? 0).toStringAsFixed(2)}% p.a. · ${CurrencyUtil.format(valuation.monthlyEmi ?? 0, currency)}/mo',
            null,
          ),
          (
            'Next EMI split'.tr(context),
            valuation.isCompleted
                ? 'Loan cleared'.tr(context)
                : '${CurrencyUtil.format(valuation.nextPrincipal, currency)} ${'prin'.tr(context)} · ${CurrencyUtil.format(valuation.nextInterest, currency)} ${'int'.tr(context)}',
            null,
          ),
          (
            'Est. payoff'.tr(context),
            fmtDate(valuation.maturityOrPayoffDate),
            null,
          ),
        ];
        startLabel =
            '${'Start'.tr(context)} · ${CurrencyUtil.format(valuation.principalOrInvested, currency)}';
        endLabel =
            '${'Payoff'.tr(context)} · ${fmtDate(valuation.maturityOrPayoffDate)}';
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isLiability
              ? Color.lerp(colors.outlineVariant, finance.negative, 0.3)!
              : colors.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Expanded(
                  child: Text(
                    headlineLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  headlineValue,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: accent,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
            if (schedule.type == ScheduleType.sip) ...<Widget>[
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Icon(
                    syncingSip
                        ? Icons.sync
                        : valuation.usesHistoricalSipPricing
                        ? Icons.verified_outlined
                        : Icons.info_outline,
                    size: 13,
                    color: valuation.usesHistoricalSipPricing
                        ? finance.positive
                        : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      syncingSip
                          ? 'Fetching historical closing prices...'.tr(context)
                          : valuation.usesHistoricalSipPricing
                          ? 'Priced from historical cycle-date closes'.tr(
                              context,
                            )
                          : valuation.historicalCycleCount > 0
                          ? '{historical} historical · {estimated} estimated'
                                .tr(context)
                                .replaceAll(
                                  '{historical}',
                                  '${valuation.historicalCycleCount}',
                                )
                                .replaceAll(
                                  '{estimated}',
                                  '${valuation.estimatedCycleCount}',
                                )
                          : 'Using latest price until historical closes sync'
                                .tr(context),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (valuation.curvePoints.length >= 2) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                height: 76,
                child: CustomPaint(
                  painter: _ScheduleCurvePainter(
                    points: valuation.curvePoints,
                    todayFraction: valuation.todayFraction,
                    todayValue: valuation.currentValue,
                    lineColor: accent,
                    gridColor: colors.outlineVariant,
                    surfaceColor: colors.surfaceContainerLow,
                  ),
                ),
              ),
            ],
            if (valuation.progress != null) ...<Widget>[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: ColoredBox(
                  color: colors.surfaceContainerHigh,
                  child: SizedBox(
                    height: 6,
                    child: FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: valuation.progress!.clamp(0.0, 1.0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      startLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '${(valuation.progress! * 100).round()}%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      endLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Divider(height: 1, color: colors.outlineVariant),
            const SizedBox(height: 10),
            ScheduleFigureGrid(metrics: metrics),
          ],
        ),
      ),
    );
  }
}

class _SegmentedModeBar<T> extends StatelessWidget {
  const _SegmentedModeBar({
    required this.options,
    required this.selected,
    required this.accent,
    required this.onSelected,
  });

  final List<(T, String)> options;
  final T selected;
  final Color accent;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: <Widget>[
            for (final (T value, String label) in options)
              Expanded(
                child: Semantics(
                  selected: value == selected,
                  button: true,
                  child: InkWell(
                    onTap: () => onSelected(value),
                    borderRadius: BorderRadius.circular(9.5),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 42),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: value == selected
                            ? accent.withValues(alpha: 0.18)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9.5),
                      ),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: value == selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: value == selected
                              ? accent
                              : colors.onSurfaceVariant,
                        ),
                      ),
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

class _DurationInputField extends StatelessWidget {
  const _DurationInputField({
    required this.controller,
    required this.label,
    required this.unit,
    required this.accent,
    required this.onUnitChanged,
    required this.onChanged,
    this.placeholder = 'e.g. 24',
  });

  final TextEditingController controller;
  final String label;
  final DurationUnit unit;
  final Color accent;
  final ValueChanged<DurationUnit> onUnitChanged;
  final VoidCallback onChanged;
  final String placeholder;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 7),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                onChanged: (_) => onChanged(),
                decoration: InputDecoration(
                  hintText: placeholder,
                  filled: true,
                  fillColor: colors.surfaceContainerLow,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 14,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.outline),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: colors.outline),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.outline),
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (final DurationUnit option in DurationUnit.values)
                      InkWell(
                        onTap: () => onUnitChanged(option),
                        borderRadius: BorderRadius.circular(7),
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 40,
                          ),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: option == unit
                                ? accent.withValues(alpha: 0.18)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            option.shortLabel.tr(context),
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: option == unit
                                  ? accent
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DatePickerField extends StatelessWidget {
  const _DatePickerField({
    required this.label,
    required this.isoDate,
    required this.onTap,
    this.supportingText,
  });

  final String label;
  final String isoDate;
  final VoidCallback onTap;
  final String? supportingText;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final DateTime? parsed = parseIsoDate(isoDate);
    final String display = parsed != null
        ? DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
              .format(DateTime(parsed.year, parsed.month, parsed.day))
        : isoDate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 7),
        Material(
          color: colors.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: colors.outline),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        display,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.calendar_today_outlined,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (supportingText != null) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            supportingText!,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _DropdownChipField<T> extends StatelessWidget {
  const _DropdownChipField({
    required this.label,
    required this.selected,
    required this.options,
    required this.labelOf,
    required this.onSelected,
  });

  final String label;
  final T selected;
  final List<T> options;
  final String Function(T) labelOf;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 7),
        DropdownButtonFormField<T>(
          initialValue: selected,
          isExpanded: true,
          decoration: InputDecoration(
            filled: true,
            fillColor: colors.surfaceContainerLow,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colors.outline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colors.outline),
            ),
          ),
          items: <DropdownMenuItem<T>>[
            for (final T option in options)
              DropdownMenuItem<T>(
                value: option,
                child: Text(labelOf(option), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (T? next) {
            if (next != null) onSelected(next);
          },
        ),
      ],
    );
  }
}

class _ScheduleCurvePainter extends CustomPainter {
  const _ScheduleCurvePainter({
    required this.points,
    required this.todayFraction,
    required this.todayValue,
    required this.lineColor,
    required this.gridColor,
    required this.surfaceColor,
  });

  final List<CurvePoint> points;
  final double todayFraction;
  final double todayValue;
  final Color lineColor;
  final Color gridColor;
  final Color surfaceColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2 || size.width <= 0 || size.height <= 0) return;
    const double padX = 6;
    const double padY = 8;
    final double plotW = size.width - padX * 2;
    final double plotH = size.height - padY * 2;

    double minV = 0.0;
    double maxV = todayValue;
    for (final CurvePoint p in points) {
      if (p.value < minV) minV = p.value;
      if (p.value > maxV) maxV = p.value;
    }
    if ((maxV - minV).abs() < 1) maxV = minV + 100;

    Offset mapPoint(double frac, double val) => Offset(
      padX + frac.clamp(0.0, 1.0) * plotW,
      padY + plotH - ((val - minV) / (maxV - minV)) * plotH,
    );

    final Paint baseLine = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(padX, size.height - padY),
      Offset(size.width - padX, size.height - padY),
      baseLine,
    );

    final List<Offset> coords = <Offset>[
      for (final CurvePoint p in points) mapPoint(p.fraction, p.value),
    ];

    final Path linePath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (int i = 0; i < coords.length - 1; i++) {
      final Offset p0 = coords[i];
      final Offset p1 = coords[i + 1];
      final double cx = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }

    final Path fillPath = Path.from(linePath)
      ..lineTo(coords.last.dx, size.height - padY)
      ..lineTo(coords.first.dx, size.height - padY)
      ..close();

    final Paint fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          lineColor.withValues(alpha: 0.22),
          lineColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, padY, size.width, plotH));
    canvas.drawPath(fillPath, fillPaint);

    final Paint strokePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);

    final Offset todayOffset = mapPoint(todayFraction, todayValue);
    final Paint dashPaint = Paint()
      ..color = lineColor.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    for (double y = padY; y < size.height - padY; y += 6) {
      canvas.drawLine(
        Offset(todayOffset.dx, y),
        Offset(todayOffset.dx, math.min(y + 3, size.height - padY)),
        dashPaint,
      );
    }
    canvas.drawCircle(
      todayOffset,
      7,
      Paint()..color = lineColor.withValues(alpha: 0.22),
    );
    canvas.drawCircle(todayOffset, 3.8, Paint()..color = lineColor);
    canvas.drawCircle(
      todayOffset,
      3.8,
      Paint()
        ..color = surfaceColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(_ScheduleCurvePainter oldDelegate) =>
      oldDelegate.todayFraction != todayFraction ||
      oldDelegate.todayValue != todayValue ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.points != points;
}
