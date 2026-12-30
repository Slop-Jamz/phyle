import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/models.dart';

void main() {
  group('RoomCode', () {
    test('generate produces ABCD-1234 shape', () {
      for (var i = 0; i < 200; i++) {
        expect(RoomCode.generate(), matches(RegExp(r'^[A-Z]{4}-[0-9]{4}$')));
      }
    });

    test('normalize accepts sloppy input', () {
      expect(RoomCode.normalize('abcd1234'), 'ABCD-1234');
      expect(RoomCode.normalize(' abcd 1234 '), 'ABCD-1234');
      expect(RoomCode.normalize('ABCD-1234'), 'ABCD-1234');
    });

    test('normalize rejects non-codes', () {
      expect(RoomCode.normalize(''), isNull);
      expect(RoomCode.normalize('AB-1234'), isNull);
      expect(RoomCode.normalize('ABCDE-1234'), isNull);
      expect(RoomCode.normalize('1234-ABCD'), isNull);
    });
  });

  group('safeFileName', () {
    test('strips directory traversal', () {
      expect(safeFileName('../../etc/passwd'), 'passwd');
      expect(safeFileName(r'C:\Users\evil\file.txt'), 'file.txt');
      expect(safeFileName('normal.pdf'), 'normal.pdf');
      expect(safeFileName('..'), 'file');
    });
  });

  group('formatBytes', () {
    test('formats sizes', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
    });
  });

  group('HistoryEntry', () {
    test('round-trips through JSON list encoding', () {
      final entries = [
        HistoryEntry(
          fileName: 'a.txt',
          size: 42,
          peerName: 'Devon',
          direction: TransferDirection.received,
          at: DateTime(2026, 12, 29),
          savedPath: '/tmp/a.txt',
        ),
      ];
      final decoded = HistoryEntry.decodeList(HistoryEntry.encodeList(entries));
      expect(decoded.single.fileName, 'a.txt');
      expect(decoded.single.direction, TransferDirection.received);
      expect(decoded.single.savedPath, '/tmp/a.txt');
    });
  });
}
