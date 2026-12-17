import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/contact_fields.dart';

class PortalDigitFormatter extends TextInputFormatter {
  const PortalDigitFormatter();
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.isComposingRangeValid && !newValue.composing.isCollapsed) {
      return newValue;
    }
    // The replacements are one UTF-16 code unit each; preserve the offset
    // supplied by the IME for edits and paste in the middle of the value.
    return newValue.copyWith(
      text: normalizeDigits(newValue.text).replaceAll('٫', '.'),
    );
  }
}

class PortalNumericField extends StatelessWidget {
  final TextDirection? textDirection;
  final TextEditingController? controller;
  final InputDecoration? decoration;
  final TextInputType? keyboardType;
  final TextStyle? style;
  final bool readOnly, enabled, autofocus, obscureText;
  final bool? selectAllOnFocus;
  final int? maxLength, maxLines;
  final ValueChanged<String>? onChanged, onSubmitted;
  final TextInputAction? textInputAction;
  const PortalNumericField({
    super.key,
    this.controller,
    this.textDirection,
    this.decoration,
    this.keyboardType,
    this.style,
    this.readOnly = false,
    this.enabled = true,
    this.autofocus = false,
    this.obscureText = false,
    this.selectAllOnFocus,
    this.maxLength,
    this.maxLines = 1,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
  });
  @override
  Widget build(BuildContext context) {
    final numeric = keyboardType?.index == TextInputType.number.index ||
        keyboardType == TextInputType.phone;
    final field = TextField(
      controller: controller,
      decoration: decoration,
      keyboardType: keyboardType,
      style: style,
      readOnly: readOnly,
      enabled: enabled,
      autofocus: autofocus,
      obscureText: obscureText,
      maxLength: maxLength,
      maxLines: maxLines,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: textInputAction,
      textDirection: numeric ? TextDirection.ltr : textDirection,
      textAlign: numeric ? TextAlign.right : TextAlign.start,
      inputFormatters: numeric ? const [PortalDigitFormatter()] : null,
    );
    final target = controller;
    if (!numeric || selectAllOnFocus != true || target == null || readOnly) {
      return field;
    }
    // Flutter's TextField.selectAllOnFocus deliberately ignores focus gained
    // by a touch inside the editor. Select once on focus gain for a prefilled
    // number, leaving later taps and IME updates free to position the caret.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused && enabled && target.text.isNotEmpty) {
          target.selection =
              TextSelection(baseOffset: 0, extentOffset: target.text.length);
        }
      },
      child: field,
    );
  }
}
