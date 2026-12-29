import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show MultipartFile;
import 'package:invoiceninja_flutter/data/web_client.dart';
import 'package:invoiceninja_flutter/redux/app/app_state.dart';
import 'package:invoiceninja_flutter/ui/app/paynett_events.dart';

Map<String, dynamic> _event(String id) => {
      'id': id,
      'name': 'Event $id',
      'available': true,
    };

class _LinkClient extends WebClient {
  List<String> linked = ['old', 'other'];
  final requests = <String>[];
  final bodies = <Map<String, dynamic>>[];
  bool configured = true;
  bool conflict = false;
  bool refreshFails = false;

  @override
  Future<dynamic> get(String url, String? token,
      {bool rawResponse = false}) async {
    requests.add(url);
    if (refreshFails) {
      throw 'Link refresh failed';
    }
    return {
      'configured': configured,
      'can_edit': true,
      'linked': linked.map(_event).toList(),
      'events': [_event('new')],
      'has_more': false,
    };
  }

  @override
  Future<dynamic> put(String url, String? token,
      {dynamic data,
      MultipartFile? multipartFile,
      bool logData = true,
      String? password,
      String? idToken}) async {
    final body = jsonDecode(data as String) as Map<String, dynamic>;
    bodies.add(body);
    if (conflict) {
      conflict = false;
      linked = ['remote'];
      throw 'Link conflict';
    }
    linked = body['event_id'] == null ? [] : [body['event_id'] as String];
    return <String, dynamic>{};
  }
}

const _credentials = Credentials(url: 'https://example.test', token: 'token');

Widget _field(_LinkClient client, String key,
        {bool isQuote = false,
        bool allowEdit = true,
        String documentId = 'document',
        Credentials credentials = _credentials}) =>
    PaynettEventField(
      key: ValueKey(key),
      credentials: credentials,
      documentId: documentId,
      isQuote: isQuote,
      allowEdit: allowEdit,
      webClient: client,
    );

Future<void> _open(WidgetTester tester, Widget fields) async {
  await tester.binding.setSurfaceSize(const Size(1000, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: fields)));
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(
    of: find.byKey(const ValueKey('editor')),
    matching: find.byType(ListTile),
  ));
  await tester.pumpAndSettle();
}

Finder get _newEvent => find.widgetWithText(ListTile, 'Event new');

void main() {
  testWidgets('summary only includes the event when the company is connected',
      (tester) async {
    Future<void> render(_LinkClient client) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PaynettEventField(
            credentials: _credentials,
            documentId: 'document',
            isQuote: false,
            allowEdit: false,
            webClient: client,
            summaryBuilder: (label, value) => Column(children: [
              const Text('Invoice INV-1'),
              if (value != null) ...[Text(label), Text(value)],
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await render(_LinkClient()..configured = false);
    expect(find.text('Invoice INV-1'), findsOneWidget);
    expect(find.text('Paynett Events'), findsNothing);

    await render(_LinkClient());
    expect(find.text('Invoice INV-1'), findsOneWidget);
    expect(find.text('Paynett Events'), findsOneWidget);
    expect(find.text('Event old\nEvent other'), findsOneWidget);
  });

  for (final isQuote in [false, true]) {
    testWidgets(
        '${isQuote ? 'quote' : 'invoice'} mutation refreshes retained overview only for matching document and credentials',
        (tester) async {
      final client = _LinkClient();
      await _open(
          tester,
          Column(children: [
            _field(client, 'overview', isQuote: isQuote, allowEdit: false),
            _field(client, 'editor', isQuote: isQuote),
            _field(client, 'otherDocument', documentId: 'unrelated'),
            _field(client, 'otherType', isQuote: !isQuote),
            _field(client, 'otherAccount',
                credentials: const Credentials(
                    url: 'https://example.test', token: 'other-token')),
          ]));
      final before = client.requests.length;
      await tester.tap(_newEvent);
      await tester.pumpAndSettle();

      expect(client.bodies, [
        {
          'event_id': 'new',
          'expected_event_ids': ['old', 'other'],
        }
      ]);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('overview')),
              matching: find.text('Event new')),
          findsOneWidget);
      // The editor and retained overview each load the new link once.
      expect(client.requests.length - before, 2);
      expect(
          client.requests.skip(before),
          everyElement(
              contains('/${isQuote ? 'quotes' : 'invoices'}/document')));
    });
  }

  testWidgets('conflict keeps error and retries with reconciled expected IDs',
      (tester) async {
    final client = _LinkClient()..conflict = true;
    await _open(tester, _field(client, 'editor'));
    await tester.tap(_newEvent);
    await tester.pumpAndSettle();

    expect(find.text('Link conflict'), findsOneWidget);
    expect(find.text('Unlink event'), findsOneWidget);
    await tester.tap(find.text('Unlink event'));
    await tester.pumpAndSettle();

    expect(client.bodies, [
      {
        'event_id': 'new',
        'expected_event_ids': ['old', 'other'],
      },
      {
        'event_id': null,
        'expected_event_ids': ['remote'],
      },
    ]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('No event linked'), findsOneWidget);
  });

  testWidgets(
      'failed conflict refresh blocks all mutations until retry succeeds',
      (tester) async {
    final client = _LinkClient()..conflict = true;
    await _open(tester, _field(client, 'editor'));
    client.refreshFails = true;
    await tester.tap(_newEvent);
    await tester.pumpAndSettle();

    expect(find.text('Link conflict'), findsOneWidget);
    // The field behind the dialog may also show its own refresh error.
    expect(find.text('Link refresh failed'), findsWidgets);
    expect(tester.widget<ListTile>(_newEvent).enabled, isFalse);
    expect(
        tester
            .widget<TextButton>(
                find.widgetWithText(TextButton, 'Unlink all events'))
            .onPressed,
        isNull);
    await tester.tap(_newEvent, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(client.bodies, hasLength(1));

    // A failed retry must retain both the save error and disabled mutations.
    await tester.tap(find.text('Retry link refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Link conflict'), findsOneWidget);
    expect(tester.widget<ListTile>(_newEvent).enabled, isFalse);

    client.refreshFails = false;
    await tester.tap(find.text('Retry link refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Link conflict'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Link refresh failed')),
        findsNothing);
    expect(tester.widget<ListTile>(_newEvent).enabled, isTrue);
    await tester.tap(_newEvent);
    await tester.pumpAndSettle();
    expect(client.bodies.last, {
      'event_id': 'new',
      'expected_event_ids': ['remote'],
    });
  });

  testWidgets('failed search refresh also blocks stale link mutations',
      (tester) async {
    final client = _LinkClient();
    await _open(tester, _field(client, 'editor'));
    client.refreshFails = true;
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(_newEvent).enabled, isFalse);
    expect(
        tester
            .widget<TextButton>(
                find.widgetWithText(TextButton, 'Unlink all events'))
            .onPressed,
        isNull);
    expect(client.bodies, isEmpty);

    client.refreshFails = false;
    client.linked = ['refreshed'];
    await tester.tap(find.text('Retry link refresh'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unlink event'));
    await tester.pumpAndSettle();
    expect(client.bodies.single, {
      'event_id': null,
      'expected_event_ids': ['refreshed'],
    });
  });

  testWidgets('linking with no existing links sends an empty expected list',
      (tester) async {
    final client = _LinkClient()..linked = [];
    await _open(tester, _field(client, 'editor'));
    await tester.tap(_newEvent);
    await tester.pumpAndSettle();
    expect(client.bodies.single, {
      'event_id': 'new',
      'expected_event_ids': <String>[],
    });
  });
}
