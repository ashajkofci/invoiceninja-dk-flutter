import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:invoiceninja_flutter/constants.dart';
import 'package:invoiceninja_flutter/data/file_storage.dart';
import 'package:invoiceninja_flutter/data/models/group_model.dart';
import 'package:invoiceninja_flutter/data/models/models.dart';
import 'package:invoiceninja_flutter/data/models/serializers.dart';
import 'package:invoiceninja_flutter/data/repositories/company_state_encoder.dart';
import 'package:invoiceninja_flutter/data/repositories/persistence_repository.dart';
import 'package:invoiceninja_flutter/redux/app/company_persister.dart';
import 'package:invoiceninja_flutter/redux/company/company_state.dart';

class _FakeRepository extends PersistenceRepository {
  _FakeRepository()
      : super(fileStorage: FileStorage('test', () async => Directory.current));

  final List<UserCompanyState> saved = [];
  Completer<void>? gate;
  bool isFailing = false;

  @override
  Future<void> saveCompanyState(
    UserCompanyState state, {
    bool Function()? isCancelled,
  }) async {
    await gate?.future;
    if (isFailing) {
      throw 'Failed to save';
    }
    if (!(isCancelled?.call() ?? false)) {
      saved.add(state);
    }
  }
}

UserCompanyState _createState({int invoices = 0, int lastUpdated = 1}) {
  return UserCompanyState(false).rebuild((b) {
    b.lastUpdated = lastUpdated;
    for (var i = 0; i < invoices; i++) {
      final invoice = InvoiceEntity(id: 'invoice_$i').rebuild(
          (b) => b..publicNotes = 'Quotes " slashes \\ and accents é 📎 $i');
      b
        ..invoiceState.map[invoice.id] = invoice
        ..invoiceState.list.add(invoice.id);
    }
    final client = ClientEntity(id: 'client_1');
    b
      ..clientState.map[client.id] = client
      ..clientState.list.add(client.id)
      ..taskStatusState.map['status_1'] = TaskStatusEntity(id: 'status_1')
      ..taskStatusState.list.add('status_1');
  });
}

