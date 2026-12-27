import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:invoiceninja_flutter/constants.dart';
import 'package:invoiceninja_flutter/data/web_client.dart';
import 'package:invoiceninja_flutter/redux/app/app_state.dart';
import 'package:invoiceninja_flutter/ui/app/form_card.dart';
import 'package:invoiceninja_flutter/ui/app/forms/decorated_form_field.dart';
import 'package:invoiceninja_flutter/ui/reports/yearly_report_charts.dart';
import 'package:invoiceninja_flutter/ui/reports/yearly_report_data.dart';
import 'package:invoiceninja_flutter/utils/formatting.dart';
import 'package:invoiceninja_flutter/utils/localization.dart';

class YearlyReportView extends StatefulWidget {
  const YearlyReportView({super.key, required this.state, this.reportSelector});

  final AppState state;
  final Widget? reportSelector;

  @override
  State<YearlyReportView> createState() => _YearlyReportViewState();
}

class _YearlyReportViewState extends State<YearlyReportView> {
  int _year = DateTime.now().year;
  late final _yearController = TextEditingController(text: '$_year');
  late Future<List<YearlyReportData>> _future;
  bool _convertToMainCurrency = true;
  bool _monthly = false;

  @override
  void initState() {
    super.initState();
    _future = _loadReport();
  }

  @override
  void dispose() {
    _yearController.dispose();
    super.dispose();
  }

  Future<List<YearlyReportData>> _loadReport() async {
    final response = await const WebClient().get(
      '${widget.state.credentials.url}/reports/yearly?year=$_year&convert_to_main_currency=${_convertToMainCurrency ? 1 : 0}',
      widget.state.credentials.token,
    );
    final payload = response is Map && response['data'] is Map
        ? response['data']
        : response;
    if (payload is! Map) {
      throw const FormatException('Invalid yearly report response');
    }
    final currencies = payload['currencies'] as List? ?? [];
    return currencies.cast<Map>().map(YearlyReportData.fromJson).toList();
  }

  int? _parseYear(String value) {
    final year = int.tryParse(value);
    return year != null && year >= 1900 && year <= 9999 ? year : null;
  }

  void _submitYear(String value) {
    final year = _parseYear(value);
    if (year == null || year == _year) {
      return;
    }

    setState(() {
      _year = year;
      _future = _loadReport();
    });
  }

  Widget _stepYear(int offset) {
    final year = '${_year + offset}';
    return IconButton(
      icon: Icon(offset < 0 ? Icons.chevron_left : Icons.chevron_right),
      tooltip: year,
      onPressed: _parseYear(year) == null
          ? null
          : () {
              _yearController.text = year;
              _submitYear(year);
            },
    );
  }

