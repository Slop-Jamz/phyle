import 'dart:math';

import 'package:flutter/services.dart';

import '../models.dart';

/// Shapes the code box while typing: capitals, the dash, 8 characters.
/// Keep the typing rules in step with formatCode in docs/phyle.js.
class CodeFormatter extends TextInputFormatter {
  static final _pasted = RegExp(
    r'(?<![A-Z0-9])([A-Z]{4})[\s-]?([0-9]{4})(?![A-Z0-9])',
  );

  static String _clean(String s) =>
      s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static TextEditingValue _value(String text, int cursor) => TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: cursor),
  );

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    final cleaned = _clean(text);
    if (cleaned.length > 8) {
      // A whole code pasted after what was there replaces it.
      if (text.startsWith(oldValue.text)) {
        final added = RoomCode.normalize(text.substring(oldValue.text.length));
        if (added != null) return _value(added, 9);
      }
      // Pasted with something around it, such as the whole link.
      final found = _pasted.firstMatch(text.toUpperCase());
      if (found != null) return _value('${found[1]}-${found[2]}', 9);
      return oldValue; // already full
    }
    final growing = text.length > oldValue.text.length;
    // While deleting, the dash goes too; else backspace would get stuck on it.
    final dash = cleaned.length > 4 || (cleaned.length == 4 && growing);
    final shaped = dash
        ? '${cleaned.substring(0, 4)}-${cleaned.substring(4)}'
        : cleaned;
    if (shaped == text) return newValue; // keeps a selection as it is
    final cursor = max(0, newValue.selection.extentOffset);
    final at = _clean(text.substring(0, cursor)).length;
    return _value(
      shaped,
      at + (dash && (at > 4 || (at == 4 && growing)) ? 1 : 0),
    );
  }
}
