// Dart imports:
import 'dart:convert';

// Package imports:
import 'package:built_collection/built_collection.dart';
import 'package:built_value/serializer.dart';

// Project imports:
import 'package:invoiceninja_flutter/data/models/models.dart';
import 'package:invoiceninja_flutter/data/models/serializers.dart';
import 'package:invoiceninja_flutter/redux/company/company_state.dart';
import 'package:invoiceninja_flutter/utils/web_stub.dart'
    if (dart.library.html) 'package:invoiceninja_flutter/utils/web.dart';

/// How long to encode before handing the UI thread back.
const _kSliceMilliseconds = 8;

/// Encodes [state] to the same JSON as
/// `json.encode(serializers.serializeWith(UserCompanyState.serializer, state))`
/// but in small pieces, returning to the event loop between them.
///
/// On the web everything runs on the UI thread and this JSON reaches tens of
/// megabytes, so building it in one go freezes the app for seconds.
Stream<String> encodeCompanyState(UserCompanyState state) async* {
  final records = _largeRecordMaps(state);
  final shell = serializers.serializeWith(
      UserCompanyState.serializer, _withoutLargeRecords(state)) as Map;

  final buffer = StringBuffer('{');
  final stopwatch = Stopwatch()..start();
  var isFirstField = true;

  for (final field in shell.keys) {
    buffer
      ..write(isFirstField ? '' : ',')
      ..write(json.encode(field))
      ..write(':');
    isFirstField = false;

    final record = records[field];
    if (record == null) {
      buffer.write(json.encode(shell[field]));
      continue;
    }

    buffer.write('{');
    var isFirstKey = true;
    for (final key in (shell[field] as Map).keys) {
      buffer
        ..write(isFirstKey ? '' : ',')
        ..write(json.encode(key))
        ..write(':');
      isFirstKey = false;

      if (key != 'map') {
        buffer.write(json.encode(shell[field][key]));
        continue;
      }

      buffer.write('{');
      var isFirstRecord = true;
      for (final entry in record.map.entries) {
        buffer
          ..write(isFirstRecord ? '' : ',')
          ..write(json.encode(entry.key))
          ..write(':')
          ..write(json.encode(
              serializers.serialize(entry.value, specifiedType: record.type)));
        isFirstRecord = false;

        if (stopwatch.elapsedMilliseconds >= _kSliceMilliseconds) {
          yield buffer.toString();
          buffer.clear();
          await WebUtils.nextTask();
          stopwatch.reset();
        }
      }
      buffer.write('}');
    }
    buffer.write('}');
  }

  buffer.write('}');
  yield buffer.toString();
}

typedef _Records = ({BuiltMap<String, Object> map, FullType type});

/// The record types which can grow large, by their field in the state. Any
/// type which isn't listed is still saved, it's just encoded in one go.
Map<String, _Records> _largeRecordMaps(UserCompanyState state) => {
      'documentState': (
        map: state.documentState.map,
        type: const FullType(DocumentEntity),
      ),
      'productState': (
        map: state.productState.map,
        type: const FullType(ProductEntity),
      ),
      'clientState': (
        map: state.clientState.map,
        type: const FullType(ClientEntity),
      ),
      'invoiceState': (
        map: state.invoiceState.map,
        type: const FullType(InvoiceEntity),
      ),
      'expenseState': (
        map: state.expenseState.map,
        type: const FullType(ExpenseEntity),
      ),
      'vendorState': (
        map: state.vendorState.map,
        type: const FullType(VendorEntity),
      ),
      'taskState': (
        map: state.taskState.map,
        type: const FullType(TaskEntity),
      ),
      'projectState': (
        map: state.projectState.map,
        type: const FullType(ProjectEntity),
      ),
      'paymentState': (
        map: state.paymentState.map,
        type: const FullType(PaymentEntity),
      ),
      'quoteState': (
        map: state.quoteState.map,
        type: const FullType(InvoiceEntity),
      ),
      'transactionState': (
        map: state.transactionState.map,
        type: const FullType(TransactionEntity),
      ),
      'purchaseOrderState': (
        map: state.purchaseOrderState.map,
        type: const FullType(InvoiceEntity),
      ),
      'recurringExpenseState': (
        map: state.recurringExpenseState.map,
        type: const FullType(ExpenseEntity),
      ),
      'recurringInvoiceState': (
        map: state.recurringInvoiceState.map,
        type: const FullType(InvoiceEntity),
      ),
      'creditState': (
        map: state.creditState.map,
        type: const FullType(InvoiceEntity),
      ),
    };

UserCompanyState _withoutLargeRecords(UserCompanyState state) =>
    state.rebuild((b) => b
      ..documentState.map.clear()
      ..productState.map.clear()
      ..clientState.map.clear()
      ..invoiceState.map.clear()
      ..expenseState.map.clear()
      ..vendorState.map.clear()
      ..taskState.map.clear()
      ..projectState.map.clear()
      ..paymentState.map.clear()
      ..quoteState.map.clear()
      ..transactionState.map.clear()
      ..purchaseOrderState.map.clear()
      ..recurringExpenseState.map.clear()
      ..recurringInvoiceState.map.clear()
      ..creditState.map.clear());
