import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:invoiceninja_flutter/data/web_client.dart';
import 'package:invoiceninja_flutter/redux/app/app_state.dart';

const _label = 'Paynett Events';
const _client = WebClient();

// Link mutations are independent of invoice/quote saves. Retained fields for
// this document must reload even when their route has not been rebuilt.
final _linkChanges =
    StreamController<({String url, String token})>.broadcast(sync: true);

List<Map<String, dynamic>> _eventList(dynamic data) =>
    (data as List<dynamic>).cast<Map<String, dynamic>>();

String _eventLabel(Map<String, dynamic> event) {
  final date = event['start_date'];
  return date == null ? '${event['name']}' : "${event['name']} · $date";
}

String? _linkLabel(dynamic data) {
  if (data?['configured'] != true) {
    return null;
  }
  final linked = _eventList(data['linked']);
  return linked.isEmpty
      ? 'No event linked'
      : linked.map(_eventLabel).join('\n');
}

String _settingsUrl(Credentials credentials) =>
    '${credentials.url}/paynett_events/settings';

Future<bool> isPaynettEventsConfigured(Credentials credentials) async {
  final data = await _client.get(_settingsUrl(credentials), credentials.token);
  return data['configured'] == true;
}

class PaynettEventField extends StatefulWidget {
  const PaynettEventField({
    super.key,
    required this.credentials,
    required this.documentId,
    required this.isQuote,
    this.allowEdit = true,
    this.summaryBuilder,
    this.webClient = _client,
  });

  final Credentials credentials;
  final String documentId;
  final bool isQuote;
  final bool allowEdit;
  final Widget Function(String label, String? value)? summaryBuilder;
  final WebClient webClient;

  @override
  State<PaynettEventField> createState() => _PaynettEventFieldState();
}

class _PaynettEventFieldState extends State<PaynettEventField> {
  String get _url =>
      '${widget.credentials.url}/paynett_events/${widget.isQuote ? 'quotes' : 'invoices'}/${widget.documentId}';
  late Future<dynamic> _data;
  late final StreamSubscription<({String url, String token})> _subscription;

  @override
  void initState() {
    super.initState();
    _data = _load();
    _subscription = _linkChanges.stream.listen((change) {
      if (change.url == _url && change.token == widget.credentials.token) {
        _reload();
      }
    });
  }

  @override
  void didUpdateWidget(PaynettEventField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.credentials.url != widget.credentials.url ||
        oldWidget.credentials.token != widget.credentials.token ||
        oldWidget.documentId != widget.documentId ||
        oldWidget.isQuote != widget.isQuote ||
        oldWidget.webClient != widget.webClient) {
      _data = _load();
    }
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }

  Future<dynamic> _load() {
    final result = widget.webClient.get(_url, widget.credentials.token);
    // An invalidation can finish before the next frame subscribes to this future.
    result.ignore();
    return result;
  }

  void _reload() {
    final result = _load();
    setState(() {
      _data = result;
    });
  }

  Future<void> _choose(Map<String, dynamic> data) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _EventDialog(
        url: _url,
        token: widget.credentials.token,
        data: data,
        webClient: widget.webClient,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<dynamic>(
      future: _data,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final value = _linkLabel(data);
        final summaryBuilder = widget.summaryBuilder;
        if (summaryBuilder != null) {
          return summaryBuilder(_label, value);
        }
        if (snapshot.hasError) {
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(_label),
            subtitle: Text('${snapshot.error}'),
            trailing: IconButton(
              tooltip: 'Retry',
              icon: const Icon(Icons.refresh),
              onPressed: _reload,
            ),
          );
        }

        if (value == null) {
          return const SizedBox.shrink();
        }
        final canEdit = widget.allowEdit &&
            snapshot.connectionState == ConnectionState.done &&
            data['can_edit'] == true;

        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(_label),
          subtitle: Text(value),
          trailing: canEdit ? const Icon(Icons.event) : null,
          onTap: canEdit ? () => _choose(data as Map<String, dynamic>) : null,
        );
      },
    );
  }
}

class _EventDialog extends StatefulWidget {
  const _EventDialog({
    required this.url,
    required this.token,
    required this.data,
    required this.webClient,
  });

  final String url;
  final String token;
  final Map<String, dynamic> data;
  final WebClient webClient;

  @override
  State<_EventDialog> createState() => _EventDialogState();
}

class _EventDialogState extends State<_EventDialog> {
  final _search = TextEditingController();
  late final List<Map<String, dynamic>> _events = _eventList(
    widget.data['events'],
  ).toList();
  late bool _hasMore = widget.data['has_more'] == true;
  late bool _canEdit = widget.data['can_edit'] == true;
  late List<Map<String, dynamic>> _linked = _eventList(widget.data['linked']);
  String _query = '';
  int _page = 1;
  bool _busy = false;
  bool _linksCurrent = true;
  String? _saveError;
  String? _refreshError;

