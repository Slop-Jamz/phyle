import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'code_formatter.dart';
import 'theme.dart';

/// Eight boxes for a room code. One invisible text field lies over them, so
/// typing, pasting, deleting and phone keyboards all work as usual.
class CodeBoxes extends StatefulWidget {
  const CodeBoxes({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final VoidCallback onSubmitted;

  /// What is wrong or missing. Null once it is a whole code.
  static ({String text, bool wrong})? problem(String typed) {
    final clean = typed.replaceAll('-', '');
    if (RoomCode.normalize(clean) != null) return null;
    if (_firstWrong(clean) != null) {
      return (text: 'Codes are 4 letters, then 4 numbers.', wrong: true);
    }
    final left = 8 - clean.length;
    return (
      text: left == 8
          ? '8 characters, like VFFR-9604'
          : '$left more character${left == 1 ? '' : 's'} to go',
      wrong: false,
    );
  }

  /// The first letter among the numbers, or number among the letters.
  static int? _firstWrong(String clean) {
    for (var i = 0; i < clean.length; i++) {
      final digit = clean.codeUnitAt(i) < 0x41;
      if (digit != i >= 4) return i;
    }
    return null;
  }

  @override
  State<CodeBoxes> createState() => _CodeBoxesState();
}

class _CodeBoxesState extends State<CodeBoxes> {
  final _focus = FocusNode();
  static const _example = 'ABCD1234';

  TextEditingController get _text => widget.controller;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_redraw);
    _text.addListener(_keepCursorAtEnd);
  }

  @override
  void dispose() {
    _text.removeListener(_keepCursorAtEnd);
    _focus.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  bool get _allSelected =>
      _text.text.isNotEmpty &&
      _text.selection.start == 0 &&
      _text.selection.end == _text.text.length;

  /// The letters under the cursor are not where the boxes are, so there are
  /// only two sensible selections: the end, or everything.
  void _keepCursorAtEnd() {
    final end = _text.text.length;
    final at = _text.selection;
    if (at.isValid && !_allSelected && (at.start != end || at.end != end)) {
      _text.selection = TextSelection.collapsed(offset: end);
    }
    _redraw();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = PhyleColors.of(context);
    final clean = _text.text.replaceAll('-', '');
    final wrong = CodeBoxes._firstWrong(clean);
    final next = min(clean.length, 7);

    Widget box(int i, double width) {
      final active = _focus.hasFocus && (i == next || _allSelected);
      final color = i == wrong
          ? scheme.error
          : active
          ? scheme.primary
          : scheme.outline;
      return Container(
        width: width,
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active && _allSelected
              ? scheme.primaryContainer
              : scheme.surface,
          borderRadius: BorderRadius.circular(controlRadius),
          border: Border.all(color: color, width: active ? 2 : 1.3),
        ),
        child: Text(
          i < clean.length ? clean[i] : _example[i],
          textScaler: TextScaler.noScaling, // the box does not grow
          style: TextStyle(
            fontFamily: codeFont,
            fontSize: 23,
            fontWeight: i < clean.length ? FontWeight.w700 : FontWeight.w400,
            color: i < clean.length ? scheme.onSurface : colors.faint,
          ),
        ),
      );
    }

    const invisible = TextStyle(color: Colors.transparent, fontSize: 23);
    return LayoutBuilder(
      builder: (context, size) {
        final width = min(46.0, (size.maxWidth - 16 - 6 * 8) / 8);
        return Center(
          child: SizedBox(
            width: width * 8 + 16 + 6 * 8,
            height: 56,
            child: Stack(
              children: [
                ExcludeSemantics(
                  child: Row(
                    children: [
                      for (var i = 0; i < 8; i++) ...[
                        if (i == 4)
                          SizedBox(
                            width: 16,
                            child: Text(
                              '–',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: colors.faint),
                            ),
                          )
                        else if (i > 0)
                          const SizedBox(width: 8),
                        box(i, width),
                      ],
                    ],
                  ),
                ),
                Positioned.fill(
                  child: TextSelectionTheme(
                    data: const TextSelectionThemeData(
                      cursorColor: Colors.transparent,
                      selectionColor: Colors.transparent,
                      selectionHandleColor: Colors.transparent,
                    ),
                    child: TextField(
                      controller: _text,
                      focusNode: _focus,
                      // On a phone this would bring up the keyboard unasked.
                      autofocus: !Platform.isAndroid && !Platform.isIOS,
                      keyboardType: TextInputType.visiblePassword,
                      textInputAction: TextInputAction.send,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      enableSuggestions: false,
                      showCursor: false,
                      style: invisible,
                      inputFormatters: [CodeFormatter()],
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.symmetric(vertical: 14),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: 'Room code',
                        hintStyle: invisible,
                      ),
                      onChanged: (_) => widget.onChanged(),
                      onSubmitted: (_) => widget.onSubmitted(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
