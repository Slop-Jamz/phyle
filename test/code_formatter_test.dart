import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/ui/code_formatter.dart';

TextEditingValue at(String marked) => TextEditingValue(
  text: marked.replaceAll('|', ''),
  selection: TextSelection.collapsed(offset: marked.indexOf('|')),
);

/// [before] and the edited text, with | for the cursor.
String edit(String before, String after) {
  final v = CodeFormatter().formatEditUpdate(at(before), at(after));
  final c = v.selection.extentOffset;
  return '${v.text.substring(0, c)}|${v.text.substring(c)}';
}

void main() {
  test('the dash appears while typing', () {
    var shown = '|';
    final steps = <String>[];
    for (final key in 'abcd12345'.split('')) {
      shown = edit(shown, shown.replaceAll('|', '$key|'));
      steps.add(shown.replaceAll('|', ''));
    }
    expect(steps, [
      'A', 'AB', 'ABC', 'ABCD-', 'ABCD-1', 'ABCD-12', 'ABCD-123', //
      'ABCD-1234', 'ABCD-1234',
    ]);
    expect(edit('ABCD-|', 'ABCD--|'), 'ABCD-|'); // typed by hand too
  });

  test('typing the dash by hand never makes two', () {
    var shown = '|';
    for (final key in 'abcd-1234'.split('')) {
      shown = edit(shown, shown.replaceAll('|', '$key|'));
    }
    expect(shown, 'ABCD-1234|');
    expect(edit('ABCD|', 'ABCD-|'), 'ABCD-|'); // after deleting it
    expect(edit('ABCD-12|', 'ABCD-12-|'), 'ABCD-12|');
    expect(edit('AB|', 'AB-|'), 'AB|');
  });

  test('backspace gets past the dash', () {
    expect(edit('ABCD-1|', 'ABCD-|'), 'ABCD|');
    expect(edit('ABCD-|', 'ABCD|'), 'ABCD|');
    expect(edit('ABCD|', 'ABC|'), 'ABC|');
    expect(edit('ABCD|', 'ABCD1|'), 'ABCD-1|');
    expect(edit('ABCD-|1234', 'ABCD|1234'), 'ABCD|-1234');
    expect(edit('ABCD|-1234', 'ABC|-1234'), 'ABC|1-234');
  });

  test('a mistake in the middle can be corrected', () {
    expect(edit('ABC|1-234', 'ABCX|1-234'), 'ABCX-|1234');
    expect(edit('AB|CD-1234', 'ABX|CD-1234'), 'AB|CD-1234');
  });

  test('pasting', () {
    for (final pasted in [
      'ABCD-1234', 'abcd1234', ' abcd 1234 ', //
      'https://slop-jamz.github.io/phyle/#ABCD-1234', 'the code is abcd 1234',
    ]) {
      expect(edit('|', '$pasted|'), 'ABCD-1234|', reason: pasted);
    }
  });
}
