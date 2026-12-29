import 'package:flutter/services.dart';

/// Formats numeric text inputs using the Indian numbering system
/// (e.g., `1,000`, `1,00,000`, `10,00,000`, `1,00,00,000`)
/// while preserving cursor position accurately during typing and backspace.
class IndianNumberInputFormatter extends TextInputFormatter {
  IndianNumberInputFormatter({
    this.allowDecimals = false,
    this.maxDecimalDigits = 2,
    this.maxIntegerDigits,
  });

  final bool allowDecimals;
  final int maxDecimalDigits;
  final int? maxIntegerDigits;

  /// Formats a numeric value using Indian comma grouping.
  static String format(num value, {bool allowDecimals = false, int maxDecimalDigits = 2}) {
    if (value.isNaN || value.isInfinite) return '0';
    final bool isNegative = value < 0;
    final num absVal = value.abs();

    String raw;
    if (!allowDecimals || absVal == absVal.truncateToDouble()) {
      raw = absVal.round().toString();
    } else {
      raw = absVal
          .toStringAsFixed(maxDecimalDigits)
          .replaceAll(RegExp(r'0+$'), '')
          .replaceAll(RegExp(r'\.$'), '');
    }

    final formatted = formatString(
      raw,
      allowDecimals: allowDecimals,
      maxDecimalDigits: maxDecimalDigits,
    );
    return isNegative ? '-$formatted' : formatted;
  }

  /// Formats a raw string of digits (and optional decimal point) using Indian grouping.
  static String formatString(
    String raw, {
    bool allowDecimals = false,
    int maxDecimalDigits = 2,
  }) {
    final sanitized = _sanitize(
      raw,
      allowDecimals: allowDecimals,
      maxDecimalDigits: maxDecimalDigits,
    );
    if (sanitized.isEmpty) return '';

    final int dotIndex = sanitized.indexOf('.');
    String intPart = dotIndex >= 0 ? sanitized.substring(0, dotIndex) : sanitized;
    final String decPart = dotIndex >= 0 ? sanitized.substring(dotIndex) : '';

    if (intPart.isEmpty && decPart.isNotEmpty) {
      intPart = '0';
    }

    intPart = _stripLeadingZeros(intPart);
    final groupedInt = _formatIndianInteger(intPart);
    return '$groupedInt$decPart';
  }

