import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mersad_app/state.dart';

void main() {
  test(
    'binary report download preserves bytes and authenticated filters',
    () async {
      final state =
          AppState(
              persist: false,
              client: MockClient((request) async {
                expect(
                  request.headers['Authorization'],
                  'Bearer original-token',
                );
                expect(
                  request.url.queryParameters,
                  containsPair('company_id', 'company-one'),
                );
                expect(
                  request.url.queryParameters,
                  containsPair('type', 'trips'),
                );
                return http.Response.bytes(
                  [0, 255, 128, 10],
                  200,
                  headers: {'content-type': 'application/pdf'},
                );
              }),
            )
            ..token = 'original-token'
            ..userId = 'owner'
            ..role = 'manager'
            ..companyRecords = [
              {'id': 'company-one'},
            ];
      expect(
        await state.exportReport(
          reportType: 'trips',
          format: 'pdf',
          companyId: 'company-one',
        ),
        [0, 255, 128, 10],
      );
      state.dispose();
    },
  );
  test('late report bytes cannot cross an account switch', () async {
    final delayed = Completer<http.Response>();
    final state =
        AppState(
            persist: false,
            client: MockClient((request) => delayed.future),
          )
          ..token = 'original-token'
          ..userId = 'owner'
          ..role = 'manager';
    final result = state.exportReport(reportType: 'events', format: 'xlsx');
    state.token = 'new-token';
    state.userId = 'another-owner';
    delayed.complete(http.Response.bytes([1, 2, 3], 200));
    await expectLater(result, throwsA(isA<StateError>()));
    state.dispose();
  });
  test('unknown company is rejected before requesting a report', () async {
    var requests = 0;
    final state =
        AppState(
            persist: false,
            client: MockClient((request) async {
              requests++;
              return http.Response('', 200);
            }),
          )
          ..token = 'token'
          ..userId = 'owner'
          ..role = 'manager'
          ..companyRecords = [
            {'id': 'company-one'},
          ];
    await expectLater(
      state.exportReport(
        reportType: 'trips',
        format: 'csv',
        companyId: 'different-company',
      ),
      throwsA(isA<StateError>()),
    );
    expect(requests, 0);
    state.dispose();
  });
}
