import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Shared template for administrative and activity reports.
abstract final class KaisaPdfReport {
  static const _forest = PdfColor.fromInt(0xff014631);
  static const _sage = PdfColor.fromInt(0xffeef4f0);
  static const _line = PdfColor.fromInt(0xffd7e2db);
  static const _ink = PdfColor.fromInt(0xff23302a);
  static const _muted = PdfColor.fromInt(0xff54655d);
  static const _gold = PdfColor.fromInt(0xfffdbc19);
  static const _margin = 42.0;

  static String preparedBy(User? user, String role) {
    for (final key in ['full_name', 'display_name', 'name']) {
      final name = user?.userMetadata?[key];
      if (name is String && name.trim().isNotEmpty) return name.trim();
    }
    return role;
  }

  /// Date-only strings are calendar dates, while instants are converted to PHT.
  static String date(Object? value, {bool withTime = false}) {
    final input = value?.toString() ?? '';
    final parsed = value is DateTime ? value : DateTime.tryParse(input);
    if (parsed == null) return '\u2014';
    final hasTime = value is DateTime || input.length > 10;
    final local = hasTime
        ? parsed.toUtc().add(const Duration(hours: 8))
        : parsed;
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final day = '${months[local.month - 1]} ${local.day}, ${local.year}';
    if (!hasTime || !withTime) return day;
    final hour = (local.hour + 11) % 12 + 1;
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day $hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
  }

  static String period(DateTime? start, DateTime? end) => [
    if (start != null) date(_calendar(start)),
    if (end != null) date(_calendar(end)),
  ].join(' \u2013 ');

