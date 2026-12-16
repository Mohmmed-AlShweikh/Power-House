import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/rounds/subscriber_files.dart';

void main() {
  for (final file in ['inline-mixed.xlsx', 'shared-text.xlsx']) {
    test(
      'imports the 10 subscribers from $file without losing leading zeros',
      () {
        final bytes = File(
          'test/fixtures/subscriber_workbooks/$file',
        ).readAsBytesSync();
        final rows = readSubscriberWorkbook(bytes);
        expect(rows, hasLength(10));
        expect(rows.first.name, 'أحمد تجريبي');
        expect(rows.last.name, 'ريم تجريبي');
        for (var i = 0; i < rows.length; i++) {
          expect(rows[i].line, i + 2);
          expect(rows[i].number, (i + 1).toString().padLeft(3, '0'));
          expect(rows[i].phone, '059${(i + 1).toString().padLeft(7, '0')}');
          expect(rows[i].previousMilli, (1200 + i * 50) * 1000);
        }
      },
    );
  }
}
