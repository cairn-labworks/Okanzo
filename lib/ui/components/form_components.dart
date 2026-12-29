import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../util/currency_util.dart';
import '../asset/asset_form_state.dart' show filterDecimal;
import '../theme/motion.dart';
import '../theme/app_material.dart';
import '../theme/app_style.dart';
import 'type_icons.dart';

const EdgeInsets _editorFieldPadding = EdgeInsets.only(top: 24, bottom: 4);

/// Tonal border for Canvas panels. Editable field boundaries use
/// [ColorScheme.outline] instead.
Color canvasBoxBorderColor(ColorScheme colors) {
  if (colors.outlineVariant == const Color(0xFF2A3934)) {
    return const Color(0xFF3B5446);
  }
  if (colors.outlineVariant == const Color(0xFFDFD9CC)) {
    return const Color(0xFFC9C2B2);
  }
  if (colors.outlineVariant == const Color(0xFFD1DCCE)) {
    return const Color(0xFFC5D3C0);
  }
  return Color.lerp(
    colors.outlineVariant,
    colors.outline,
    colors.brightness == Brightness.dark ? 0.24 : 0.16,
  )!;
}

/// Where text starts in an outlined text field: its padding of 13, and 4 that
/// Material adds.
const double _canvasTextInset = 17;

Color _canvasFieldFill(BuildContext context) {
  final ColorScheme colors = Theme.of(context).colorScheme;
  final AppStyle style = AppStyle.of(context);
  if (style.isGlass) {
    return colors.surfaceContainerLowest.withValues(alpha: .65);
  }
  return style.isEnhanced
      ? colors.surfaceContainerLowest
      : colors.surfaceContainerLow;
}

