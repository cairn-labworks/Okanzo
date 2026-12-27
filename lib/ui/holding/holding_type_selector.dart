import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../domain/model/holding_type.dart';
import '../../l10n/app_localizations.dart';
import '../components/form_components.dart';
import '../components/type_icons.dart';
import '../components/ui_components.dart';
import '../theme/app_material.dart';
import '../theme/app_style.dart';
import '../theme/colors.dart';
import '../theme/theme.dart';

/// Compact type selector covering all asset and liability categories.
class HoldingTypeSelector extends StatelessWidget {
  const HoldingTypeSelector({
    required this.selected,
    required this.onSelected,
    this.supportingText,
    this.canvas = false,
    this.enabled = true,
    super.key,
  });

  final HoldingType selected;
  final ValueChanged<HoldingType> onSelected;
  final String? supportingText;
  final bool canvas;
  final bool enabled;

  Future<void> _openSheet(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final HoldingType? chosen = await showHoldingTypePickerSheet(
      context,
      selected: selected,
    );
    if (chosen != null && context.mounted) onSelected(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final String label = selected.pickerLabel.tr(context);
    final IconData icon = selected.isAsset
        ? assetTypeIcon(selected.assetType!)
        : liabilityTypeIcon(selected.liabilityType!);
    return Tooltip(
      message: '${'Type'.tr(context)}: $label',
      child: PickerChip(
        buttonKey: const ValueKey<String>('holding-type-chip'),
        fieldLabel: canvas ? 'Type'.tr(context) : null,
        supportingText: canvas ? supportingText : null,
        icon: icon,
        label: label,
        onPressed: enabled ? () => _openSheet(context) : null,
      ),
    );
  }
}

Future<HoldingType?> showHoldingTypePickerSheet(
  BuildContext context, {
  required HoldingType selected,
}) {
  final ThemeData theme = Theme.of(context);
  final ColorScheme colors = theme.colorScheme;
  final bool glass = AppStyle.of(context).isGlass;
  const BorderRadius sheetRadius = BorderRadius.vertical(
    top: Radius.circular(shapeExtraLarge),
  );
  return showModalBottomSheet<HoldingType>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    barrierColor: appDialogBarrierColor(context),
    backgroundColor: glass ? Colors.transparent : colors.surfaceContainerLow,
    shape: glass
        ? const RoundedRectangleBorder(borderRadius: sheetRadius)
        : RoundedRectangleBorder(
            borderRadius: sheetRadius,
            side: BorderSide(color: canvasBoxBorderColor(colors)),
          ),
    builder: (BuildContext sheetContext) {
      final Widget content = _HoldingTypePickerSheet(selected: selected);
      if (!glass) return content;
      return ClipRRect(
        borderRadius: sheetRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Material(
            color: colors.surfaceContainerLow.withValues(alpha: .90),
            shape: RoundedRectangleBorder(
              borderRadius: sheetRadius,
              side: BorderSide(color: canvasBoxBorderColor(colors)),
            ),
            child: content,
          ),
        ),
      );
    },
  );
}

class _HoldingTypePickerSheet extends StatefulWidget {
  const _HoldingTypePickerSheet({required this.selected});

  final HoldingType selected;

  @override
  State<_HoldingTypePickerSheet> createState() =>
      _HoldingTypePickerSheetState();
}

