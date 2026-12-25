// Dart imports:
import 'dart:async';

// Project imports:
import 'package:invoiceninja_flutter/constants.dart';
import 'package:invoiceninja_flutter/data/repositories/persistence_repository.dart';
import 'package:invoiceninja_flutter/redux/company/company_state.dart';

/// Saves company data to the device in the background.
///
/// Nearly every request which changes data asks for the whole company to be
/// saved. Requests made close together are merged into one write, and a write
/// is skipped when the data matches what's already stored. The stored copy is
/// only a cache: if a pending write is lost the changes are fetched again by
/// the next refresh.
class CompanyPersister {
  CompanyPersister(
    this._repositories, {
    this.delay = const Duration(milliseconds: kMillisecondsToDebounceWrite),
  });

  final List<PersistenceRepository> _repositories;
  final Duration delay;

  final Map<int, UserCompanyState> _pending = {};
  final Map<int, UserCompanyState> _lastWritten = {};
  Timer? _timer;
  bool _isWriting = false;

  // Changes when the stored data is cleared, so a write which is already
  // running can't bring it back (ie, after the user has logged out)
  int _generation = 0;

  /// Records that [state] is what storage currently holds for the company.
  void markWritten(int index, UserCompanyState state) {
    _lastWritten[index] = state;
  }

  void schedule(int index, UserCompanyState state) {
    _pending[index] = state;
    _startTimer();
  }

  /// Drops pending writes, call this whenever the stored data is deleted.
  void reset() {
    _generation++;
    _pending.clear();
    _lastWritten.clear();
    _timer?.cancel();
    _timer = null;
  }

  void _startTimer() {
    // The timer isn't restarted by later requests, otherwise steady activity
    // would postpone the write indefinitely
    if (_isWriting || _timer != null) {
      return;
    }

    // Until there's a stored copy every launch has to download everything, so
    // the first write shouldn't be missed if the app is closed quickly
    final isFirstWrite =
        _pending.keys.any((index) => !_lastWritten.containsKey(index));

    _timer = Timer(isFirstWrite ? Duration.zero : delay, () {
      _timer = null;
      _write();
    });
  }

  Future<void> _write() async {
    final generation = _generation;
    final writes = Map.of(_pending);
    _pending.clear();
    _isWriting = true;

    try {
      for (final MapEntry(key: index, value: state) in writes.entries) {
        if (_isUnchanged(index, state)) {
          continue;
        }

        try {
          await _repositories[index].saveCompanyState(
            state,
            isCancelled: () => generation != _generation,
          );
        } catch (error) {
          print('## ERROR (company_persister): $error');
          continue;
        }

        if (generation != _generation) {
          return;
        }

        _lastWritten[index] = state;
      }
    } finally {
      _isWriting = false;
      if (_pending.isNotEmpty) {
        _startTimer();
      }
    }
  }

  bool _isUnchanged(int index, UserCompanyState state) {
    final written = _lastWritten[index];

    if (written == null) {
      return false;
    }

    // Every refresh updates the timestamp even if there was nothing new. It
    // only needs to be roughly right, the next refresh just asks for changes
    // from slightly further back.
    if (state.lastUpdated - written.lastUpdated >
        kMillisecondsToRefreshStoredTimestamp) {
      return false;
    }

    return written.rebuild((b) => b..lastUpdated = state.lastUpdated) == state;
  }
}
