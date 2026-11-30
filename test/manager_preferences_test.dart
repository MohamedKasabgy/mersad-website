import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mersad_app/live_workspace.dart';
import 'package:mersad_app/state.dart';

const enabled = {
  'high_risk_alerts': true,
  'daily_summary_email': true,
  'language': 'العربية',
};
const disabled = {
  'high_risk_alerts': false,
  'daily_summary_email': false,
  'language': 'English',
};
http.Response prefs(Map<String, Object> value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
Widget workspace(AppState state, {String screen = 'settings'}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: LiveWorkspace(
        key: ValueKey(screen),
        state: state,
        screen: screen,
        navigate: (_) {},
      ),
    ),
  ),
);
void largeViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 1700);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final mapCache = Directory.systemTemp.createTempSync(
    'mersad-preferences-map-cache-',
  );
  setUpAll(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => mapCache.path,
        ),
  );
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (mapCache.existsSync()) mapCache.deleteSync(recursive: true);
  });
  testWidgets('delayed preferences GET cannot undo a completed switch PATCH', (
    tester,
  ) async {
    largeViewport(tester);
    final oldGet = Completer<http.Response>();
    final requests = <String>[];
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/me/preferences')) {
        requests.add(request.method);
        if (request.method == 'GET') return oldGet.future;
        expect(jsonDecode(request.body), {'high_risk_alerts': false});
        return prefs(disabled);
      }
      return http.Response('[]', 200);
    });
    final state = AppState(persist: false, client: client)
      ..token = 'a-token'
      ..userId = 'a'
      ..role = 'manager'
      ..notifications = true;
    await tester.pumpWidget(workspace(state));
    await tester.pump();
    expect(requests, ['GET']);
    await tester.ensureVisible(find.byType(Switch).first);
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(requests, ['GET', 'PATCH']);
    expect(state.notifications, isFalse);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
    oldGet.complete(prefs(enabled));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      state.notifications,
      isFalse,
      reason: 'the older snapshot must not overwrite the acknowledged choice',
    );
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets(
    'late preferences from account A cannot populate account B workspace',
    (tester) async {
      largeViewport(tester);
      final oldGet = Completer<http.Response>();
      final a =
          AppState(
              persist: false,
              client: MockClient(
                (r) async => r.url.path.endsWith('/me/preferences')
                    ? oldGet.future
                    : http.Response('[]', 200),
              ),
            )
            ..token = 'a-token'
            ..userId = 'a'
            ..role = 'manager';
      final b =
          AppState(
              persist: false,
              client: MockClient(
                (r) async => r.url.path.endsWith('/me/preferences')
                    ? prefs(disabled)
                    : http.Response('[]', 200),
              ),
            )
            ..token = 'b-token'
            ..userId = 'b'
            ..role = 'manager'
            ..notifications = false;
      await tester.pumpWidget(workspace(a));
      await tester.pump();
      await tester.pumpWidget(workspace(b));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(b.notifications, isFalse);
      oldGet.complete(prefs(enabled));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(b.notifications, isFalse);
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('العربية'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      a.dispose();
      b.dispose();
    },
  );
  testWidgets('rejected profile edits preserve accepted account details', (
    tester,
  ) async {
    largeViewport(tester);
    Map<String, dynamic>? submitted;
    final state =
        AppState(
            persist: false,
            client: MockClient((request) async {
              if (request.url.path.endsWith('/me/preferences')) {
                return prefs(disabled);
              }
              if (request.url.path.endsWith('/me') &&
                  request.method == 'PATCH') {
                submitted = jsonDecode(request.body) as Map<String, dynamic>;
                return http.Response(
                  '{"detail":"Email is already registered"}',
                  409,
                );
              }
              return http.Response('[]', 200);
            }),
          )
          ..token = 'manager-token'
          ..userId = 'manager'
          ..role = 'manager'
          ..email = 'accepted@example.test'
          ..riderName = 'Accepted Manager';
    await tester.pumpWidget(workspace(state));
    await tester.pump();
    final email = find.byWidgetPredicate(
      (w) => w is TextFormField && w.initialValue == 'accepted@example.test',
    );
    await tester.enterText(email, 'rejected@example.test');
    expect(
      state.email,
      'accepted@example.test',
      reason: 'typing an unaccepted draft cannot alter saved account identity',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(submitted?['email'], 'rejected@example.test');
    expect(state.email, 'accepted@example.test');
    expect(state.riderName, 'Accepted Manager');
    expect(find.text('Email is already registered'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets(
    'late report summary cannot replace a newer source filter selection',
    (tester) async {
      largeViewport(tester);
      final oldSummary = Completer<http.Response>();
      final types = <String>[];
      final state =
          AppState(
              persist: false,
              client: MockClient((request) async {
                if (request.url.path.endsWith('/me/preferences')) {
                  return prefs(disabled);
                }
                if (request.url.path.endsWith('/reports/summary')) {
                  final type = request.url.queryParameters['type']!;
                  types.add(type);
                  if (type == 'events') return oldSummary.future;
                  expect(type, 'trips');
                  return prefs({
                    'record_count': 3,
                    'event_counts': {'Speeding': 2},
                  });
                }
                return http.Response('[]', 200);
              }),
            )
            ..token = 'manager-token'
            ..userId = 'manager'
            ..role = 'manager';
      await tester.pumpWidget(workspace(state, screen: 'reports'));
      await tester.pump();
      await tester.tap(find.text('Trips'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(types, ['events', 'trips']);
      expect(find.text('3'), findsOneWidget);
      oldSummary.complete(
        prefs({
          'record_count': 99,
          'event_counts': {'Speeding': 98},
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('3'), findsOneWidget);
      expect(find.text('99'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    },
  );
  testWidgets(
    'event drawer uses its source control inventory and restores dashboard picker',
    (tester) async {
      largeViewport(tester);
      final state = AppState(persist: false)..previewMode = true;
      await tester.pumpWidget(workspace(state, screen: 'dashboard'));
      await tester.pump();
      expect(find.byType(DropdownButton<String>), findsOneWidget);
      await tester.ensureVisible(find.text('View').first);
      await tester.tap(find.text('View').first);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(find.text('Event details'), findsOneWidget);
      expect(
        find.text('Recent risky events'),
        findsOneWidget,
        reason: 'source legacy underlay must actually render, not pass with a silent empty assetplaceholder',
      );
      expect(find.text('Active Riders'), findsOneWidget);
      expect(
        find.byType(DropdownButton<String>),
        findsNothing,
        reason:
            'the older source drawer backdrop has no visible Event type picker',
      );
      await tester.tap(find.bySemanticsLabel('Close details').last);
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButton<String>), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    },
  );
  testWidgets(
    'live legacy sheet backdrop binds real records without fictional source evidence',
    (tester) async {
      largeViewport(tester);
      final state =
          AppState(
              persist: false,
              client: MockClient(
                (r) async => http.Response(
                  r.url.path.endsWith('/me/preferences') ? '{}' : '[]',
                  200,
                ),
              ),
            )
            ..token = 'real-token'
            ..userId = 'real-manager'
            ..role = 'manager'
            ..riders = [
              {
                'id': 'actual-rider',
                'name': 'Real Evidence Rider',
                'public_rider_id': 'MR000001',
              },
            ]
            ..events = [
              {
                'id': 'actual-event',
                'rider_id': 'actual-rider',
                'rider': 'Real Evidence Rider',
                'public_rider_id': 'MR000001',
                'kind': 'Harsh Braking',
                'captured_at': DateTime.now().toUtc().toIso8601String(),
                'trip_id': 'actual-trip',
              },
            ]
            ..analytics = {'active_trips': 0, 'patterns': [], 'hotspots': []};
      await tester.pumpWidget(workspace(state, screen: 'dashboard'));
      await tester.pump();
      await tester.ensureVisible(find.text('View').first);
      await tester.tap(find.text('View').first);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(find.text('Recent risky events'), findsOneWidget);
      expect(find.text('Real Evidence Rider'), findsWidgets);
      expect(find.text('DEV-0418'), findsNothing);
      expect(find.text('MC-3418 · Honda PCX'), findsNothing);
      expect(find.text('52 km/h'), findsNothing);
      expect(find.text('18 km/h'), findsNothing);
      expect(find.text('1.6 s'), findsNothing);
      expect(find.text('−3.7 m/s² (0.38 g)'), findsNothing);
      expect(find.bySemanticsLabel('Open related trip'), findsOneWidget);
      expect(find.bySemanticsLabel('View rider'), findsOneWidget);
      expect(find.text('Ahmed Al-Harbi'), findsNothing);
      expect(find.text('Khalid Nasser'), findsNothing);
      expect(find.text('187'), findsNothing);
      expect(find.text('of 58 registered'), findsNothing);
      expect(find.text('+8%'), findsNothing);
      expect(find.text('64'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    },
  );
}