  bool get _canMutate => !_busy && _canEdit && _linksCurrent;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({required bool more, bool reconcile = false}) async {
    if (_busy) {
      return;
    }
    final query = more || reconcile ? _query : _search.text.trim();
    final page = more ? _page + 1 : 1;
    setState(() {
      _busy = true;
      _refreshError = null;
    });
    try {
      final url = Uri.parse(
        widget.url,
      ).replace(queryParameters: {'page': '$page', 'search': query});
      final data = await widget.webClient.get(url.toString(), widget.token);
      if (!mounted) {
        return;
      }
      if (data['configured'] != true) {
        setState(() {
          _canEdit = false;
          _linked = [];
          _events.clear();
          _hasMore = false;
        });
        throw 'Connect Paynett Events in Company Details first.';
      }

      final linked = _eventList(data['linked']);
      final events = _eventList(data['events']);
      setState(() {
        _linked = linked;
        _linksCurrent = true;
        _canEdit = data['can_edit'] == true;
        if (!more) {
          _events.clear();
        }
        _events.addAll(events);
        _hasMore = data['has_more'] == true;
        _query = query;
        _page = page;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _linksCurrent = false;
          _refreshError = '$error';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _save(String? eventId) async {
    if (!_canMutate) {
      return;
    }
    final expectedEventIds =
        _linked.map((event) => event['id'] as String).toList();
    setState(() {
      _busy = true;
      _saveError = null;
      _refreshError = null;
    });
    try {
      await widget.webClient.put(
        widget.url,
        widget.token,
        data: jsonEncode({
          'event_id': eventId,
          'expected_event_ids': expectedEventIds,
        }),
      );
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _linksCurrent = false;
          _saveError = '$error';
        });
        await _load(more: false, reconcile: true);
      }
    } finally {
      // A failed response may also mean links changed remotely (including a
      // conflict), so invalidate retained overviews after every save attempt.
      _linkChanges.add((url: widget.url, token: widget.token));
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final linkedIds = _linked.map((event) => event['id']).toSet();

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Link a Paynett Events event'),
        content: SizedBox(
          width: 460,
          height: 340,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                enabled: !_busy,
                maxLength: 255,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _load(more: false),
                decoration: InputDecoration(
                  labelText: 'Search events',
                  counterText: '',
                  suffixIcon: IconButton(
                    tooltip: 'Search',
                    onPressed: _busy ? null : () => _load(more: false),
                    icon: const Icon(Icons.search),
                  ),
                ),
              ),
              if (_busy) const LinearProgressIndicator(),
              for (final error in [_saveError, _refreshError])
                if (error != null)
                  Text(
                    error,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
              if (!_linksCurrent)
                TextButton(
                  onPressed:
                      _busy ? null : () => _load(more: false, reconcile: true),
                  child: const Text('Retry link refresh'),
                ),
              Expanded(
                child: ListView(
                  children: [
                    if (_events.isEmpty && !_busy)
                      const ListTile(title: Text('No events found')),
                    for (final event in _events)
                      ListTile(
                        title: Text(_eventLabel(event)),
                        subtitle: linkedIds.contains(event['id'])
                            ? const Text('Linked')
                            : event['available'] != true
                                ? const Text(
                                    'Already linked to another document')
                                : null,
                        enabled: _canMutate && event['available'] == true,
                        onTap: () => _save(event['id'] as String),
                      ),
                    if (_hasMore)
                      TextButton(
                        onPressed: _busy ? null : () => _load(more: true),
                        child: const Text('Load more'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (_canEdit && _linked.isNotEmpty)
            TextButton(
              onPressed: _canMutate ? () => _save(null) : null,
              child: Text(
                  _linked.length == 1 ? 'Unlink event' : 'Unlink all events'),
            ),
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class PaynettEventsSettings extends StatefulWidget {
  const PaynettEventsSettings({
    super.key,
    required this.credentials,
    required this.configured,
    required this.onConfiguredChanged,
  });

  final Credentials credentials;
  final bool configured;
  final ValueChanged<bool> onConfiguredChanged;

  @override
  State<PaynettEventsSettings> createState() => _PaynettEventsSettingsState();
}

class _PaynettEventsSettingsState extends State<PaynettEventsSettings> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save(String? key) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final credentials = widget.credentials;
      final data = await _client.put(
        _settingsUrl(credentials),
        credentials.token,
        data: jsonEncode({'api_key': key}),
        logData: false,
      );
      if (!mounted ||
          credentials.url != widget.credentials.url ||
          credentials.token != widget.credentials.token) {
        return;
      }
      _key.clear();
      widget.onConfiguredChanged(data['configured'] == true);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final configured = widget.configured;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_busy) const LinearProgressIndicator(),
        Text(configured ? 'Paynett Events connected' : 'Paynett Events setup'),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        TextField(
          controller: _key,
          enabled: !_busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Paynett Events API key',
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: _busy || _key.text.trim().isEmpty
                  ? null
                  : () => _save(_key.text.trim()),
              child: Text(configured ? 'Replace key' : 'Connect'),
            ),
            if (configured)
              TextButton(
                onPressed: _busy ? null : () => _save(null),
                child: const Text('Disconnect'),
              ),
          ],
        ),
      ],
    );
  }
}