class _HoldingTypePickerSheetState extends State<_HoldingTypePickerSheet> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _searchOpen = false;

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    final bool next = !_searchOpen;
    setState(() {
      _searchOpen = next;
      if (!next) _query.clear();
    });
    if (next) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchOpen) _searchFocus.requestFocus();
      });
    } else {
      _searchFocus.unfocus();
    }
  }

  bool _matches(
    BuildContext context,
    HoldingType option, {
    required List<String> sectionTerms,
  }) {
    final String query = _query.text.trim().toUpperCase();
    if (query.isEmpty) return true;
    if (option.pickerLabel.tr(context).toUpperCase().contains(query)) {
      return true;
    }
    if (option.pickerHint.tr(context).toUpperCase().contains(query)) {
      return true;
    }
    return sectionTerms.any(
      (String term) => term.toUpperCase().contains(query),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final FinanceColors finance = FinanceColors.of(context);
    final AppStyle style = AppStyle.of(context);
    final bool colorful = style.colorfulCategories;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.82;
    final String searchLabel = 'Search'.tr(context);
    final List<String> assetTerms = <String>[
      'Asset'.tr(context),
      'Assets'.tr(context),
    ];
    final List<String> liabilityTerms = <String>[
      'Liability'.tr(context),
      'Liabilities'.tr(context),
    ];
    final List<HoldingType> filteredAssets = <HoldingType>[
      for (final HoldingType option in HoldingType.assetTypes)
        if (_matches(context, option, sectionTerms: assetTerms)) option,
    ];
    final List<HoldingType> filteredLiabilities = <HoldingType>[
      for (final HoldingType option in HoldingType.liabilityTypes)
        if (_matches(context, option, sectionTerms: liabilityTerms)) option,
    ];
    final OutlineInputBorder searchBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: style.isEnhanced ? colors.outline : canvasBoxBorderColor(colors),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: const SizedBox(width: 32, height: 4),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Choose type'.tr(context),
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Asset or liability is detected automatically'.tr(
                            context,
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    key: const ValueKey<String>('picker-search-button'),
                    tooltip: searchLabel,
                    onPressed: _toggleSearch,
                    style: IconButton.styleFrom(
                      backgroundColor: _searchOpen
                          ? colors.secondaryContainer
                          : (style.isOledDark
                                ? colors.surfaceContainerHigh
                                : colors.surface),
                      foregroundColor: _searchOpen
                          ? colors.onSecondaryContainer
                          : colors.onSurfaceVariant,
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: Icon(
                      _searchOpen ? Icons.close : Icons.search,
                      size: 19,
                    ),
                  ),
                ],
              ),
            ),
            if (_searchOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                child: Semantics(
                  label: searchLabel,
                  child: TextField(
                    key: const ValueKey<String>('holding-type-search-field'),
                    controller: _query,
                    focusNode: _searchFocus,
                    onChanged: (_) => setState(() {}),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colors.onSurface,
                    ),
                    decoration: InputDecoration(
                      labelText: null,
                      hintText: searchLabel,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      prefixIcon: Icon(
                        Icons.search,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                      suffixIcon: _query.text.isEmpty
                          ? null
                          : IconButton(
                              key: const ValueKey<String>(
                                'picker-search-clear',
                              ),
                              tooltip: 'Clear filter'.tr(context),
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                _query.clear();
                                setState(() {});
                                _searchFocus.requestFocus();
                              },
                              icon: const Icon(Icons.close, size: 18),
                            ),
                      filled: true,
                      fillColor: style.isOledDark
                          ? colors.surfaceContainerHigh
                          : (theme.brightness == Brightness.dark
                                ? colors.surface
                                : colors.surfaceContainerLowest),
                      border: searchBorder,
                      enabledBorder: searchBorder,
                      focusedBorder: searchBorder.copyWith(
                        borderSide: BorderSide(
                          color: colors.primary,
                          width: 1.5,
                        ),
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
              ),
            Flexible(
              child: filteredAssets.isEmpty && filteredLiabilities.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
                      child: Text(
                        'No matching options.'.tr(context),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView(
                      key: const ValueKey<String>('holding-type-list'),
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 24),
                      children: <Widget>[
                        if (filteredAssets.isNotEmpty) ...<Widget>[
                          _TypeSectionHeader(
                            icon: Icons.trending_up,
                            accent: finance.positive,
                            label: 'Assets'.tr(context),
                          ),
                          for (final HoldingType option in filteredAssets)
                            _TypeOptionRow(
                              key: ValueKey<HoldingType>(option),
                              icon: assetTypeIcon(option.assetType!),
                              accent: colorful
                                  ? categoryColorAt(option.assetType!.index)
                                  : null,
                              label: option.pickerLabel.tr(context),
                              subtitle: option.pickerHint.tr(context),
                              selected: option == widget.selected,
                              onTap: () => Navigator.of(context).pop(option),
                            ),
                        ],
                        if (filteredAssets.isNotEmpty &&
                            filteredLiabilities.isNotEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 8,
                            ),
                            child: Divider(height: 1),
                          ),
                        if (filteredLiabilities.isNotEmpty) ...<Widget>[
                          _TypeSectionHeader(
                            icon: Icons.trending_down,
                            accent: finance.negative,
                            label: 'Liabilities'.tr(context),
                          ),
                          for (final HoldingType option in filteredLiabilities)
                            _TypeOptionRow(
                              key: ValueKey<HoldingType>(option),
                              icon: liabilityTypeIcon(option.liabilityType!),
                              accent: colorful
                                  ? categoryColorAt(
                                      option.liabilityType!.index + 5,
                                    )
                                  : null,
                              label: option.pickerLabel.tr(context),
                              subtitle: option.pickerHint.tr(context),
                              selected: option == widget.selected,
                              onTap: () => Navigator.of(context).pop(option),
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TypeSectionHeader extends StatelessWidget {
  const _TypeSectionHeader({
    required this.icon,
    required this.accent,
    required this.label,
  });

  final IconData icon;
  final Color accent;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 15, color: accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: accent, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _TypeOptionRow extends StatelessWidget {
  const _TypeOptionRow({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.accent,
    super.key,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        button: true,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 2,
          ),
          selected: selected,
          selectedTileColor: colors.primaryContainer.withValues(alpha: 0.45),
          leading: ExcludeSemantics(
            child: TypeAvatar(icon, accent: accent, size: 32),
          ),
          title: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          trailing: selected
              ? ExcludeSemantics(
                  child: Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: colors.primary,
                  ),
                )
              : null,
          onTap: onTap,
        ),
      ),
    );
  }
}
