import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mersad_app/live_workspace.dart';
import 'package:mersad_app/state.dart';

const riderA = 'bc27c08cbb724333b74473697d33a777';
const riderB = '93e4af11-2d23-412b-8303-3325518f0d11';
DeliveryTrip record(
  String id, {
  DateTime? start,
  DateTime? end,
  String status = 'completed',
}) => DeliveryTrip(
  id,
  'Company',
  'A',
  'B',
  0,
  status: status,
  rawRecord: {
    'started_at': start?.toUtc().toIso8601String(),
    'completed_at': end?.toUtc().toIso8601String(),
  },
);
void main() {
  test(
    'public labels preserve public/source IDs and never expose internal UUIDs',
    () {
      expect(
        publicIdDisplay({'id': riderA, 'public_rider_id': 'MR010001'}),
        'MR010001',
      );
      expect(publicIdDisplay({'id': riderA}), '—');
      expect(publicIdDisplay({'id': riderB, 'public_rider_id': riderA}), '—');
      expect(publicIdDisplay({'id': 'RD-20418'}), 'RD-20418');
    },
  );
  test(
    'today counts use actual start/end dates and ignore undated planned trips',
    () {
      final today = DateTime(2026, 11, 30, 12);
      expect(
        tripHasActivityOnLocalDay(record('start', start: today), today),
        isTrue,
      );
      expect(
        tripHasActivityOnLocalDay(
          record(
            'end',
            start: today.subtract(const Duration(days: 1)),
            end: today,
          ),
          today,
        ),
        isTrue,
      );
      expect(
        tripHasActivityOnLocalDay(
          record(
            'old',
            start: today.subtract(const Duration(days: 1)),
            end: today.subtract(const Duration(days: 1)),
          ),
          today,
        ),
        isFalse,
      );
      expect(
        tripHasActivityOnLocalDay(record('planned', status: 'planned'), today),
        isFalse,
      );
    },
  );
  test('weekly elapsed is unknown for planned-only data and clamps/merges actual intervals', () {
    final now = DateTime(2026, 11, 30, 12); // Monday local noon.
    expect(
      recordedRidingTimeThisWeek([record('planned', status: 'planned')], now),
      isNull,
    );
    final value = recordedRidingTimeThisWeek([
      record(
        'crossweek',
        start: DateTime(2026, 11, 29, 23),
        end: DateTime(2026, 11, 30, 1),
      ),
      record(
        'overlap',
        start: DateTime(2026, 11, 30, 0, 30),
        end: DateTime(2026, 11, 30, 2),
      ),
      record('active', start: DateTime(2026, 11, 30, 11), status: 'active'),
      record(
        'future',
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 1, 1),
      ),
    ], now);
    expect(value, const Duration(hours: 3));
  });
  testWidgets(
    'public-ID roster search and duplicate-name flags retain internal selection IDs',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 1700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state =
          AppState(
              persist: false,
              client: MockClient(
                (r) async => http.Response(
                  r.url.path.endsWith('/me/preferences')
                      ? jsonEncode({
                          'high_risk_alerts': false,
                          'daily_summary_email': false,
                          'language': 'English',
                        })
                      : '[]',
                  200,
                ),
              ),
            )
            ..token = 'manager-token'
            ..userId = 'manager'
            ..role = 'manager'
            ..riders = [
              {
                'id': riderA,
                'name': 'Same Name',
                'public_rider_id': 'MR010001',
              },
              {
                'id': riderB,
                'name': 'Same Name',
                'public_rider_id': 'MR010002',
              },
            ]
            ..analytics = {
              'patterns': [
                {
                  'rider_id': riderA,
                  'rider': 'Same Name',
                  'kind': 'Harsh Braking',
                },
              ],
            }
            ..trips.clear();
      String? route;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LiveWorkspace(
                state: state,
                screen: 'riders',
                navigate: (value) => route = value,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('MR010001'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is Text && w.data == 'MR010002'),
        findsOneWidget,
      );
      expect(find.text(riderA), findsNothing);
      expect(find.text(riderB), findsNothing);
      expect(
        find.text('1 potential'),
        findsOneWidget,
        reason:
            'matching names must not crossflag the second internal rider ID',
      );
      await tester.enterText(find.byType(TextField).first, 'MR010002');
      await tester.pump();
      expect(find.text('MR010001'), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w is Text && w.data == 'MR010002'),
        findsOneWidget,
      );
      expect(find.text('1 potential'), findsNothing);
      await tester.tap(find.text('Review trips'));
      await tester.pump();
      expect(route, 'rider-trips');
      expect(state.selectedEntity?['id'], riderB);
      expect(state.selectedEntity?['public_rider_id'], 'MR010002');
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    },
  );
}