  /// Parses an Indian-formatted (or plain) numeric string into a `double?`.
  static double? tryParse(String text) {
    final cleaned = text.replaceAll(RegExp(r'[\s,₹]'), '').trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '-') return null;
    return double.tryParse(cleaned);
  }

  /// Parses an Indian-formatted numeric string, returning `0.0` if empty/invalid.
  static double parseOrZero(String text) => tryParse(text) ?? 0.0;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final String oldText = oldValue.text;
    String workingText = newValue.text;
    int cursorOffset = newValue.selection.baseOffset;
    if (cursorOffset < 0 || cursorOffset > workingText.length) {
      cursorOffset = workingText.length;
    }

    bool handleCommaDelete = false;
    int targetSigIndex = _countSignificantBefore(workingText, cursorOffset);

    // Handle Backspace/Delete directly on a comma separator so deletion never gets stuck.
    if (oldValue.selection.isCollapsed &&
        newValue.selection.isCollapsed &&
        workingText.length == oldText.length - 1) {
      final int diffPos = cursorOffset;
      if (diffPos >= 0 &&
          diffPos < oldText.length &&
          oldText[diffPos] == ',' &&
          _removeCharAt(oldText, diffPos) == workingText) {
        final bool wasForwardDelete =
            oldValue.selection.baseOffset == newValue.selection.baseOffset;
        final int sigBefore = _countSignificantBefore(workingText, diffPos);
        if (wasForwardDelete) {
          // Forward delete on comma: remove the significant character after the comma.
          final String? edited = _removeSignificantAt(workingText, sigBefore);
          if (edited != null) {
            workingText = edited;
            targetSigIndex = sigBefore;
            handleCommaDelete = true;
          }
        } else if (sigBefore > 0) {
          // Backspace on comma: remove the significant character before the comma.
          final String? edited = _removeSignificantAt(workingText, sigBefore - 1);
          if (edited != null) {
            workingText = edited;
            targetSigIndex = sigBefore - 1;
            handleCommaDelete = true;
          }
        }
      }
    }

    if (!handleCommaDelete) {
      targetSigIndex = _countSignificantBefore(workingText, cursorOffset);
    }

    final String sanitized = _sanitize(
      workingText,
      allowDecimals: allowDecimals,
      maxDecimalDigits: maxDecimalDigits,
    );
    if (sanitized.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final int dotIndex = sanitized.indexOf('.');
    String rawInt = dotIndex >= 0 ? sanitized.substring(0, dotIndex) : sanitized;
    final String decPart = dotIndex >= 0 ? sanitized.substring(dotIndex) : '';

    // Enforce optional max integer digit cap when adding digits.
    if (maxIntegerDigits != null &&
        _stripLeadingZeros(rawInt).length > maxIntegerDigits!) {
      return oldValue;
    }

    bool prependedZero = false;
    if (rawInt.isEmpty && decPart.isNotEmpty) {
      rawInt = '0';
      prependedZero = true;
    }

    final String strippedInt = _stripLeadingZeros(rawInt);
    final int removedLeadingZeros = rawInt.length - strippedInt.length;
    if (removedLeadingZeros > 0) {
      final int intSigBeforeCursor =
          targetSigIndex.clamp(0, rawInt.length);
      final int zerosBeforeCursor =
          intSigBeforeCursor < removedLeadingZeros
              ? intSigBeforeCursor
              : removedLeadingZeros;
      targetSigIndex = (targetSigIndex - zerosBeforeCursor).clamp(0, strippedInt.length + decPart.length);
    }
    if (prependedZero) {
      targetSigIndex = (targetSigIndex + 1).clamp(0, strippedInt.length + decPart.length);
    }

    final String formatted = '${_formatIndianInteger(strippedInt)}$decPart';
    final int newCursor = _cursorOffsetForSignificantCount(formatted, targetSigIndex);

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: newCursor),
    );
  }

  bool _isSignificantChar(int codeUnit) {
    final bool isDigit = codeUnit >= 48 && codeUnit <= 57;
    if (isDigit) return true;
    return allowDecimals && codeUnit == 46; // '.'
  }

  int _countSignificantBefore(String text, int offset) {
    final int limit = offset.clamp(0, text.length);
    int count = 0;
    for (int i = 0; i < limit; i++) {
      if (_isSignificantChar(text.codeUnitAt(i))) {
        count++;
      }
    }
    return count;
  }

  String? _removeSignificantAt(String text, int sigIndex) {
    if (sigIndex < 0) return null;
    int seen = 0;
    for (int i = 0; i < text.length; i++) {
      if (_isSignificantChar(text.codeUnitAt(i))) {
        if (seen == sigIndex) {
          return _removeCharAt(text, i);
        }
        seen++;
      }
    }
    return null;
  }

  int _cursorOffsetForSignificantCount(String formatted, int targetSigCount) {
    if (targetSigCount <= 0) return 0;
    int seen = 0;
    for (int i = 0; i < formatted.length; i++) {
      if (_isSignificantChar(formatted.codeUnitAt(i))) {
        seen++;
        if (seen == targetSigCount) {
          return i + 1;
        }
      }
    }
    return formatted.length;
  }

  static String _removeCharAt(String s, int index) {
    return '${s.substring(0, index)}${s.substring(index + 1)}';
  }

  static String _sanitize(
    String raw, {
    required bool allowDecimals,
    required int maxDecimalDigits,
  }) {
    final StringBuffer buf = StringBuffer();
    bool hasDot = false;
    int decCount = 0;

    for (int i = 0; i < raw.length; i++) {
      final int code = raw.codeUnitAt(i);
      if (code >= 48 && code <= 57) {
        if (hasDot) {
          if (decCount >= maxDecimalDigits) continue;
          decCount++;
        }
        buf.writeCharCode(code);
      } else if (allowDecimals && code == 46 && !hasDot) {
        hasDot = true;
        buf.write('.');
      }
    }
    return buf.toString();
  }

  static String _stripLeadingZeros(String digits) {
    if (digits.isEmpty) return '';
    int idx = 0;
    while (idx < digits.length - 1 && digits.codeUnitAt(idx) == 48) {
      idx++;
    }
    return digits.substring(idx);
  }

  static String _formatIndianInteger(String intDigits) {
    if (intDigits.length <= 3) return intDigits;

    final String lastThree = intDigits.substring(intDigits.length - 3);
    final String remaining = intDigits.substring(0, intDigits.length - 3);

    final List<String> groups = [];
    for (int end = remaining.length; end > 0; end -= 2) {
      final int start = end - 2 >= 0 ? end - 2 : 0;
      groups.add(remaining.substring(start, end));
    }

    return '${groups.reversed.join(',')},$lastThree';
  }
}
