import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:invoiceninja_flutter/data/web_client.dart';
import 'package:invoiceninja_flutter/redux/app/app_state.dart';

const _label = 'Paynett Events';
const _client = WebClient();

List<Map<String, dynamic>> _eventList(dynamic data) =>
    (data as List<dynamic>).cast<Map<String, dynamic>>();

String _eventLabel(Map<String, dynamic> event) {
  final date = event['start_date'];
  return date == null ? '${event['name']}' : "${event['name']} · $date";
}

class PaynettEventField extends StatefulWidget {
  const PaynettEventField({
    super.key,
    required this.credentials,
    required this.documentId,
    required this.isQuote,
    this.allowEdit = true,
  });

  final Credentials credentials;
  final String documentId;
  final bool isQuote;
  final bool allowEdit;

  @override
  State<PaynettEventField> createState() => _PaynettEventFieldState();
}

class _PaynettEventFieldState extends State<PaynettEventField> {
  late final String _url =
      '${widget.credentials.url}/paynett_events/${widget.isQuote ? 'quotes' : 'invoices'}/${widget.documentId}';
  late Future<dynamic> _data = _load();

  Future<dynamic> _load() => _client.get(_url, widget.credentials.token);

  Future<void> _choose(Map<String, dynamic> data) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _EventDialog(
        url: _url,
        token: widget.credentials.token,
        data: data,
      ),
    );
    if (mounted) {
      setState(() => _data = _load());
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<dynamic>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(_label),
            subtitle: Text('${snapshot.error}'),
            trailing: IconButton(
              tooltip: 'Retry',
              icon: const Icon(Icons.refresh),
              onPressed: () => setState(() => _data = _load()),
            ),
          );
        }

        final data = snapshot.data;
        if (data == null) {
          return const ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_label),
            subtitle: Text('Loading event links…'),
          );
        }
        if (data['configured'] != true) {
          return const SizedBox.shrink();
        }

        final linked = _eventList(data['linked']);
        final canEdit = widget.allowEdit &&
            snapshot.connectionState == ConnectionState.done &&
            data['can_edit'] == true;

        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(_label),
          subtitle: Text(
            linked.isEmpty
                ? 'No event linked'
                : linked.map(_eventLabel).join('\n'),
          ),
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
  });

  final String url;
  final String token;
  final Map<String, dynamic> data;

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
  String? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({required bool more, String? saveError}) async {
    final query = more || saveError != null ? _query : _search.text.trim();
    final page = more ? _page + 1 : 1;
    setState(() {
      _busy = true;
      _error = saveError;
    });
    try {
      final url = Uri.parse(
        widget.url,
      ).replace(queryParameters: {'page': '$page', 'search': query});
      final data = await _client.get(url.toString(), widget.token);
      if (!mounted) return;
      if (data['configured'] != true) {
        setState(() {
          _canEdit = false;
          _linked = [];
          _events.clear();
          _hasMore = false;
        });
        throw 'Connect Paynett Events in Company Details first.';
      }

      setState(() {
        _linked = _eventList(data['linked']);
        _canEdit = data['can_edit'] == true;
        if (!more) _events.clear();
        _events.addAll(_eventList(data['events']));
        _hasMore = data['has_more'] == true;
        _query = query;
        _page = page;
      });
    } catch (error) {
      if (mounted) setState(() => _error = saveError ?? '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(String? eventId) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _client.put(
        widget.url,
        widget.token,
        data: jsonEncode({'event_id': eventId}),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) await _load(more: false, saveError: '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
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
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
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
                        enabled:
                            !_busy && _canEdit && event['available'] == true,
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
              onPressed: _busy ? null : () => _save(null),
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
  const PaynettEventsSettings({super.key, required this.credentials});

  final Credentials credentials;

  @override
  State<PaynettEventsSettings> createState() => _PaynettEventsSettingsState();
}

class _PaynettEventsSettingsState extends State<PaynettEventsSettings> {
  final _key = TextEditingController();
  late final String _url = '${widget.credentials.url}/paynett_events/settings';
  bool? _configured;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _request({bool update = false, String? key}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = widget.credentials.token;
      final data = update
          ? await _client.put(
              _url,
              token,
              data: jsonEncode({'api_key': key}),
              logData: false,
            )
          : await _client.get(_url, token);
      if (!mounted) return;
      _key.clear();
      setState(() => _configured = data['configured'] == true);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_configured != null)
          Text(
            _configured!
                ? 'Paynett Events connected'
                : 'Paynett Events disconnected',
          ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_configured == null && !_busy)
          TextButton(onPressed: () => _request(), child: const Text('Retry')),
        if (_configured != null) ...[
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
                    : () => _request(update: true, key: _key.text.trim()),
                child: Text(_configured! ? 'Replace key' : 'Connect'),
              ),
              if (_configured!)
                TextButton(
                  onPressed: _busy ? null : () => _request(update: true),
                  child: const Text('Disconnect'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
