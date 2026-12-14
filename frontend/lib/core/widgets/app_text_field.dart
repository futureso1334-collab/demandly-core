import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Big labelled text field. The label sits above the field so it stays
/// readable while typing.
class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.prefixText,
    this.keyboardType,
    this.maxLength,
    this.digitsOnly = false,
    this.errorText,
    this.autofocus = false,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.letterSpacing,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final String? prefixText;
  final TextInputType? keyboardType;
  final int? maxLength;
  final bool digitsOnly;
  final String? errorText;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final double? letterSpacing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          autofocus: autofocus,
          keyboardType: keyboardType,
          textInputAction: textInputAction,
          maxLength: maxLength,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          inputFormatters: [
            if (digitsOnly) FilteringTextInputFormatter.digitsOnly,
            if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
          ],
          style: TextStyle(fontSize: 22, letterSpacing: letterSpacing),
          decoration: InputDecoration(
            hintText: hint,
            prefixText: prefixText,
            prefixStyle: const TextStyle(fontSize: 22),
            errorText: errorText,
            counterText: '',
          ),
        ),
      ],
    );
  }
}
