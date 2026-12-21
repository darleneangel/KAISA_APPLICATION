import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../resident/widgets/kaisa_resident_design.dart';
import 'verification_review_design.dart';

typedef ReportCount = ({String label, int count});

class ReportChartPanel extends StatelessWidget {
  const ReportChartPanel({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return VerificationPanel(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

class ReportDistribution extends StatelessWidget {
  const ReportDistribution({super.key, required this.counts});

  final List<ReportCount> counts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = counts.fold(0, (sum, row) => sum + row.count);
    if (total == 0) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: Text('No records in this scope.')),
      );
    }
    final palette = [
      theme.colorScheme.primary,
      const Color(0xfffdbc19),
      theme.colorScheme.tertiary,
      theme.colorScheme.secondary,
    ];
    Color colorAt(int index) => index < palette.length
        ? palette[index]
        : HSLColor.fromAHSL(
            1,
            (index * 137.5) % 360,
            .56,
            theme.brightness == Brightness.dark ? .66 : .38,
          ).toColor();
    return LayoutBuilder(
      builder: (context, bounds) {
        final diameter = math.min(150.0, bounds.maxWidth);
        final donut = SizedBox.square(
          dimension: diameter,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  sectionsSpace: counts.length > 1 ? 2 : 0,
                  centerSpaceRadius: diameter * .29,
                  sections: [
                    for (final (i, row) in counts.indexed)
                      if (row.count > 0)
                        PieChartSectionData(
                          value: row.count.toDouble(),
                          color: colorAt(i),
                          radius: diameter * .12,
                          showTitle: false,
                        ),
                  ],
                ),
                duration: Duration.zero,
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$total',
                    style: KaisaTypography.metric(
                      theme.textTheme.headlineMedium!,
                    ),
                  ),
                  Text('Total records', style: theme.textTheme.labelSmall),
                ],
              ),
            ],
          ),
        );
        final legend = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, row) in counts.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.circle, size: 9, color: colorAt(i)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(row.label)),
                    Text(
                      '${row.count} · ${(100 * row.count / total).toStringAsFixed(1)}%',
                      style: theme.textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
          ],
        );
        return bounds.maxWidth >= 400
            ? Row(
                children: [
                  donut,
                  const SizedBox(width: 18),
                  Expanded(child: legend),
                ],
              )
            : Wrap(
                alignment: WrapAlignment.center,
                runSpacing: 8,
                children: [
                  donut,
                  SizedBox(width: bounds.maxWidth, child: legend),
                ],
              );
      },
    );
  }
}

class ReportRankedBars extends StatelessWidget {
  const ReportRankedBars({
    super.key,
    required this.counts,
    this.signed = false,
  });

  final List<ReportCount> counts;
  final bool signed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (counts.isEmpty) return const Text('No records in this scope.');
    final maximum = counts.fold(
      1,
      (max, row) => math.max(max, row.count.abs()),
    );
    return Column(
      children: [
        for (final row in counts)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text(row.label)),
                    Text('${signed && row.count > 0 ? '+' : ''}${row.count}'),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: row.count.abs() / maximum,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(999),
                  backgroundColor: colors.surfaceContainerHighest,
                  color: row.count < 0 ? colors.error : colors.primary,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class ReportCumulativeGrowth extends StatelessWidget {
  const ReportCumulativeGrowth({
    super.key,
    required this.residents,
    required this.organizations,
  });

  final List<ReportCount> residents;
  final List<ReportCount> organizations;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const gold = Color(0xffe4a611);
    final months = {
      for (final row in residents) row.label,
      for (final row in organizations) row.label,
    }.toList()..sort();
    final residentCounts = {for (final row in residents) row.label: row.count};
    final organizationCounts = {
      for (final row in organizations) row.label: row.count,
    };
    List<FlSpot> cumulative(Map<String, int> counts) {
      var total = 0;
      return [
        for (final (i, month) in months.indexed)
          FlSpot(i.toDouble(), (total += counts[month] ?? 0).toDouble()),
      ];
    }

    final residentSpots = cumulative(residentCounts);
    final organizationSpots = cumulative(organizationCounts);
    final ceiling = months.isEmpty
        ? 1.0
        : math.max(
            1.0,
            math.max(residentSpots.last.y, organizationSpots.last.y),
          );
    final interval = math.max(1, (ceiling / 4).ceil()).toDouble();
    final legend = Wrap(
      spacing: 18,
      runSpacing: 8,
      children: [
        for (final (label, color) in [
          ('Resident profiles', colors.primary),
          ('Organizations', gold),
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 10, color: color),
              const SizedBox(width: 6),
              Text(label, style: theme.textTheme.labelMedium),
            ],
          ),
      ],
    );
    if (months.isEmpty) return const Text('No monthly records in this period.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        legend,
        const SizedBox(height: 12),
        SizedBox(
          height: 238,
          child: LayoutBuilder(
            builder: (context, box) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: math.max(box.maxWidth, months.length * 59.0),
                  height: 238,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 15, top: 10),
                    child: LineChart(
                      LineChartData(
                        minY: 0,
                        maxY:
                            interval * math.max(1, (ceiling / interval).ceil()),
                        minX: 0,
                        maxX: math.max(1, months.length - 1).toDouble(),
                        gridData: FlGridData(
                          drawVerticalLine: false,
                          horizontalInterval: interval,
                          getDrawingHorizontalLine: (_) => FlLine(
                            color: colors.outlineVariant,
                            strokeWidth: 1,
                          ),
                        ),
                        borderData: FlBorderData(show: false),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 42,
                              interval: interval,
                              getTitlesWidget: (value, _) => Text(
                                '${value.toInt()}',
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 31,
                              interval: 1,
                              getTitlesWidget: (value, _) {
                                final index = value.toInt();
                                if (index < 0 || index >= months.length) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: Text(
                                    months[index],
                                    style: theme.textTheme.labelSmall,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        lineBarsData: [
                          for (final (points, color) in [
                            (residentSpots, colors.primary),
                            (organizationSpots, gold),
                          ])
                            LineChartBarData(
                              spots: points,
                              color: color,
                              barWidth: 3,
                              dotData: const FlDotData(show: true),
                            ),
                        ],
                        lineTouchData: LineTouchData(
                          touchTooltipData: LineTouchTooltipData(
                            fitInsideHorizontally: true,
                            fitInsideVertically: true,
                            getTooltipItems: (spots) => [
                              for (final spot in spots)
                                LineTooltipItem(
                                  '${months[spot.x.toInt()]} · ${spot.barIndex == 0 ? 'Residents' : 'Organizations'}: ${spot.y.toInt()}',
                                  TextStyle(
                                    color: colors.onInverseSurface,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                            getTooltipColor: (_) => colors.inverseSurface,
                          ),
                        ),
                      ),
                      duration: Duration.zero,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Period totals: ${residentSpots.last.y.toInt()} new resident profiles and ${organizationSpots.last.y.toInt()} new organizations.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
