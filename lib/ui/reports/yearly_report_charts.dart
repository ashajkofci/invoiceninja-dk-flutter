import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:invoiceninja_flutter/ui/reports/yearly_report_data.dart';
import 'package:invoiceninja_flutter/utils/localization.dart';

class YearlyReportCharts extends StatelessWidget {
  const YearlyReportCharts({
    super.key,
    required this.data,
    required this.months,
    required this.shortMonths,
    required this.money,
  });

  final YearlyReportData data;
  final List<String> months;
  final List<String> shortMonths;
  final String Function(int) money;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final payments = dark ? const Color(0xff55cfc0) : const Color(0xff087f76);
    final expenses = dark ? const Color(0xffffb36e) : const Color(0xffcd6817);
    final net = data.total.net < 0
        ? theme.colorScheme.error
        : dark
            ? const Color(0xff8dbaff)
            : const Color(0xff2468ac);
    final l = AppLocalization.of(context)!;

    Widget metric(String label, int value, Color color, IconData icon) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: dark ? .12 : .07),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              Flexible(child: Text(label, style: theme.textTheme.bodyMedium)),
            ]),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(money(value),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  )),
            ),
          ],
        ),
      );
    }

    final metrics = [
      metric(l.payments, data.total.payments, payments, Icons.south_west),
      metric(l.expenses, data.total.expenses, expenses, Icons.north_east),
      metric(l.lookup('payments_minus_expenses'), data.total.net, net,
          Icons.balance_outlined),
    ];
    final chart = _MonthlyChart(
      months: months,
      shortMonths: shortMonths,
      values: data.months,
      money: money,
      paymentColor: payments,
      expenseColor: expenses,
    );
    final categories = data.categories.where((c) => c.total > 0).toList()
      ..sort((a, b) => b.total.compareTo(a.total));

    return LayoutBuilder(builder: (context, size) {
      final width = size.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      final ranking = _CategoryChart(
        categories: categories,
        color: expenses,
        money: money,
        total: data.categories.any((category) => category.total < 0)
            ? null
            : data.total.expenses,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (width >= 620)
            Row(children: [
              for (final metric in metrics) ...[
                if (metric != metrics.first) const SizedBox(width: 12),
                Expanded(child: metric),
              ],
            ])
          else
            for (final metric in metrics) ...[
              if (metric != metrics.first) const SizedBox(height: 8),
              metric,
            ],
          const SizedBox(height: 24),
          if (width >= 900 && categories.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: chart),
                const SizedBox(width: 36),
                Expanded(flex: 2, child: ranking),
              ],
            )
          else ...[
            chart,
            if (categories.isNotEmpty) ...[
              const SizedBox(height: 24),
              ranking,
            ],
          ],
        ],
      );
    });
  }
}

class _MonthlyChart extends StatelessWidget {
  const _MonthlyChart({
    required this.months,
    required this.shortMonths,
    required this.values,
    required this.money,
    required this.paymentColor,
    required this.expenseColor,
  });

  final List<String> months;
  final List<String> shortMonths;
  final List<PeriodTotals> values;
  final String Function(int) money;
  final Color paymentColor;
  final Color expenseColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalization.of(context)!;
    final labelStyle = theme.textTheme.bodySmall;
    final compact = NumberFormat.compact(locale: l.localeCode);
    final series = values.expand((v) => [v.payments, v.expenses]);
    final high = series.fold(0, math.max);
    final low = series.fold(0, math.min);
    // Round the grid interval up to a readable value and keep zero on a tick.
    final target = high == low ? 100 : math.max(1, (high - low) / 4);
    final magnitude = math.pow(10, (math.log(target) / math.ln10).floor());
    final step = [1, 2, 2.5, 5, 10]
        .map((n) => (n * magnitude).ceil())
        .firstWhere((n) => n >= target);
    final top = high == low ? 4 : (high / step).ceil();
    final bottom = (low / step).floor();
    const height = 176.0;
    final scale = height / ((top - bottom) * step);
    final zero = top * step * scale;
    const axis = 48.0;

