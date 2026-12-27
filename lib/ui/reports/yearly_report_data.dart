// The yearly endpoint rounds each monthly amount to two decimal places.
// Add integer hundredths so totals and running balances reconcile exactly.
int _hundredths(dynamic value) {
  final number = value is num ? value : num.tryParse('$value');
  return number != null && number.isFinite ? (number * 100).round() : 0;
}

int _sum(Iterable<int> values) => values.fold(0, (sum, value) => sum + value);

class PeriodTotals {
  const PeriodTotals(this.payments, this.expenses);

  final int payments;
  final int expenses;

  int get net => payments - expenses;
}

class YearlyBreakdown {
  YearlyBreakdown(this.label, this.months, {int? total})
      : total = total ?? _sum(months);

  final String label;
  final List<int> months;
  final int total;
}

/// One currency as returned by the server, which handles any conversion.
class YearlyReportData {
  YearlyReportData._({
    required this.currencyId,
    required this.currencyCode,
    required this.currencyName,
    required this.months,
    required this.statuses,
    required this.categories,
  });

  factory YearlyReportData.fromJson(Map currency) {
    final payments = List.filled(12, 0);
    final statuses = <String, List<int>>{};
    for (final row in currency['payments'] as List? ?? []) {
      final month = int.tryParse('${row['month']}');
      if (month == null || month < 1 || month > 12) {
        continue;
      }

      // The payment total already accounts for refunds and unapplied amounts.
      payments[month - 1] += _hundredths(row['total']);
      final amounts = row['invoice_statuses'];
      if (amounts is Map) {
        for (final entry in amounts.entries) {
          final values =
              statuses.putIfAbsent('${entry.key}', () => List.filled(12, 0));
          values[month - 1] += _hundredths(entry.value);
        }
      }
    }

    final ids = statuses.keys.toList()
      ..sort((a, b) {
        // Keep unapplied payments after the invoice statuses.
        if (a == '0' || b == '0') {
          return a == b ? 0 : (a == '0' ? 1 : -1);
        }
        return (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0);
      });

    final categories = <YearlyBreakdown>[];
    for (final row in currency['expenses'] as List? ?? []) {
      final values = row['months'] as List? ?? [];
      categories.add(YearlyBreakdown(
        '${row['category']}',
        List.generate(
            12, (i) => i < values.length ? _hundredths(values[i]) : 0),
        total: row['total'] == null ? null : _hundredths(row['total']),
      ));
    }

    return YearlyReportData._(
      currencyId: '${currency['currency_id']}',
      currencyCode: '${currency['currency_code']}',
      currencyName: '${currency['currency_name']}',
      months: List.generate(
          12,
          (i) => PeriodTotals(
                payments[i],
                _sum(categories.map((category) => category.months[i])),
              )),
      statuses: [for (final id in ids) YearlyBreakdown(id, statuses[id]!)],
      categories: categories,
    );
  }

  final String currencyId;
  final String currencyCode;
  final String currencyName;
  final List<PeriodTotals> months;
  final List<YearlyBreakdown> statuses;
  final List<YearlyBreakdown> categories;

  late final total = PeriodTotals(
    _sum(months.map((month) => month.payments)),
    _sum(categories.map((category) => category.total)),
  );

  late final quarters = List.generate(4, (index) {
    final quarter = months.skip(index * 3).take(3);
    return PeriodTotals(
      _sum(quarter.map((month) => month.payments)),
      _sum(quarter.map((month) => month.expenses)),
    );
  });
}