class _CanvasFieldLabel extends StatelessWidget {
  const _CanvasFieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.labelMedium?.copyWith(
        color: theme.colorScheme.onSurface,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}

/// One line of text that takes up its full height and shrinks to fit the width,
/// so that a long date or hint is never cut off.
class _FittedLine extends StatelessWidget {
  const _FittedLine(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => SizedBox(
    height:
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Text(text, maxLines: 1, style: style),
    ),
  );
}

/// Shared field with optional Canvas outlines and amount emphasis.
class LabeledTextField extends StatelessWidget {
  const LabeledTextField({
    required this.controller,
    required this.label,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
    this.focusNode,
    this.autofocus = false,
    this.placeholder,
    this.prefix,
    this.suffix,
    this.singleLine = true,
    this.keyboardType,
    this.supportingText,
    this.isError = false,
    this.prominent = false,
    this.prominentColor,
    this.maxLength,
    this.canvas = false,
    this.showLabel = true,
    this.inputFormatters,
    this.trailing,
    this.scrollPadding = const EdgeInsets.all(20),
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;
  final FocusNode? focusNode;
  final bool autofocus;
  final String? placeholder;
  final String? prefix;
  final String? suffix;
  final bool singleLine;
  final TextInputType? keyboardType;
  final String? supportingText;
  final bool isError;
  final bool prominent;
  final Color? prominentColor;
  final int? maxLength;
  final bool canvas;
  final bool showLabel;
  final List<TextInputFormatter>? inputFormatters;

  /// A control inside the end of a [canvas] field, such as a menu of units.
  final Widget? trailing;

  /// What to keep in view around the cursor of a [canvas] field.
  final EdgeInsets scrollPadding;

  static final List<TextInputFormatter> _decimalFormatters =
      <TextInputFormatter>[
        TextInputFormatter.withFunction((
          TextEditingValue oldValue,
          TextEditingValue newValue,
        ) {
          final String filtered = filterDecimal(newValue.text);
          if (filtered == newValue.text) return newValue;
          final int cursor = newValue.selection.extentOffset.clamp(
            0,
            newValue.text.length,
          );
          final int filteredCursor = filterDecimal(
            newValue.text.substring(0, cursor),
          ).length;
          return TextEditingValue(
            text: filtered,
            selection: TextSelection.collapsed(offset: filteredCursor),
          );
        }),
      ];

  @override
  Widget build(BuildContext context) {
    final List<TextInputFormatter>? effectiveFormatters =
        inputFormatters ??
        (keyboardType == const TextInputType.numberWithOptions(decimal: true)
            ? _decimalFormatters
            : null);
    final Color effectiveProminentColor =
        prominentColor ?? Theme.of(context).colorScheme.primary;
    final Widget field = TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: textInputAction,
      maxLines: singleLine ? 1 : null,
      maxLength: maxLength,
      keyboardType: keyboardType,
      style: prominent
          ? Theme.of(context).textTheme.displaySmall
                ?.copyWith(color: effectiveProminentColor)
          : Theme.of(context).textTheme.bodyLarge,
      inputFormatters: effectiveFormatters,
      decoration: InputDecoration(
        border: prominent ? InputBorder.none : null,
        enabledBorder: prominent ? InputBorder.none : null,
        focusedBorder: prominent ? InputBorder.none : null,
        contentPadding: prominent ? EdgeInsets.zero : _editorFieldPadding,
        label: Transform.translate(
          // Scaled to -6px; the input's +2px makes the label move -4px overall.
          offset: const Offset(0, -8),
          child: Text(label),
        ),
        hintText: placeholder,
        prefixText: prefix,
        prefixStyle: prominent
            ? Theme.of(context).textTheme.displaySmall
                  ?.copyWith(color: effectiveProminentColor)
            : null,
        suffixText: suffix,
        helperText: supportingText,
        errorText: isError ? supportingText : null,
      ),
    );
    if (canvas) {
      final ThemeData theme = Theme.of(context);
      final ColorScheme colors = theme.colorScheme;
      final TextStyle? inputStyle = prominent
          ? theme.textTheme.displaySmall?.copyWith(
              color: effectiveProminentColor,
              fontSize: 32,
              height: 1.3,
            )
          : theme.textTheme.bodyLarge;
      final TextStyle? hintStyle = inputStyle?.copyWith(
        color: colors.onSurfaceVariant,
      );
      final OutlineInputBorder border = OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: colors.outline),
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (showLabel) ...<Widget>[
              _CanvasFieldLabel(label),
              const SizedBox(height: 7),
            ],
            Semantics(
              label: label,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                autofocus: autofocus,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                textInputAction: textInputAction,
                maxLines: singleLine ? 1 : null,
                maxLength: maxLength,
                keyboardType: keyboardType,
                scrollPadding: scrollPadding,
                style: inputStyle,
                inputFormatters: effectiveFormatters,
                decoration: InputDecoration(
                  labelText: null,
                  hintText: trailing == null ? placeholder : null,
                  hint: trailing == null || placeholder == null
                      ? null
                      : _FittedLine(placeholder!, style: hintStyle!),
                  prefixText: prefix,
                  prefixStyle: prominent ? inputStyle : null,
                  suffixText: suffix,
                  suffixIcon: trailing,
                  helperText: supportingText,
                  errorText: isError ? supportingText : null,
                  hintStyle: hintStyle,
                  filled: !prominent,
                  fillColor: _canvasFieldFill(context),
                  border: prominent
                      ? UnderlineInputBorder(
                          borderSide: BorderSide(color: colors.outline),
                        )
                      : border,
                  enabledBorder: prominent
                      ? UnderlineInputBorder(
                          borderSide: BorderSide(color: colors.outline),
                        )
                      : border,
                  errorBorder: prominent
                      ? UnderlineInputBorder(
                          borderSide: BorderSide(color: colors.error),
                        )
                      : border.copyWith(
                          borderSide: BorderSide(color: colors.error),
                        ),
                  focusedErrorBorder: prominent
                      ? UnderlineInputBorder(
                          borderSide: BorderSide(
                            color: colors.error,
                            width: 1.5,
                          ),
                        )
                      : border.copyWith(
                          borderSide: BorderSide(
                            color: colors.error,
                            width: 1.5,
                          ),
                        ),
                  focusedBorder: prominent
                      ? UnderlineInputBorder(
                          borderSide: BorderSide(
                            color: effectiveProminentColor,
                            width: 1.5,
                          ),
                        )
                      : border.copyWith(
                          borderSide: BorderSide(
                            color: colors.primary,
                            width: 1.5,
                          ),
                        ),
                  contentPadding: prominent
                      ? const EdgeInsets.only(top: 4, bottom: 14)
                      : const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 14,
                        ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return prominent
        ? Transform.translate(offset: const Offset(0, 2), child: field)
        : field;
  }
}

TextInputAction requiredFieldInputAction(
  Map<FocusNode, TextEditingController> fields, {
  FocusNode? current,
}) =>
    fields.entries.any(
      (entry) => entry.key != current && entry.value.text.trim().isEmpty,
    )
    ? TextInputAction.next
    : TextInputAction.done;

void focusNextRequiredField(
  BuildContext context,
  Map<FocusNode, TextEditingController> fields,
) {
  for (final entry in fields.entries) {
    if (entry.value.text.trim().isEmpty) {
      entry.key.requestFocus();
      return;
    }
  }
  FocusScope.of(context).unfocus();
}

Widget buildPopupMenuOption(
  BuildContext context, {
  required String label,
  IconData? icon,
  bool selected = false,
}) {
  if (icon == null) return Text(label);
  final ColorScheme colors = Theme.of(context).colorScheme;
  return Row(
    children: <Widget>[
      Icon(
        icon,
        size: 18,
        color: selected ? colors.primary : colors.onSurfaceVariant,
      ),
      const SizedBox(width: 10),
      Expanded(child: Text(label)),
    ],
  );
}

/// A generic enum-style dropdown selector.
class DropdownSelector<T> extends StatelessWidget {
  const DropdownSelector({
    required this.label,
    required this.selected,
    required this.options,
    required this.optionLabel,
    required this.onSelected,
    this.dialogEyebrow,
    this.dialogTitle,
    this.searchPlaceholder,
    this.supportingText,
    this.optionSubtitle,
    this.optionIcon,
    this.compact = false,
    this.canvas = false,
    super.key,
  });

  final String label;
  final String? dialogEyebrow;
  final String? dialogTitle;
  final String? searchPlaceholder;
  final String? supportingText;
  final T selected;
  final List<T> options;
  final String Function(T) optionLabel;
  final String? Function(T)? optionSubtitle;
  final IconData Function(T)? optionIcon;
  final ValueChanged<T> onSelected;
  final bool compact;
  final bool canvas;

  @override
  Widget build(BuildContext context) {
    if (compact || canvas) {
      return Tooltip(
        message: '$label: ${optionLabel(selected)}',
        child: PickerChip(
          fieldLabel: canvas ? label : null,
          supportingText: canvas ? supportingText : null,
          label: optionLabel(selected),
          icon: optionIcon?.call(selected),
          onPressed: () async {
            final T? picked = await showSelectionPickerDialog<T>(
              context,
              eyebrow: dialogEyebrow,
              title: dialogTitle ?? label,
              searchPlaceholder: searchPlaceholder,
              selected: selected,
              options: options,
              optionLabel: optionLabel,
              optionSubtitle: optionSubtitle,
              optionIcon: optionIcon,
            );
            if (picked != null && context.mounted) onSelected(picked);
          },
        ),
      );
    }
    return DropdownMenu<T>(
      initialSelection: selected,
      label: Text(label),
      leadingIcon: optionIcon == null
          ? null
          : Icon(optionIcon!(selected), size: 20),
      expandedInsets: EdgeInsets.zero,
      requestFocusOnTap: false,
      textStyle: Theme.of(context).textTheme.bodyMedium,
      onSelected: (T? value) {
        if (value != null) onSelected(value);
      },
      dropdownMenuEntries: <DropdownMenuEntry<T>>[
        for (final T option in options)
          DropdownMenuEntry<T>(
            value: option,
            label: optionLabel(option),
            leadingIcon: optionIcon == null
                ? null
                : Icon(optionIcon!(option), size: 18),
          ),
      ],
    );
  }
}

class PickerChip extends StatelessWidget {
  const PickerChip({
    required this.label,
    this.icon,
    this.onPressed,
    this.focusNode,
    this.fieldLabel,
    this.supportingText,
    super.key,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final String? fieldLabel;
  final String? supportingText;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppStyle style = AppStyle.of(context);
    if (fieldLabel != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            fieldLabel!,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 7),
          AppSurface(
            radius: 10,
            control: true,
            child: Material(
              color: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: style.isEnhanced
                      ? theme.colorScheme.outline
                      : canvasBoxBorderColor(theme.colorScheme),
                ),
              ),
              child: InkWell(
                focusNode: focusNode,
                borderRadius: BorderRadius.circular(10),
                onTap: onPressed,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 14,
                  ),
                  child: Row(
                    children: <Widget>[
                      if (icon != null) ...<Widget>[
                        Icon(icon, size: 19, color: theme.colorScheme.primary),
                        const SizedBox(width: 9),
                      ],
                      Expanded(
                        child: Text(
                          label,
                          style: theme.textTheme.bodyMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.expand_more, size: 16),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (supportingText != null && supportingText!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 7),
            Text(
              supportingText!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 11.5,
                height: 1.4,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        focusNode: focusNode,
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Center(
            widthFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: style.isGlass
                    ? theme.colorScheme.surface.withValues(alpha: .65)
                    : theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: style.isEnhanced
                      ? theme.colorScheme.outline
                      : canvasBoxBorderColor(theme.colorScheme),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (icon != null) ...<Widget>[
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 3,
                          ),
                          child: Icon(
                            icon,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 15,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a choice in a form and opens a picker for it. It takes the outline,
/// fill and height of a canvas [LabeledTextField], so that the two are level in
/// every theme style.
class PickerField extends StatelessWidget {
  const PickerField({
    required this.label,
    this.showLabel = true,
    required this.value,
    this.icon = Icons.expand_more,
    this.supportingText,
    this.isError = false,
    required this.onPressed,
    super.key,
  });

  final String label;

  /// Whether [label] is drawn, or only announced by screen readers.
  final bool showLabel;
  final String value;
  final IconData icon;
  final String? supportingText;

  /// Whether [supportingText] says what is wrong.
  final bool isError;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final String? hint = supportingText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (showLabel) ...<Widget>[
            ExcludeSemantics(child: _CanvasFieldLabel(label)),
            const SizedBox(height: 7),
          ],
          MergeSemantics(
            child: Semantics(
              button: true,
              label: label,
              child: Material(
                color: _canvasFieldFill(context),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: isError ? colors.error : colors.outline,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onPressed,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        _canvasTextInset,
                        14,
                        13,
                        14,
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _FittedLine(
                              value,
                              style: theme.textTheme.bodyLarge!,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            icon,
                            size: 16,
                            applyTextScaling: true,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                _canvasTextInset,
                4,
                _canvasTextInset,
                0,
              ),
              child: Text(
                hint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isError ? colors.error : colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Whether text is too large for things to sit side by side on a phone.
bool usesLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) > 18;

class FormFieldPair extends StatelessWidget {
  const FormFieldPair({
    required this.first,
    required this.second,
    this.firstLabel,
    this.secondLabel,
    super.key,
  }) : assert((firstLabel == null) == (secondLabel == null));

  final Widget first;
  final Widget second;

  /// Labels to draw above fields that announce but do not draw their own. Side
  /// by side, the fields then stay level when only one label needs two lines.
  final String? firstLabel;
  final String? secondLabel;

  static Widget _sideBySide(
    Widget first,
    Widget second,
    CrossAxisAlignment alignment,
  ) => Row(
    crossAxisAlignment: alignment,
    children: <Widget>[
      Expanded(child: first),
      const SizedBox(width: 16),
      Expanded(child: second),
    ],
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints constraints) {
      final bool sideBySide =
          constraints.maxWidth >= 300 && !usesLargeText(context);
      final Widget? firstName = _label(firstLabel);
      final Widget? secondName = _label(secondLabel);
      if (sideBySide) {
        final Widget fields = _sideBySide(
          first,
          second,
          CrossAxisAlignment.start,
        );
        if (firstName == null || secondName == null) return fields;
        return Column(
          children: <Widget>[
            _sideBySide(firstName, secondName, CrossAxisAlignment.end),
            const SizedBox(height: 7),
            fields,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (firstName != null) ...<Widget>[
            firstName,
            const SizedBox(height: 7),
          ],
          first,
          const SizedBox(height: 16),
          if (secondName != null) ...<Widget>[
            secondName,
            const SizedBox(height: 7),
          ],
          second,
        ],
      );
    },
  );

  static Widget? _label(String? text) =>
      text == null ? null : ExcludeSemantics(child: _CanvasFieldLabel(text));
}

/// A few choices side by side, one of them selected.
class SegmentedChoice<T extends Object> extends StatelessWidget {
  const SegmentedChoice({
    required this.options,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  /// The label of each choice, in reading order.
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return SegmentedButton<T>(
      segments: <ButtonSegment<T>>[
        for (final MapEntry<T, String> option in options.entries)
          ButtonSegment<T>(
            value: option.key,
            label: Text(option.value, textAlign: TextAlign.center),
          ),
      ],
      selected: <T>{selected},
      showSelectedIcon: false,
      expandedInsets: EdgeInsets.zero,
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: colors.primaryContainer,
        selectedForegroundColor: colors.onPrimaryContainer,
        backgroundColor: colors.surfaceContainerLow,
        foregroundColor: colors.onSurfaceVariant,
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        side: BorderSide(color: colors.outlineVariant),
      ),
      onSelectionChanged: (Set<T> selection) => onSelected(selection.single),
    );
  }
}

/// Paired secondary Cancel and primary Save actions for editor forms.
class FormActionRow extends StatelessWidget {
  const FormActionRow({
    required this.onCancel,
    required this.onSave,
    this.isSaving = false,
    this.showCancel = true,
    super.key,
  });

  final VoidCallback? onCancel;
  final VoidCallback? onSave;
  final bool isSaving;
  final bool showCancel;

  @override
  Widget build(BuildContext context) {
    final Widget cancelButton = OutlinedButton(
      onPressed: onCancel,
      child: Text('Cancel'.tr(context)),
    );
    final Widget saveButton = FilledButton(
      onPressed: onSave,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (isSaving) ...<Widget>[
            const SizedBox(
              height: 16,
              width: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(child: Text('Save'.tr(context))),
        ],
      ),
    );
    if (!showCancel) return SizedBox(width: double.infinity, child: saveButton);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (constraints.maxWidth >= 260 &&
            MediaQuery.textScalerOf(context).scale(14) <= 20) {
          return Row(
            children: <Widget>[
              Expanded(child: cancelButton),
              const SizedBox(width: 12),
              Expanded(child: saveButton),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            cancelButton,
            const SizedBox(height: 10),
            saveButton,
          ],
        );
      },
    );
  }
}

class CurrencySelector extends StatelessWidget {
  const CurrencySelector({
    required this.currency,
    required this.onTap,
    this.supportingText,
    this.compact = false,
    this.canvas = false,
    super.key,
  });

  final String currency;
  final VoidCallback onTap;
  final String? supportingText;
  final bool compact;
  final bool canvas;

  @override
  Widget build(BuildContext context) {
    final IconData icon = currencyIcon(currency);
    if (compact || canvas) {
      return Tooltip(
        message:
            '${'Currency'.tr(context)}: '
            '$currency — ${CurrencyUtil.displayName(currency)}',
        child: PickerChip(
          label: currency,
          icon: icon,
          onPressed: onTap,
          fieldLabel: canvas ? 'Currency'.tr(context) : null,
          supportingText: canvas ? supportingText : null,
        ),
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minTileHeight: 48,
      leading: Tooltip(
        message: 'Currency'.tr(context),
        child: Icon(icon, size: 20),
      ),
      title: Text(
        '$currency — ${CurrencyUtil.displayName(currency)}',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      trailing: const Icon(Icons.expand_more, size: 20),
      onTap: onTap,
    );
  }
}

class OptionalCustomNameField extends StatefulWidget {
  const OptionalCustomNameField({
    required this.controller,
    required this.label,
    required this.onChanged,
    this.placeholder,
    this.maxLength = 60,
    this.textInputAction,
    this.onSubmitted,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;
  final String? placeholder;
  final int maxLength;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  State<OptionalCustomNameField> createState() =>
      _OptionalCustomNameFieldState();
}

class _OptionalCustomNameFieldState extends State<OptionalCustomNameField> {
  final FocusNode _focusNode = FocusNode();
  late bool _expanded = widget.controller.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncFromController);
  }

  @override
  void didUpdateWidget(OptionalCustomNameField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncFromController);
      widget.controller.addListener(_syncFromController);
    }
    _syncFromController();
  }

  void _syncFromController() {
    if (!_expanded && widget.controller.text.trim().isNotEmpty) {
      setState(() => _expanded = true);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncFromController);
    _focusNode.dispose();
    super.dispose();
  }

  void _toggle() {
    final bool next = !_expanded;
    setState(() => _expanded = next);
    if (next) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _expanded) _focusNode.requestFocus();
      });
    } else {
      _focusNode.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const ValueKey<String>('custom-name-toggle'),
            onTap: _toggle,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        widget.label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _expanded
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      _expanded ? Icons.remove : Icons.edit_outlined,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
          DisclosureSize(
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: LabeledTextField(
                      canvas: true,
                      showLabel: false,
                      controller: widget.controller,
                      focusNode: _focusNode,
                      label: widget.label,
                      placeholder: widget.placeholder,
                      maxLength: widget.maxLength,
                      textInputAction: widget.textInputAction,
                      onSubmitted: widget.onSubmitted,
                      onChanged: widget.onChanged,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// A searchable currency picker dialog. Returns the chosen code, or null.
Future<String?> showCurrencyPickerDialog(
  BuildContext context, {
  required String selected,
  String? eyebrow,
}) => showSelectionPickerDialog<String>(
  context,
  eyebrow: eyebrow ?? 'Holding currency'.tr(context),
  title: 'Choose currency'.tr(context),
  searchPlaceholder: 'e.g. INR, USD, Euro, Yen'.tr(context),
  selected: selected,
  options: CurrencyUtil.pickerCurrencies,
  optionLabel: (String code) => '$code — ${CurrencyUtil.displayName(code)}',
  optionIcon: currencyIcon,
);

Future<T?> showSelectionPickerDialog<T>(
  BuildContext context, {
  required String title,
  required T? selected,
  required List<T> options,
  required String Function(T) optionLabel,
  String? eyebrow,
  String? searchPlaceholder,
  String? Function(T)? optionSubtitle,
  IconData Function(T)? optionIcon,
  bool searchable = true,
}) {
  final bool glass = AppStyle.of(context).isGlass;
  return showDialog<T>(
    context: context,
    barrierColor: appDialogBarrierColor(context),
    builder: (BuildContext context) => BackdropFilter(
      filter: ImageFilter.blur(sigmaX: glass ? 14 : 3, sigmaY: glass ? 14 : 3),
      child: MotionDialogEntrance(
        child: _SelectionPickerDialog<T>(
          eyebrow: eyebrow,
          title: title,
          searchPlaceholder: searchPlaceholder,
          selected: selected,
          options: options,
          optionLabel: optionLabel,
          optionSubtitle: optionSubtitle,
          optionIcon: optionIcon,
          searchable: searchable,
        ),
      ),
    ),
  );
}

class _SelectionPickerDialog<T> extends StatefulWidget {
  const _SelectionPickerDialog({
    required this.title,
    required this.selected,
    required this.options,
    required this.optionLabel,
    this.eyebrow,
    this.searchPlaceholder,
    this.optionSubtitle,
    this.optionIcon,
    required this.searchable,
  });

  final String? eyebrow;
  final String title;
  final String? searchPlaceholder;
  final T? selected;
  final List<T> options;
  final String Function(T) optionLabel;
  final String? Function(T)? optionSubtitle;
  final IconData Function(T)? optionIcon;
  final bool searchable;

  @override
  State<_SelectionPickerDialog<T>> createState() =>
      _SelectionPickerDialogState<T>();
}

class _SelectionPickerDialogState<T> extends State<_SelectionPickerDialog<T>> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scroll = ScrollController();

  late List<
    ({
      T option,
      String label,
      String upperLabel,
      String? subtitle,
      String? upperSubtitle,
    })
  >
  _indexedOptions;
  String _cachedQuery = '';
  late List<
    ({
      T option,
      String label,
      String upperLabel,
      String? subtitle,
      String? upperSubtitle,
    })
  >
  _cachedResults;

  @override
  void initState() {
    super.initState();
    _rebuildIndex();
  }

  @override
  void didUpdateWidget(_SelectionPickerDialog<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.options, widget.options) ||
        oldWidget.optionLabel != widget.optionLabel ||
        oldWidget.optionSubtitle != widget.optionSubtitle) {
      _rebuildIndex();
    }
  }

  void _rebuildIndex() {
    _indexedOptions =
        <
          ({
            T option,
            String label,
            String upperLabel,
            String? subtitle,
            String? upperSubtitle,
          })
        >[
          for (final T option in widget.options)
            () {
              final String label = widget.optionLabel(option);
              final String? subtitle = widget.optionSubtitle?.call(option);
              return (
                option: option,
                label: label,
                upperLabel: label.toUpperCase(),
                subtitle: subtitle,
                upperSubtitle: subtitle?.toUpperCase(),
              );
            }(),
        ];
    _cachedQuery = '';
    _cachedResults = _indexedOptions;
    _applyQuery(_query.text);
  }

  void _applyQuery(String raw) {
    final String normalized = raw.trim().toUpperCase();
    if (normalized == _cachedQuery) return;
    _cachedQuery = normalized;
    if (normalized.isEmpty) {
      _cachedResults = _indexedOptions;
    } else {
      _cachedResults = _indexedOptions
          .where(
            (entry) =>
                entry.upperLabel.contains(normalized) ||
                (entry.upperSubtitle != null &&
                    entry.upperSubtitle!.contains(normalized)),
          )
          .toList(growable: false);
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final List<
      ({
        T option,
        String label,
        String upperLabel,
        String? subtitle,
        String? upperSubtitle,
      })
    >
    results = _cachedResults;
    final double maxListHeight = widget.optionSubtitle != null ? 318 : 342;
    // Small pickers shrink to fit their items; larger lists (e.g. 160+
    // currencies) always exceed maxListHeight so lazy viewport rendering avoids
    // laying out every item up front.
    final bool shrinkWrap = results.length <= 6;
    final String searchLabel = 'Search'.tr(context);
    final Color boxBorder = canvasBoxBorderColor(colors);
    final OutlineInputBorder searchBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: boxBorder),
    );
    return AlertDialog(
      backgroundColor: AppStyle.of(context).isGlass
          ? colors.surfaceContainerLow.withValues(alpha: .90)
          : appDialogBackgroundColor(context),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: boxBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      actionsPadding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
      actionsAlignment: MainAxisAlignment.center,
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (widget.eyebrow != null) ...<Widget>[
                  Text(
                    widget.eyebrow!.toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.35,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 5),
                ],
                Text(
                  widget.title,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontSize: 22,
                    fontWeight: FontWeight.w500,
                    letterSpacing: -0.6,
                    height: 1.25,
                    color: colors.onSurface,
                  ),
                ),
              ],
            ),
          ),
          if (widget.searchable) ...<Widget>[
            const SizedBox(width: 8),
            IconButton(
              key: const ValueKey<String>('picker-search-button'),
              tooltip: searchLabel,
              onPressed: _searchFocus.requestFocus,
              style: IconButton.styleFrom(
                backgroundColor: colors.surfaceContainerLow,
                foregroundColor: colors.onSurfaceVariant,
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.search, size: 19),
            ),
          ],
        ],
      ),
      content: SizedBox(
        width: 375,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (widget.searchable) ...<Widget>[
              Semantics(
                label: searchLabel,
                child: TextField(
                  controller: _query,
                  focusNode: _searchFocus,
                  onChanged: (String value) {
                    _applyQuery(value);
                    setState(() {});
                  },
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: colors.onSurface,
                  ),
                  decoration: InputDecoration(
                    labelText: null,
                    hintText: widget.searchPlaceholder ?? searchLabel,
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
                            key: const ValueKey<String>('picker-search-clear'),
                            tooltip: 'Clear filter'.tr(context),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              _query.clear();
                              _applyQuery('');
                              setState(() {});
                              _searchFocus.requestFocus();
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                    filled: true,
                    fillColor: theme.brightness == Brightness.dark
                        ? colors.surfaceContainerLow
                        : colors.surfaceContainerLowest,
                    border: searchBorder,
                    enabledBorder: searchBorder,
                    focusedBorder: searchBorder.copyWith(
                      borderSide: BorderSide(color: colors.primary, width: 1.5),
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxListHeight),
                child: results.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 16,
                        ),
                        child: Text(
                          'No matching options.'.tr(context),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ClipRect(
                        child: Material(
                          type: MaterialType.transparency,
                          clipBehavior: Clip.hardEdge,
                          child: Scrollbar(
                            controller: _scroll,
                            child: ListView.builder(
                              controller: _scroll,
                              padding: EdgeInsets.zero,
                              shrinkWrap: shrinkWrap,
                              itemCount: results.length,
                              itemBuilder: (BuildContext context, int index) {
                                final entry = results[index];
                                final T option = entry.option;
                                final bool isSelected =
                                    option == widget.selected;
                                final bool nextIsSelected =
                                    index + 1 < results.length &&
                                    results[index + 1].option ==
                                        widget.selected;
                                final bool showDivider =
                                    !isSelected &&
                                    !nextIsSelected &&
                                    index < results.length - 1;
                                final String? subtitle = entry.subtitle;
                                final bool hasSubtitle =
                                    subtitle != null && subtitle.isNotEmpty;
                                final Widget tile = ListTile(
                                  minTileHeight: hasSubtitle ? 62 : 56,
                                  minLeadingWidth: 22,
                                  horizontalTitleGap: 12,
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: hasSubtitle ? 3 : 0,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  selected: isSelected,
                                  selectedTileColor: colors.primaryContainer,
                                  leading: widget.optionIcon == null
                                      ? null
                                      : Icon(
                                          widget.optionIcon!(option),
                                          size: 20,
                                          color: colors.primary,
                                        ),
                                  title: Text(
                                    entry.label,
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: colors.onSurface,
                                    ),
                                  ),
                                  subtitle: !hasSubtitle
                                      ? null
                                      : Padding(
                                          padding: const EdgeInsets.only(
                                            top: 2,
                                          ),
                                          child: Text(
                                            subtitle,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                  trailing: isSelected
                                      ? Icon(
                                          Icons.check_rounded,
                                          size: 18,
                                          color: colors.primary,
                                        )
                                      : null,
                                  onTap: () =>
                                      Navigator.of(context).pop(option),
                                );
                                if (!showDivider) return tile;
                                return DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        color: colors.outlineVariant,
                                      ),
                                    ),
                                  ),
                                  child: tile,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              foregroundColor: colors.onSurfaceVariant,
              minimumSize: const Size.fromHeight(48),
              textStyle: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            child: Text('Close'.tr(context)),
          ),
        ),
      ],
    );
  }
}
