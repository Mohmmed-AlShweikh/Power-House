import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../billing_settings/models.dart';
import '../metering/models.dart';

class SubscriberImportRow {
  const SubscriberImportRow(
      this.line, this.name, this.number, this.phone, this.previousMilli);

  final int line;
  final String name;
  final String number;
  final String phone;
  final int previousMilli;
}

const subscriberHeaders = [
  'الاسم',
  'رقم الاشتراك',
  'رقم الهاتف',
  'القراءة السابقة'
];

List<SubscriberImportRow> readSubscriberWorkbook(Uint8List bytes) {
  final workbook = Excel.decodeBytes(bytes);
  if (workbook.tables.isEmpty) {
    throw const FormatException('الملف لا يحتوي على ورقة عمل');
  }
  final rows = workbook.tables.values.first.rows;
  if (rows.isEmpty) throw const FormatException('ورقة العمل فارغة');

  String cell(List<Data?> row, int index) =>
      index < row.length ? (row[index]?.value?.toString().trim() ?? '') : '';

  final columns = subscriberHeaders
      .map((header) => rows.first
          .indexWhere((cell) => cell?.value?.toString().trim() == header))
      .toList();
  if (columns.contains(-1)) {
    throw FormatException('الأعمدة المطلوبة: ${subscriberHeaders.join('، ')}');
  }

  final result = <SubscriberImportRow>[];
  final numbers = <String>{};
  final issues = <String>[];
  for (var index = 1; index < rows.length; index++) {
    final cells = rows[index];
    final values = columns.map((column) => cell(cells, column)).toList();
    if (values.every((value) => value.isEmpty)) continue;
    final [name, number, phone, reading] = values;
    final line = index + 1;
    try {
      if (name.isEmpty ||
          number.isEmpty ||
          phone.isEmpty ||
          reading.isEmpty ||
          name.length > 120 ||
          number.length > 80 ||
          phone.length > 32) {
        throw const FormatException('بيانات ناقصة أو طويلة');
      }
      final previous = parseFixed(reading, 3);
      if (previous < 0 || previous > 1000000000) {
        throw const FormatException('القراءة خارج النطاق');
      }
      if (!numbers.add(number)) {
        throw const FormatException('رقم اشتراك مكرر في الملف');
      }
      result.add(SubscriberImportRow(line, name, number, phone, previous));
    } on FormatException catch (error) {
      issues.add('صف $line: ${error.message}');
    }
  }
  if (issues.isNotEmpty) throw FormatException(issues.join('\n'));
  if (result.isEmpty || result.length > 1000) {
    throw const FormatException('الملف يجب أن يحتوي على 1 إلى 1000 مشترك');
  }
  return result;
}

class MeterLabel {
  const MeterLabel(this.id, this.name, this.number);

  final String id;
  final String name;
  final String number;
}

Future<Uint8List> buildMeterLabels(
    List<MeterLabel> labels, ByteData fontData) async {
  final font = pw.Font.ttf(fontData);
  final document = pw.Document();
  const columns = 3;
  const labelsPerPage = 18;
  for (var start = 0; start < labels.length; start += labelsPerPage) {
    final page = labels.skip(start).take(labelsPerPage).toList();
    document.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      theme: pw.ThemeData.withFont(base: font),
      build: (_) => pw.Column(children: [
        for (var index = 0; index < page.length; index += columns)
          pw.Row(children: [
            for (final label in page.skip(index).take(columns))
              pw.Container(
                width: 180,
                height: 128,
                padding: const pw.EdgeInsets.all(5),
                decoration: pw.BoxDecoration(border: pw.Border.all(width: .5)),
                child: pw.Column(children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.BarcodeWidget(
                      barcode: pw.Barcode.qrCode(),
                      data: meterQrPayload(label.id),
                      width: 72,
                      height: 72,
                      drawText: false,
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(label.name,
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.center,
                      maxLines: 2,
                      style: const pw.TextStyle(fontSize: 9)),
                  pw.Text(label.number,
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.center,
                      maxLines: 1,
                      style: const pw.TextStyle(fontSize: 8)),
                ]),
              ),
          ]),
      ]),
    ));
  }
  return document.save();
}
