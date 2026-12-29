import 'package:flutter/material.dart';
import '../utils/indian_number_input_formatter.dart';
import 'custom_slider.dart';
import 'custom_text_field.dart';

class InputSliderField extends StatefulWidget {
  const InputSliderField({
    Key? key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.prefixText,
    this.suffixText,
    this.prefix,
    this.suffix,
    this.divisions,
    this.formatIndianNumber,
  }) : super(key: key);

  final String label;
  final double value;
  final double min;
  final double max;
  final String? prefixText;
  final String? suffixText;
  final String? prefix;
  final String? suffix;
  final ValueChanged<double> onChanged;
  final int? divisions;
  final bool? formatIndianNumber;

  @override
  State<InputSliderField> createState() => _InputSliderFieldState();
}

class _InputSliderFieldState extends State<InputSliderField> {
  late TextEditingController _controller;
  late FocusNode _focusNode;

  bool get _useIndianFormatting =>
      widget.formatIndianNumber ??
      ((widget.prefix ?? widget.prefixText)?.contains('₹') ?? false);

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _formatValue(widget.value));
    _focusNode = FocusNode();
  }

  @override
  void didUpdateWidget(covariant InputSliderField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      if (!_focusNode.hasFocus) {
        _controller.text = _formatValue(widget.value);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String _formatValue(double value) {
    if (_useIndianFormatting) {
      return IndianNumberInputFormatter.format(
        value,
        allowDecimals: true,
      );
    }
    if (value == value.truncateToDouble()) {
      return value.toStringAsFixed(0);
    }
    return value.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }

  void _onTextChanged(String text) {
    final val = IndianNumberInputFormatter.tryParse(text);
    if (val != null && val >= widget.min && val <= widget.max) {
      widget.onChanged(val);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                widget.label,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: _useIndianFormatting ? 132 : 120,
              child: CustomTextField(
                controller: _controller,
                focusNode: _focusNode,
                semanticLabel: widget.label,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                prefixText: widget.prefix ?? widget.prefixText,
                suffixText: widget.suffix ?? widget.suffixText,
                inputFormatters: _useIndianFormatting
                    ? [IndianNumberInputFormatter(allowDecimals: true)]
                    : null,
                onChanged: _onTextChanged,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        CustomSlider(
          value: widget.value,
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          semanticLabel: '${widget.label}: ${_formatValue(widget.value)}',
          onChanged: widget.onChanged,
        ),
      ],
    );
  }
}