  static String _calendar(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  static Future<Uint8List> build({
    required String category,
    required String title,
    required String preparedBy,
    required List<String> headings,
    required List<List<String>> rows,
    String? scope,
    String? reference,
    DateTime? generatedAt,
    String dataTitle = 'Report data',
    Map<String, String> summary = const {},
    List<String> notes = const [],
    bool? landscape,
  }) async {
    final generated = generatedAt ?? DateTime.now();
    final reportReference =
        reference ?? 'KAISA-${generated.toUtc().microsecondsSinceEpoch}';
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Inter-Report-Regular.ttf'),
    );
    final semibold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Inter-Report-SemiBold.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Inter-Report-Bold.ttf'),
    );
    Future<pw.MemoryImage> artwork(String name) async {
      final data = await rootBundle.load(
        'assets/images/kaisa_report_$name.png',
      );
      return pw.MemoryImage(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    }

    final mark = await artwork('mark');
    final curves = await artwork('curves');
    final format = (landscape ?? headings.length > 6)
        ? PdfPageFormat.a4.landscape
        : PdfPageFormat.a4;
    final contentWidth = format.width - 2 * _margin;
    final theme = pw.ThemeData.withFont(base: regular, bold: bold);
    final doc = pw.Document(title: title, author: preparedBy, theme: theme);
    final small = pw.TextStyle(fontSize: 9, color: _muted);
    pw.Text label(String value) => pw.Text(
      value,
      style: pw.TextStyle(font: semibold, color: _forest, fontSize: 10),
    );
    pw.Text section(String value) => pw.Text(
      value,
      style: pw.TextStyle(font: bold, color: _forest, fontSize: 14),
    );
    pw.Widget rule() => pw.Divider(color: _line, thickness: .6, height: 16);

    doc.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: format,
          theme: theme,
          margin: const pw.EdgeInsets.fromLTRB(_margin, 106, _margin, 22),
          buildBackground: (_) => pw.FullPage(
            ignoreMargins: true,
            child: pw.Align(
              alignment: pw.Alignment.topCenter,
              child: pw.Container(
                width: format.width,
                height: 82.5,
                decoration: const pw.BoxDecoration(
                  color: _forest,
                  border: pw.Border(
                    bottom: pw.BorderSide(color: _gold, width: 1.5),
                  ),
                ),
                child: pw.Stack(
                  children: [
                    pw.Positioned(
                      right: 0,
                      top: 0,
                      child: pw.Image(curves, height: 81),
                    ),
                    pw.Positioned(
                      left: 19.5,
                      top: 11.5,
                      child: pw.Row(
                        children: [
                          pw.Image(mark, height: 59.5),
                          pw.SizedBox(width: 12),
                          pw.Text(
                            'KAISA',
                            style: pw.TextStyle(
                              font: bold,
                              fontSize: 25,
                              color: PdfColors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        maxPages: 10000,
        footer: (ctx) => pw.Container(
          margin: const pw.EdgeInsets.only(top: 14),
          padding: const pw.EdgeInsets.only(top: 8),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: _line, width: .6)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  label('KAISA CIVIC PORTAL'),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Connect \u2022 Participate \u2022 Impact',
                    style: small,
                  ),
                ],
              ),
              pw.Text(
                'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                style: small,
              ),
            ],
          ),
        ),
        build: (ctx) => [
          pw.Text(
            category.toUpperCase(),
            style: pw.TextStyle(
              font: semibold,
              fontSize: 9,
              letterSpacing: .7,
              color: _forest,
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            title,
            style: pw.TextStyle(font: bold, fontSize: 26, color: _forest),
          ),
          if (scope != null && scope.trim().isNotEmpty) ...[
            pw.SizedBox(height: 5),
            pw.Text(scope, style: pw.TextStyle(fontSize: 10, color: _muted)),
          ],
          pw.SizedBox(height: 11),
          rule(),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (final (name, value) in [
                ('Report reference', reportReference),
                ('Generated on (PHT)', date(generated, withTime: true)),
                ('Prepared by', preparedBy),
              ])
                pw.Expanded(
                  child: pw.Padding(
                    padding: const pw.EdgeInsets.only(right: 12),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(name, style: small),
                        pw.SizedBox(height: 3),
                        pw.Text(
                          value,
                          style: pw.TextStyle(
                            font: semibold,
                            fontSize: 9,
                            color: _ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (summary.isNotEmpty) ...[
            pw.SizedBox(height: 19),
            section('Summary'),
            pw.SizedBox(height: 8),
            pw.Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in summary.entries)
                  pw.Container(
                    width: (contentWidth - 16) / 3,
                    padding: const pw.EdgeInsets.all(10),
                    decoration: pw.BoxDecoration(
                      color: _sage,
                      borderRadius: pw.BorderRadius.circular(5),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          item.value,
                          style: pw.TextStyle(
                            font: bold,
                            fontSize: 21,
                            color: _forest,
                          ),
                        ),
                        pw.SizedBox(height: 3),
                        pw.Text(item.key, style: small),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          pw.SizedBox(height: 20),
          section(dataTitle),
          pw.SizedBox(height: 8),
          if (rows.isEmpty || headings.isEmpty)
            pw.Text('No matching records.', style: small)
          else
            _table(ctx, headings, rows, contentWidth, regular, semibold),
          if (notes.isNotEmpty) ...[
            pw.SizedBox(height: 9),
            rule(),
            section('Report notes'),
            pw.SizedBox(height: 4),
            for (final note in notes)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 4),
                child: pw.Text(note, style: small),
              ),
          ],
        ],
      ),
    );
    return doc.save();
  }

  static pw.Table _table(
    pw.Context ctx,
    List<String> headings,
    List<List<String>> rows,
    double width,
    pw.Font regular,
    pw.Font semibold,
  ) {
    final count = headings.length;
    final numeric = RegExp(r'^[+-]?\d[\d,]*(?:\.\d+)?%?$');
    final numbers = [
      for (var i = 0; i < count; i++)
        rows.any((r) => i < r.length && numeric.hasMatch(r[i].trim())) &&
            rows.every(
              (r) =>
                  i >= r.length ||
                  numeric.hasMatch(r[i].trim()) ||
                  const ['', '\u2014', 'N/A'].contains(r[i].trim()),
            ),
    ];
    final weights = List.generate(
      count,
      (i) => numbers[i]
          ? .67
          : i == 0
          ? 1.25
          : 1.0,
    );
    final weightsTotal = weights.reduce((a, b) => a + b);
    final widths = weights.map((w) => width * w / weightsTotal).toList();
    final size = count > 9
        ? 7.0
        : count > 6
        ? 8.0
        : 9.0;
    final font = regular.getFont(ctx);
    const lineLimit = 26;
    pw.Widget cell(
      String value,
      int column, {
      bool header = false,
      PdfColor? ink,
    }) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: pw.Text(
        value,
        textAlign: numbers[column] ? pw.TextAlign.right : pw.TextAlign.left,
        style: pw.TextStyle(
          font: header ? semibold : regular,
          fontSize: size,
          color: header ? PdfColors.white : ink ?? _ink,
        ),
      ),
    );

    return pw.Table(
      columnWidths: {
        for (var i = 0; i < count; i++) i: pw.FixedColumnWidth(widths[i]),
      },
      border: const pw.TableBorder(
        horizontalInside: pw.BorderSide(color: _line, width: .4),
      ),
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: _forest),
          children: [
            for (var i = 0; i < count; i++) cell(headings[i], i, header: true),
          ],
        ),
        for (final (index, row) in rows.indexed)
          ..._splitRow(
            row,
            count,
            lineLimit,
            (value, column) => _wrap(
              value,
              (s) =>
                  font.stringMetrics(s).advanceWidth * size <=
                  widths[column] - 13,
            ),
          ).map(
            (values) => pw.TableRow(
              decoration: pw.BoxDecoration(
                color: index.isEven ? _sage : PdfColors.white,
              ),
              children: [
                for (var i = 0; i < count; i++)
                  cell(
                    values[i],
                    i,
                    ink: i < row.length ? _status(row[i]) : null,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  static Iterable<List<String>> _splitRow(
    List<String> row,
    int count,
    int limit,
    List<String> Function(String, int) wrap,
  ) sync* {
    final columns = [
      for (var i = 0; i < count; i++) wrap(i < row.length ? row[i] : '', i),
    ];
    final longest = columns
        .map((c) => c.length)
        .reduce((a, b) => a > b ? a : b);
    for (var start = 0; start < longest; start += limit) {
      yield [
        for (final lines in columns) lines.skip(start).take(limit).join('\n'),
      ];
    }
  }

  static List<String> _wrap(String value, bool Function(String) fits) {
    final lines = <String>[];
    for (final paragraph in value.split('\n')) {
      var line = '';
      for (final word in paragraph.trim().split(RegExp(r'\s+'))) {
        final candidate = line.isEmpty ? word : '$line $word';
        if (fits(candidate)) {
          line = candidate;
          continue;
        }
        if (line.isNotEmpty) lines.add(line);
        line = '';
        if (fits(word)) {
          line = word;
          continue;
        }
        for (final rune in word.runes) {
          final char = String.fromCharCode(rune);
          if (line.isNotEmpty && !fits('$line$char')) {
            lines.add(line);
            line = '';
          }
          line += char;
        }
      }
      lines.add(line);
    }
    return lines;
  }

  static PdfColor? _status(String value) =>
      switch (value.trim().toLowerCase().replaceAll('_', ' ')) {
        'approved' ||
        'active' ||
        'completed' ||
        'verified' => const PdfColor.fromInt(0xff176643),
        'pending' || 'under review' => const PdfColor.fromInt(0xff855c09),
        'rejected' ||
        'suspended' ||
        'cancelled' ||
        'canceled' => const PdfColor.fromInt(0xff9d2929),
        'archived' || 'inactive' => _muted,
        _ => null,
      };
}
