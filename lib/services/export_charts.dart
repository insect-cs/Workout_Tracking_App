import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Small, dependency-free chart widgets and text sparklines used by the
/// diet and workout progress exports.
///
/// The existing tables stay in the exports; these charts are added alongside
/// them so an exported file can be understood without opening the app.
class ExportCharts {
  const ExportCharts._();

  /// Ten-cell bar such as `█████░░░░░` for 50% of a goal.
  static String sparklineRatio(double ratio, {int width = 10}) {
    final clamped = ratio.isFinite ? ratio.clamp(0.0, 1.0) : 0.0;
    final filled = (clamped * width).round();
    return '█' * filled + '░' * (width - filled);
  }

  /// Bar scaled to a goal/denominator (e.g. consumed kcal vs calorie goal).
  static String sparkline(double value, double goal, {int width = 10}) {
    if (goal <= 0) return '░' * width;
    return sparklineRatio(value / goal, width: width);
  }

  /// Vertical bars for one series. At most 14 columns are drawn so labels
  /// stay readable on an A4 page.
  static pw.Widget barChart(
    List<({String label, double value})> points, {
    PdfColor color = PdfColors.orange,
    double height = 100,
    String emptyLabel = 'No data available for this period.',
  }) {
    if (points.isEmpty) {
      return pw.Text(
        emptyLabel,
        style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
      );
    }
    final shown = points.length > 14
        ? points.sublist(points.length - 14)
        : points;
    final max = shown.fold<double>(
      0,
      (current, point) => point.value > current ? point.value : current,
    );
    final safeMax = max <= 0 ? 1.0 : max;
    const columnWidth = 32.0;
    const barWidth = 16.0;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (shown.length != points.length)
          pw.Text(
            'Showing the most recent ${shown.length} of ${points.length} periods.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
          children: [
            for (final point in shown)
              pw.SizedBox(
                width: columnWidth,
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.end,
                  children: [
                    pw.Text(
                      _formatValue(point.value),
                      style: const pw.TextStyle(fontSize: 7),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Container(
                      width: barWidth,
                      height: _barHeight(point.value, safeMax, height),
                      color: color,
                    ),
                  ],
                ),
              ),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
          children: [
            for (final point in shown)
              pw.SizedBox(
                width: columnWidth,
                child: pw.Text(
                  _shortLabel(point.label),
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 7),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// Paired bars: coloured = actual, grey = goal/target.
  static pw.Widget groupedBarChart(
    List<({String label, double actual, double target})> points, {
    PdfColor actualColor = PdfColors.orange,
    PdfColor targetColor = PdfColors.grey400,
    double height = 100,
    bool showValues = false,
    String valueSuffix = '',
  }) {
    if (points.isEmpty) {
      return barChart(const [], height: height);
    }
    final shown = points.length > 12
        ? points.sublist(points.length - 12)
        : points;
    final max = shown.fold<double>(
      0,
      (current, point) => point.actual > current
          ? point.actual
          : (point.target > current ? point.target : current),
    );
    final safeMax = max <= 0 ? 1.0 : max;
    const columnWidth = 34.0;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (shown.length != points.length)
          pw.Text(
            'Showing the most recent ${shown.length} of ${points.length} days.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
          children: [
            for (final point in shown)
              pw.SizedBox(
                width: columnWidth,
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.end,
                  children: [
                    if (showValues) ...[
                      pw.Text(
                        '${_formatValue(point.actual)}$valueSuffix',
                        style: const pw.TextStyle(fontSize: 7),
                        textAlign: pw.TextAlign.center,
                      ),
                      pw.SizedBox(height: 2),
                    ],
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.center,
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Container(
                          width: 13,
                          height: _barHeight(point.actual, safeMax, height),
                          color: actualColor,
                        ),
                        pw.SizedBox(width: 2),
                        pw.Container(
                          width: 13,
                          height: _barHeight(point.target, safeMax, height),
                          color: targetColor,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
          children: [
            for (final point in shown)
              pw.SizedBox(
                width: columnWidth,
                child: pw.Text(
                  _shortLabel(point.label),
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 7),
                ),
              ),
          ],
        ),
      ],
    );
  }

  static double _barHeight(double value, double max, double height) {
    if (value <= 0) return 1;
    final ratio = (value / max).clamp(0.0, 1.0);
    return (ratio * height).toDouble();
  }

  static String _formatValue(double value) {
    if (value == value.roundToDouble()) return value.round().toString();
    return value.toStringAsFixed(1);
  }

  /// `2026-01-05` / `05/01/2026` -> `01/05`; short labels are kept as-is.
  static String _shortLabel(String label) {
    final parts = label
        .split(RegExp(r'[-/ ]'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length >= 3) return '${parts[parts.length - 2]}/${parts.last}';
    return label.length > 7 ? '${label.substring(0, 6)}…' : label;
  }
}
