import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

typedef WorkbookRow = ({int line, Map<int, String> cells});

const _workbookPath = 'xl/workbook.xml';
const _workbookRelationshipsPath = 'xl/_rels/workbook.xml.rels';
const _relationshipNamespaces = [
  'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
  'http://purl.oclc.org/ooxml/officeDocument/relationships',
];
const _spreadsheetNamespaces = [
  'http://schemas.openxmlformats.org/spreadsheetml/2006/main',
  'http://purl.oclc.org/ooxml/spreadsheetml/main',
];
const _invalidWorkbook = 'تعذر قراءة ملف Excel. تأكد أن الملف صالح بصيغة XLSX.';

/// Import raw worksheet values, without interpreting display styles.
/// Some Excel exporters use prefixed XML and package-absolute relationships;
/// excel 4.0.6 rejects these even when the workbook is otherwise valid.
List<WorkbookRow> readFirstWorkbookSheet(Uint8List bytes) {
  try {
    return _readSheet(ZipDecoder().decodeBytes(bytes));
  } on ArchiveException {
    throw const FormatException(_invalidWorkbook);
  } on XmlParserException {
    throw const FormatException(_invalidWorkbook);
  } on XmlTagException {
    throw const FormatException(_invalidWorkbook);
  }
}

List<WorkbookRow> _readSheet(Archive archive) {
  XmlElement readPart(String part) {
    final file = archive.findFile(part);
    if (file == null) throw const FormatException(_invalidWorkbook);
    return XmlDocument.parse(utf8.decode(file.content)).rootElement;
  }

  final workbook = readPart(_workbookPath);
  final sheets = _child(workbook, 'sheets');
  final allSheets = sheets == null
      ? const <XmlElement>[]
      : _children(sheets, 'sheet').toList();
  if (allSheets.isEmpty) {
    throw const FormatException('الملف لا يحتوي على ورقة عمل');
  }

  final firstSheet = allSheets.first;
  final relationshipId = firstSheet.attributes
      .where(
        (attr) =>
            attr.name.local == 'id' &&
            _relationshipNamespaces.contains(attr.name.namespaceUri),
      )
      .map((attr) => attr.value)
      .join();
  final relationships = readPart(_workbookRelationshipsPath);
  final entries = relationships.childElements.where(
    (element) =>
        element.name.local == 'Relationship' &&
        element.getAttribute('TargetMode') != 'External',
  );
  String? sheetPath;
  String? stringsPath;
  for (final relation in entries) {
    final type = relation.getAttribute('Type');
    final target = relation.getAttribute('Target');
    if (target == null || type == null) continue;
    if (_relationshipNamespaces.any((ns) => type == '$ns/sharedStrings')) {
      stringsPath = _resolvePart(target);
    }
    if (relationshipId.isNotEmpty &&
        relation.getAttribute('Id') == relationshipId &&
        _relationshipNamespaces.any((ns) => type == '$ns/worksheet')) {
      sheetPath = _resolvePart(target);
    }
  }
  if (sheetPath == null) throw const FormatException(_invalidWorkbook);
  final worksheet = readPart(sheetPath);
  final data = _child(worksheet, 'sheetData');
  if (data == null) return [];

  final shared = stringsPath == null
      ? const <String>[]
      : _children(readPart(stringsPath), 'si').map(_textRuns).toList();
  final result = <WorkbookRow>[];
  var line = 0;
  for (final row in _children(data, 'row')) {
    line = int.tryParse(row.getAttribute('r') ?? '') ?? line + 1;
    final cells = <int, String>{};
    var column = -1;
    for (final cell in _children(row, 'c')) {
      final coordinate = cell.getAttribute('r');
      column = coordinate == null ? column + 1 : _columnIndex(coordinate);
      final value = _cellText(cell, shared).trim();
      if (value.isNotEmpty) cells[column] = value;
    }
    result.add((line: line, cells: cells));
  }
  return result;
}

String _resolvePart(String target) {
  final uri = Uri.tryParse(target);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException(_invalidWorkbook);
  }
  final resolved = Uri(path: '/$_workbookPath').resolveUri(uri);
  return resolved.pathSegments.join('/');
}

int _columnIndex(String coordinate) {
  final match = RegExp(r'^([A-Z]{1,3})[1-9][0-9]*$').firstMatch(coordinate);
  if (match == null) throw const FormatException(_invalidWorkbook);
  var column = 0;
  for (final code in match[1]!.codeUnits) {
    column = column * 26 + code - 64;
  }
  return column - 1;
}

Iterable<XmlElement> _children(XmlElement node, String local) =>
    node.childElements.where(
      (element) =>
          element.name.local == local &&
          _spreadsheetNamespaces.contains(element.name.namespaceUri),
    );

XmlElement? _child(XmlElement node, String local) {
  for (final element in _children(node, local)) {
    return element;
  }
  return null;
}

String _textRuns(XmlElement element) {
  final text = StringBuffer();
  for (final child in element.childElements) {
    if (!_spreadsheetNamespaces.contains(child.name.namespaceUri)) continue;
    if (child.name.local == 't') {
      text.write(child.innerText);
    } else if (child.name.local == 'r') {
      text.write(_child(child, 't')?.innerText ?? '');
    }
  }
  return text.toString();
}

String _cellText(XmlElement cell, List<String> shared) {
  final raw = _child(cell, 'v')?.innerText ?? '';
  // Preserve the previous no-evaluation behavior for worksheet formulas:
  // Excel stores the expression separately from a potentially stale result.
  final formula = _child(cell, 'f');
  if (formula != null) return formula.innerText;
  switch (cell.getAttribute('t')) {
    case 's':
      final index = int.tryParse(raw.trim());
      if (index == null || index < 0 || index >= shared.length) {
        throw const FormatException(_invalidWorkbook);
      }
      return shared[index];
    case 'inlineStr':
      final inline = _child(cell, 'is');
      return inline == null ? '' : _textRuns(inline);
    case 'b':
      return raw.trim() == '1' ? 'true' : 'false';
    default:
      return raw;
  }
}