    Widget legend(String label, Color color) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            )),
        const SizedBox(width: 6),
        Text(label, style: theme.textTheme.bodyMedium),
      ]);
    }

    Widget bar(int value, Color color) {
      final length = value.abs() * scale;
      return Flexible(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 21),
          margin: EdgeInsets.only(
              top: value < 0 ? zero : math.max(0, zero - length)),
          height: length,
          decoration: BoxDecoration(
            color: color,
            borderRadius: value < 0
                ? const BorderRadius.vertical(bottom: Radius.circular(3))
                : const BorderRadius.vertical(top: Radius.circular(3)),
          ),
        ),
      );
    }

    Widget group(int i) {
      final value = values[i];
      return Expanded(
        child: Tooltip(
          triggerMode: TooltipTriggerMode.tap,
          message: '${months[i]}\n${l.payments}  ${money(value.payments)}\n'
              '${l.expenses}  ${money(value.expenses)}\n${l.net}  ${money(value.net)}',
          child: LayoutBuilder(builder: (context, size) {
            return Column(children: [
              SizedBox(
                height: height,
                child: FractionallySizedBox(
                  widthFactor: .73,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bar(value.payments, paymentColor),
                      const SizedBox(width: 2),
                      bar(value.expenses, expenseColor),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(size.maxWidth >= 30 ? shortMonths[i] : months[i][0],
                    style: labelStyle),
              ),
            ]);
          }),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 8,
          children: [
            Text(l.lookup('monthly_comparison'),
                style: theme.textTheme.titleMedium),
            Wrap(spacing: 16, children: [
              legend(l.payments, paymentColor),
              legend(l.expenses, expenseColor),
            ]),
          ],
        ),
        const SizedBox(height: 26),
        Stack(clipBehavior: Clip.none, children: [
          for (var tick = bottom; tick <= top; tick++)
            Positioned(
              top: zero - tick * step * scale - 10,
              left: 0,
              right: 0,
              height: 20,
              child: Row(children: [
                SizedBox(
                  width: axis - 8,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(compact.format(tick * step / 100),
                        style: labelStyle),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                    child: Divider(
                  height: 1,
                  color: theme.colorScheme.onSurface
                      .withValues(alpha: tick == 0 ? .32 : .10),
                )),
              ]),
            ),
          Row(children: [
            const SizedBox(width: axis),
            for (var i = 0; i < months.length; i++) group(i),
          ]),
        ]),
      ],
    );
  }
}

class _CategoryChart extends StatelessWidget {
  const _CategoryChart(
      {required this.categories,
      required this.money,
      required this.color,
      required this.total});

  final List<YearlyBreakdown> categories;
  final int? total;
  final String Function(int) money;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalization.of(context)!;
    final percent = NumberFormat.percentPattern(l.localeCode)
      ..maximumFractionDigits = 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l.lookup('top_expense_categories'),
            style: theme.textTheme.titleMedium),
        for (final category in categories.take(5)) ...[
          const SizedBox(height: 15),
          Row(children: [
            Expanded(
                child: Tooltip(
              message: category.label,
              child: Text(category.label,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            )),
            const SizedBox(width: 12),
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerRight,
                fit: BoxFit.scaleDown,
                child: Row(children: [
                  Text(money(category.total),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (total != null) ...[
                    const SizedBox(width: 8),
                    Text(percent.format(category.total / total!),
                        style: theme.textTheme.bodySmall),
                  ],
                ]),
              ),
            ),
          ]),
          const SizedBox(height: 5),
          LinearProgressIndicator(
            // For reports with credits, compare the positive categories
            // against the largest one instead of showing misleading shares.
            value: category.total / (total ?? categories.first.total),
            color: color,
            backgroundColor: color.withValues(alpha: .12),
            minHeight: 5,
            borderRadius: BorderRadius.circular(3),
          ),
        ],
      ],
    );
  }
}
