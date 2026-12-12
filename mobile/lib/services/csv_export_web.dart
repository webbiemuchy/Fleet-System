import 'dart:convert';
import 'dart:html' as html;

Future<void> exportCsv(String filename, String contents) async {
  final blob = html.Blob([utf8.encode(contents)], 'text/csv;charset=utf-8');
  final url = html.Url.createObjectUrlFromBlob(blob);
  final link = html.AnchorElement(href: url)
    ..download = filename
    ..style.display = 'none';
  html.document.body?.children.add(link);
  link.click();
  link.remove();
  html.Url.revokeObjectUrl(url);
}
