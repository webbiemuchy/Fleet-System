import 'csv_export_native.dart' if (dart.library.html) 'csv_export_web.dart'
    as exporter;

Future<void> exportCsv(String filename, String contents) =>
    exporter.exportCsv(filename, contents);