void main() {
  const delay = Duration(milliseconds: 10);
  Future<void> settle() => Future<void>.delayed(delay * 5);

  group('encodeCompanyState', () {
    String encodeInOneGo(UserCompanyState state) => json
        .encode(serializers.serializeWith(UserCompanyState.serializer, state));

    test('matches the regular encoding', () async {
      for (final state in [
        UserCompanyState(false),
        _createState(),
        _createState(invoices: 500),
      ]) {
        final chunks = await encodeCompanyState(state).toList();

        expect(chunks.join(), encodeInOneGo(state));
      }
    });

    test('includes every type of record', () async {
      final state = UserCompanyState(false).rebuild((b) => b
        ..documentState.map['1'] = DocumentEntity(id: '1')
        ..productState.map['1'] = ProductEntity(id: '1')
        ..clientState.map['1'] = ClientEntity(id: '1')
        ..invoiceState.map['1'] = InvoiceEntity(id: '1')
        ..expenseState.map['1'] = ExpenseEntity(id: '1')
        ..vendorState.map['1'] = VendorEntity(id: '1')
        ..taskState.map['1'] = TaskEntity(id: '1')
        ..projectState.map['1'] = ProjectEntity(id: '1')
        ..paymentState.map['1'] = PaymentEntity(id: '1')
        ..quoteState.map['1'] = InvoiceEntity(id: '1')
        ..transactionState.map['1'] = TransactionEntity(id: '1')
        ..purchaseOrderState.map['1'] = InvoiceEntity(id: '1')
        ..recurringExpenseState.map['1'] = ExpenseEntity(id: '1')
        ..recurringInvoiceState.map['1'] = InvoiceEntity(id: '1')
        ..creditState.map['1'] = InvoiceEntity(id: '1')
        ..groupState.map['1'] = GroupEntity(id: '1')
        ..designState.map['1'] = DesignEntity(id: '1'));

      final data = await encodeCompanyState(state).join();

      expect(data, encodeInOneGo(state));
      final decoded = json.decode(data) as Map<String, dynamic>;
      final saved = decoded.entries
          .where((entry) =>
              entry.value is Map && (entry.value['map'] as Map?)?['1'] != null)
          .length;
      expect(saved, 17);
    });

    test('can be loaded again', () async {
      final state = _createState(invoices: 20);
      final data = await encodeCompanyState(state).join();

      expect(
        serializers.deserializeWith(
            UserCompanyState.serializer, json.decode(data)),
        state,
      );
    });

    test('returns to the event loop while encoding', () async {
      var timerCount = 0;
      final timer =
          Timer.periodic(const Duration(milliseconds: 1), (_) => timerCount++);

      final chunks =
          await encodeCompanyState(_createState(invoices: 3000)).length;
      timer.cancel();

      expect(chunks, greaterThan(1));
      expect(timerCount, greaterThan(0));
    });
  });

  group('CompanyPersister', () {
    late List<_FakeRepository> repositories;
    late CompanyPersister persister;

    setUp(() {
      repositories = [_FakeRepository(), _FakeRepository()];
      persister = CompanyPersister(repositories, delay: delay);
    });

    test('merges requests and saves the latest state', () async {
      final latest = _createState(invoices: 2);
      persister
        ..schedule(0, _createState())
        ..schedule(0, _createState(invoices: 1))
        ..schedule(0, latest);

      expect(repositories[0].saved, isEmpty);
      await settle();
      expect(repositories[0].saved, [latest]);
    });

    test('only waits when there is already a stored copy', () async {
      final state = _createState(invoices: 1);
      persister = CompanyPersister(repositories, delay: Duration(minutes: 1))
        ..schedule(0, state);
      await settle();
      expect(repositories[0].saved, [state]);

      persister.schedule(0, _createState(invoices: 2));
      await settle();
      expect(repositories[0].saved, [state]);
      persister.reset();
    });

    test('keeps companies separate', () async {
      persister
        ..schedule(0, _createState(invoices: 1))
        ..schedule(1, _createState(invoices: 2));
      await settle();

      expect(repositories[0].saved.single.invoiceState.list.length, 1);
      expect(repositories[1].saved.single.invoiceState.list.length, 2);
    });

    test('a failed save is retried and does not affect other companies',
        () async {
      final state = _createState(invoices: 1);
      repositories[0].isFailing = true;
      persister
        ..schedule(0, state)
        ..schedule(1, state);
      await settle();
      expect(repositories[0].saved, isEmpty);
      expect(repositories[1].saved, [state]);

      repositories[0].isFailing = false;
      persister.schedule(0, state);
      await settle();
      expect(repositories[0].saved, [state]);
    });

    test('skips data which is already stored', () async {
      final state = _createState(invoices: 3);
      final refreshed = serializers.deserializeWith(
        UserCompanyState.serializer,
        json.decode(await encodeCompanyState(state).join()),
      )!;
      persister
        ..markWritten(0, state)
        ..schedule(0, refreshed.rebuild((b) => b..lastUpdated = 5000));
      await settle();

      expect(repositories[0].saved, isEmpty);
    });

    test('saves changed data', () async {
      final state = _createState(invoices: 3);
      final changed = state.rebuild((b) => b.invoiceState.map['invoice_1'] =
          state.invoiceState.map['invoice_1']!
              .rebuild((b) => b..publicNotes = 'Changed'));
      persister
        ..markWritten(0, state)
        ..schedule(0, changed);
      await settle();

      expect(repositories[0].saved, [changed]);
    });

    test('saves unchanged data when the stored timestamp is old', () async {
      final state = _createState();
      persister
        ..markWritten(0, state)
        ..schedule(
            0,
            state.rebuild((b) =>
                b..lastUpdated = kMillisecondsToRefreshStoredTimestamp + 2));
      await settle();

      expect(repositories[0].saved.length, 1);
    });

    test('drops pending saves when the stored data is deleted', () async {
      persister
        ..schedule(0, _createState())
        ..reset();
      await settle();

      expect(repositories[0].saved, isEmpty);
    });

    test('a running save is cancelled when the data is deleted', () async {
      final gate = repositories[0].gate = Completer<void>();
      persister.schedule(0, _createState());
      await settle();
      persister.reset();
      gate.complete();
      await settle();

      expect(repositories[0].saved, isEmpty);
    });

    test('data is saved again after being deleted', () async {
      final state = _createState(invoices: 1);
      persister.schedule(0, state);
      await settle();
      persister
        ..reset()
        ..schedule(0, state);
      await settle();

      expect(repositories[0].saved, [state, state]);
    });

    test('saves changes made while another save is running', () async {
      final gate = repositories[0].gate = Completer<void>();
      persister.schedule(0, _createState());
      await settle();
      final latest = _createState(invoices: 1);
      persister.schedule(0, latest);
      gate.complete();
      await settle();

      expect(repositories[0].saved.length, 2);
      expect(repositories[0].saved.last, latest);
    });
  });
}