  Widget _controls(AppLocalization l) {
    final year = Row(children: [
      _stepYear(-1),
      Expanded(
        child: DecoratedFormField(
          label: l.year,
          controller: _yearController,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          showClear: false,
          onChanged: _submitYear,
          onFieldSubmitted: _submitYear,
          decoration: InputDecoration(labelText: l.year, errorMaxLines: 4),
          validator: (value) => _parseYear(value) == null
              ? l.lookup('invalid_report_year')
              : null,
        ),
      ),
      _stepYear(1),
    ]);
    final conversion = SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(l.convertToMainCurrency),
      value: _convertToMainCurrency,
      onChanged: (value) {
        setState(() {
          _convertToMainCurrency = value;
          _future = _loadReport();
        });
      },
    );
    return FormCard(
      child: LayoutBuilder(builder: (context, size) {
        if (size.maxWidth < (widget.reportSelector == null ? 560 : 810)) {
          return Column(children: [
            if (widget.reportSelector != null) ...[
              widget.reportSelector!,
              const SizedBox(height: 12),
            ],
            year,
            conversion,
          ]);
        }
        return Row(children: [
          if (widget.reportSelector != null) ...[
            Expanded(child: widget.reportSelector!),
            const SizedBox(width: 16),
          ],
          SizedBox(width: 218, child: year),
          const SizedBox(width: 24),
          Expanded(child: conversion),
        ]);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalization.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _controls(l),
        FutureBuilder<List<YearlyReportData>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const FormCard(
                  child: Center(child: CircularProgressIndicator()));
            }
            if (snapshot.hasError) {
              return FormCard(children: [
                Text(l.error),
                TextButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: Text(l.refresh),
                  onPressed: () => setState(() => _future = _loadReport()),
                ),
              ]);
            }
            final currencies = snapshot.requireData;
            if (currencies.isEmpty) {
              return FormCard(child: Text(l.empty));
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final data in currencies)
                  _CurrencyReport(
                    data: data,
                    year: _year,
                    monthly: _monthly,
                    onPeriodChanged: (value) =>
                        setState(() => _monthly = value),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _CurrencyReport extends StatelessWidget {
  const _CurrencyReport({
    required this.data,
    required this.year,
    required this.monthly,
    required this.onPeriodChanged,
  });

  final YearlyReportData data;
  final int year;
  final bool monthly;
  final ValueChanged<bool> onPeriodChanged;

  String _status(AppLocalization l, String id) {
    if (id == '0') {
      return l.unapplied;
    }
    final key = kInvoiceStatuses[id];
    return key == null ? id : l.lookup(key);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalization.of(context)!;
    final theme = Theme.of(context);
    final months = [
      l.january,
      l.february,
      l.march,
      l.april,
      l.may,
      l.june,
      l.july,
      l.august,
      l.september,
      l.october,
      l.november,
      l.december,
    ];
    final shortMonths = DateFormat.MMM(l.localeCode).dateSymbols.SHORTMONTHS;
    final amounts = <int, String>{};
    String money(int value) => amounts.putIfAbsent(value, () {
          final formatted = formatNumber(
            value / 100,
            context,
            currencyId: data.currencyId,
            showCurrencyCode: true,
          );
          return formatted == null || formatted.isEmpty
              ? '${(value / 100).toStringAsFixed(2)} ${data.currencyCode}'
              : formatted;
        });

    final periods = monthly ? data.months : data.quarters;
    var running = 0;
    final periodRows = <List<int>>[];
    for (final period in periods) {
      running += period.net;
      periodRows.add([period.payments, period.expenses, period.net, running]);
    }

    Widget breakdown(String title, List<YearlyBreakdown> columns,
        int Function(PeriodTotals) amount,
        {bool payments = false}) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        if (!payments && columns.isEmpty)
          Text(l.empty)
        else
          _AmountsTable(
            money: money,
            labels: months,
            headers: [
              l.month,
              for (final column in columns)
                payments ? _status(l, column.label) : column.label,
              l.total,
            ],
            rows: [
              for (var i = 0; i < months.length; i++)
                [
                  for (final column in columns) column.months[i],
                  amount(data.months[i])
                ],
            ],
            totals: [
              for (final column in columns) column.total,
              amount(data.total)
            ],
          ),
      ]);
    }

    return FormCard(
      isLast: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
                child: Text('${data.currencyName} (${data.currencyCode})',
                    style: theme.textTheme.titleLarge)),
            Text('$year', style: theme.textTheme.titleMedium),
          ]),
          const SizedBox(height: 16),
          YearlyReportCharts(
              data: data,
              months: months,
              shortMonths: shortMonths,
              money: money),
          const Divider(height: 40),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            spacing: 12,
            children: [
              Text(l.overview, style: theme.textTheme.titleMedium),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                      value: false, label: Text(l.lookup('report_quarterly'))),
                  ButtonSegment(
                      value: true, label: Text(l.lookup('report_monthly'))),
                ],
                selected: {monthly},
                onSelectionChanged: (selection) =>
                    onPeriodChanged(selection.single),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _AmountsTable(
            money: money,
            headers: [
              monthly ? l.month : l.period,
              l.payments,
              l.expenses,
              l.net,
              l.lookup('cumulative_net')
            ],
            labels: monthly
                ? months
                : [
                    for (var i = 0; i < 12; i += 3)
                      '${shortMonths[i]} – ${shortMonths[i + 2]}',
                  ],
            rows: periodRows,
            totals: [
              data.total.payments,
              data.total.expenses,
              data.total.net,
              data.total.net
            ],
          ),
          const SizedBox(height: 28),
          breakdown(l.payments, data.statuses, (period) => period.payments,
              payments: true),
          const SizedBox(height: 28),
          breakdown(l.expenses, data.categories, (period) => period.expenses),
        ],
      ),
    );
  }
}

class _AmountsTable extends StatefulWidget {
  const _AmountsTable({
    required this.money,
    required this.headers,
    required this.labels,
    required this.rows,
    required this.totals,
  });

  final String Function(int) money;
  final List<String> headers;
  final List<String> labels;
  final List<List<int>> rows;
  final List<int> totals;

  @override
  State<_AmountsTable> createState() => _AmountsTableState();
}

class _AmountsTableState extends State<_AmountsTable> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalization.of(context)!;
    final tint = theme.colorScheme.onSurface.withValues(alpha: .045);
    final rowHeight = MediaQuery.textScalerOf(context).scale(20) + 22;

    // Keep the month in view when the category or status columns overflow.
    Widget table({required bool labels}) {
      DataRow row(String label, List<int> values, {bool total = false}) {
        final style = TextStyle(
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: total ? FontWeight.bold : null,
        );
        return DataRow(
          color: total ? WidgetStatePropertyAll(tint) : null,
          cells: [
            if (labels)
              DataCell(FittedBox(
                  fit: BoxFit.scaleDown, child: Text(label, style: style)))
            else
              for (final value in values)
                DataCell(Text(widget.money(value), style: style)),
          ],
        );
      }

      return DataTable(
        horizontalMargin: 12,
        columnSpacing: 28,
        headingRowColor: WidgetStatePropertyAll(tint),
        headingRowHeight: rowHeight,
        dataRowMinHeight: rowHeight,
        dataRowMaxHeight: rowHeight,
        columns: [
          if (labels)
            DataColumn(label: Text(widget.headers.first))
          else
            for (final header in widget.headers.skip(1))
              DataColumn(
                numeric: true,
                columnWidth: const IntrinsicColumnWidth(flex: 1),
                label: Tooltip(
                  message: header,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 175),
                    child: Text(header,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ),
        ],
        rows: [
          for (var i = 0; i < widget.rows.length; i++)
            row(widget.labels[i], widget.rows[i]),
          row(l.total, widget.totals, total: true),
        ],
      );
    }

    return LayoutBuilder(
        builder: (context, available) => Row(children: [
              ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: (available.maxWidth * .4).clamp(
                          0.0, MediaQuery.textScalerOf(context).scale(124))),
                  child: table(labels: true)),
              Expanded(child: LayoutBuilder(builder: (context, size) {
                return Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(scrollbars: false),
                    child: SingleChildScrollView(
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minWidth: size.maxWidth),
                        child: table(labels: false),
                      ),
                    ),
                  ),
                );
              })),
            ]));
  }
}
