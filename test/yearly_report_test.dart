import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:invoiceninja_flutter/data/models/static/currency_model.dart';
import 'package:invoiceninja_flutter/redux/app/app_state.dart';
import 'package:invoiceninja_flutter/redux/ui/pref_state.dart';
import 'package:invoiceninja_flutter/ui/reports/reports_screen.dart';
import 'package:invoiceninja_flutter/ui/reports/yearly_report_data.dart';
import 'package:invoiceninja_flutter/utils/localization.dart';
import 'package:redux/redux.dart';

void main() {
  late List<Uri> requests;
  List<Map<String, dynamic>>? currencies;
  const category = 'Office equipment and maintenance';
  final usd = {
    'currency_id': '1',
    'currency_name': 'US Dollar',
    'currency_code': 'USD',
    'payments': [
      {
        'month': 4,
        'total': 70,
        'invoice_statuses': {'4': 70}
      },
      {
        'month': 1,
        'total': '120.05',
        'invoice_statuses': {'4': '90.05', '0': 30}
      },
      {
        'month': 1,
        'total': 10,
        'invoice_statuses': {'99': 10}
      },
    ],
    'expenses': [
      {
        'category': category,
        'months': [10, '20.01', 0, 90],
        'total': '120.01'
      },
      {
        'category': 'Travel',
        'months': [2, 3],
        'total': 5
      },
    ],
  };

  setUp(() {
    requests = [];
    currencies = null;
  });

  http.Client createClient() => MockClient((request) async {
        requests.add(request.url);
        final year = request.url.queryParameters['year'];
        return http.Response(
          jsonEncode({
            'data': {
              'currencies': currencies ??
                  [
                    {
                      'currency_id': '1',
                      'currency_name': 'Report $year',
                      'currency_code': 'USD',
                      'payments': [],
                      'expenses': [],
                    },
                  ],
            },
          }),
          200,
          headers: {
            'x-app-version': '5.11.66',
            'x-minimum-client-version': '5.0.0',
          },
        );
      });

  Future<void> settleReport(WidgetTester tester) async {
    // WebClient decodes JSON in an isolate, which needs real async time.
    await tester.runAsync(() async {
      final timeout = Stopwatch()..start();
      do {
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      } while (timeout.elapsed < const Duration(seconds: 10));
    });
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();
  }

  Future<void> pumpReport(WidgetTester tester,
      {String locale = 'en', bool dark = false}) async {
    final state = AppState(
      prefState: PrefState(),
      reportErrors: false,
      isWhiteLabeled: false,
      url: 'https://example.com/api/v1',
    ).rebuild((b) {
      for (final entry in {'1': 'USD', '2': 'GBP'}.entries) {
        b.staticState.currencyMap[entry.key] = CurrencyEntity().rebuild((c) => c
          ..id = entry.key
          ..code = entry.value
          ..decimalSeparator = '.'
          ..thousandSeparator = ',');
      }
    });
    await tester.pumpWidget(
      StoreProvider<AppState>(
        store: Store<AppState>((state, action) => state, initialState: state),
        child: MaterialApp(
          theme: ThemeData(
              useMaterial3: false,
              brightness: dark ? Brightness.dark : Brightness.light),
          localizationsDelegates: const [
            AppLocalizationsDelegate(),
            ...GlobalMaterialLocalizations.delegates
          ],
          locale: Locale(locale),
          supportedLocales: const [Locale('en'), Locale('fr'), Locale('de')],
          home: Scaffold(
            body: SingleChildScrollView(child: YearlyReportView(state: state)),
          ),
        ),
      ),
    );
    await settleReport(tester);
  }

  testWidgets('loads other years as they are entered without validation errors',
      (tester) async {
    await http.runWithClient(() async {
      await pumpReport(tester);
      final currentYear = DateTime.now().year;
      expect(requests.single.queryParameters['year'], '$currentYear');
      expect(requests.single.queryParameters['convert_to_main_currency'], '1');
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isTrue);

      for (final year in [currentYear - 1, currentYear + 1, currentYear]) {
        await tester.enterText(find.byType(TextFormField), '$year');
        await settleReport(tester);

        expect(
          tester
              .state<FormFieldState<String>>(find.byType(TextFormField))
              .hasError,
          isFalse,
        );
        expect(requests.last.queryParameters['year'], '$year');
        expect(find.text('Report $year (USD)'), findsOneWidget);
      }

      final requestCount = requests.length;
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settleReport(tester);
      expect(requests, hasLength(requestCount));

      await tester.tap(find.byType(SwitchListTile));
      await settleReport(tester);
      expect(requests.last.queryParameters['year'], '$currentYear');
      expect(requests.last.queryParameters['convert_to_main_currency'], '0');
      await tester.tap(find.byIcon(Icons.chevron_left));
      await settleReport(tester);
      expect(requests.last.queryParameters['year'], '${currentYear - 1}');
      expect(requests.last.queryParameters['convert_to_main_currency'], '0');
      await tester.tap(find.byType(SwitchListTile));
      await settleReport(tester);
      expect(requests.last.queryParameters['convert_to_main_currency'], '1');
    }, createClient);
  });

  testWidgets('rejects invalid years and recovers when a valid year is entered',
      (tester) async {
    await http.runWithClient(() async {
      await pumpReport(tester);
      for (final value in ['', '202', '1899', '10000', 'abcd']) {
        await tester.enterText(find.byType(TextFormField), value);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settleReport(tester);

        expect(
          tester
              .state<FormFieldState<String>>(find.byType(TextFormField))
              .hasError,
          isTrue,
        );
        expect(requests, hasLength(1));
      }

      for (final year in [1900, 9999]) {
        await tester.enterText(find.byType(TextFormField), '$year');
        await settleReport(tester);
        expect(
          tester
              .state<FormFieldState<String>>(find.byType(TextFormField))
              .hasError,
          isFalse,
        );
        expect(requests.last.queryParameters['year'], '$year');
        expect(find.text('Report $year (USD)'), findsOneWidget);
      }
    }, createClient);
  });
  test('aggregates sparse months and status columns in integer hundredths', () {
    final report = YearlyReportData.fromJson(usd);
    expect(report.months, hasLength(12));
    expect(report.months.first.payments, 13005);
    expect(report.months[2].net, 0);
    expect(report.statuses.map((status) => status.label), ['4', '99', '0']);
    expect(report.statuses.map((status) => status.total), [16005, 1000, 3000]);
    expect(report.categories.map((category) => category.total), [12001, 500]);
    expect(report.quarters.map((period) => period.net), [9504, -2000, 0, 0]);
    expect(report.total.payments, 20005);
    expect(report.total.expenses, 12501);
    expect(report.total.net, 7504);
  });

  test('uses server totals, handles credits and ignores invalid months', () {
    final report = YearlyReportData.fromJson({
      ...usd,
      'payments': [
        {'month': 0, 'total': 40},
        {'month': 13, 'total': 50},
        {
          'month': '12',
          'total': '-15.93',
          'invoice_statuses': {'4': 10}
        },
      ],
      'expenses': [
        {
          'category': 'Credit',
          'months': [-2],
          'total': -3
        },
        {
          'category': 'No total',
          'months': [1.5, 'NaN']
        },
      ],
    });
    expect(report.total.payments, -1593);
    expect(report.total.expenses, -150);
    expect(report.months.first.expenses, -50);
    expect(report.quarters.last.net, -1593);
    expect(report.total.net, -1443);
  });

  testWidgets(
      'shows annual, quarterly and monthly amounts with both breakdowns',
      (tester) async {
    currencies = [usd];
    await http.runWithClient(() async {
      await pumpReport(tester);
      expect(find.text('200.05 USD'), findsNWidgets(3));
      expect(find.text('125.01 USD'), findsNWidgets(3));
      expect(find.text('75.04 USD'), findsWidgets);
      expect(find.text('160.05 USD'), findsOneWidget);
      expect(find.text('Unapplied'), findsOneWidget);
      expect(find.text('99'), findsOneWidget);
      expect(find.byTooltip(category), findsNWidgets(2));
      expect(find.text('Jan – Mar'), findsOneWidget);
      expect(find.text('95.04 USD'), findsNWidgets(2));
      expect(find.text('-20.00 USD'), findsOneWidget);
      expect(find.text('January'), findsNWidgets(2));
      const january =
          'January\nPayments  130.05 USD\nExpenses  12.00 USD\nNet  118.05 USD';
      await tester.tap(find.byTooltip(january));
      await tester.pumpAndSettle();
      expect(find.text(january, findRichText: true), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.ensureVisible(find.text('Monthly'));
      await tester.tap(find.text('Monthly'));
      await tester.pumpAndSettle();
      expect(find.text('January'), findsNWidgets(3));
      expect(find.text('Jan – Mar'), findsNothing);
      expect(find.text('118.05 USD'), findsNWidgets(2));
      expect(find.text('-23.01 USD'), findsOneWidget);
      expect(requests, hasLength(1));
    }, createClient);
  });

  testWidgets('keeps currency groups separate on a narrow dark screen',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    currencies = [
      usd,
      {
        'currency_id': '2',
        'currency_code': 'GBP',
        'currency_name': 'Pound sterling',
        'payments': [
          {'month': 12, 'total': -7}
        ],
        'expenses': [],
      }
    ];
    await http.runWithClient(() async {
      await pumpReport(tester, locale: 'fr', dark: true);
      expect(find.text('US Dollar (USD)'), findsOneWidget);
      expect(find.text('Pound sterling (GBP)'), findsOneWidget);
      expect(find.text('Comparaison mensuelle'), findsNWidgets(2));
      expect(find.text('-7.00 GBP'), findsWidgets);
      expect(find.text('200.05 USD'), findsWidgets);
      expect(find.text('193.05 USD'), findsNothing);
      final firstMonth = find.text('Janvier').first;
      final firstValue = find.text('90.05 USD').first;
      await tester.ensureVisible(firstMonth);
      final monthPosition = tester.getTopLeft(firstMonth);
      final initialValuePosition = tester.getTopLeft(firstValue);
      final table = find
          .byWidgetPredicate((widget) =>
              widget is SingleChildScrollView &&
              widget.scrollDirection == Axis.horizontal)
          .at(1);
      await tester.ensureVisible(table);
      await tester.drag(table, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(firstMonth).dx, monthPosition.dx);
      expect(
          tester.getTopLeft(firstValue).dx, lessThan(initialValuePosition.dx));
      expect(tester.takeException(), isNull);
    }, createClient);
  });

  testWidgets('displays an empty report in German without fabricating totals',
      (tester) async {
    currencies = [];
    await http.runWithClient(() async {
      await pumpReport(tester, locale: 'de');
      expect(find.text('In Hauptwährung umrechnen'), findsOneWidget);
      expect(find.byType(DataTable), findsNothing);
      expect(find.text('Monatsvergleich'), findsNothing);
      expect(
          find.text(AppLocalization(const Locale('de')).empty), findsOneWidget);
    }, createClient);
  });
}
