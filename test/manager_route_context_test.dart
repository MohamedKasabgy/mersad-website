import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mersad_app/manager.dart';
import 'package:mersad_app/state.dart';

Map<String, dynamic> detail(String id) => {
  'id': id,
  'samples': [],
  'events': [],
  'distance_m': 0,
};
AppState account(
  String owner, {
  Future<http.Response> Function(http.Request)? handle,
}) {
  final state =
      AppState(
          persist: false,
          client: MockClient(
            handle ??
                (r) async => http.Response(
                  r.url.path.endsWith('/me/preferences')
                      ? '{"language":"English"}'
                      : '[]',
                  200,
                ),
          ),
        )
        ..userId = owner
        ..token = '$owner-token'
        ..role = 'manager';
  state.trips.clear();
  return state;
}

GoRouter routes(
  AppState Function() state,
  String location, {
  ValueNotifier<AppState>? updates,
}) => GoRouter(
  initialLocation: location,
  routes: [
    GoRoute(
      path: '/manager/:screen',
      builder: (c, s) {
        Widget page(AppState current) => ManagerPage(
          key: ValueKey(s.pathParameters['screen']),
          state: current,
          screen: s.pathParameters['screen']!,
        );
        return updates == null
            ? page(state())
            : ValueListenableBuilder<AppState>(
                valueListenable: updates,
                builder: (_, value, _) => page(value),
              );
      },
    ),
  ],
);
Future<void> mount(WidgetTester tester, GoRouter router) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> close(
  WidgetTester tester,
  GoRouter router,
  List<AppState> states,
) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  router.dispose();
  for (final s in states) {
    s.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final cache = Directory.systemTemp.createTempSync('mersad-route-cache-');
  setUpAll(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => cache.path,
        ),
  );
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (cache.existsSync()) cache.deleteSync(recursive: true);
  });
  testWidgets(
    'trip URL restores cached scoped trip and loads detail exactly once',
    (tester) async {
      var requests = 0;
      final state = account(
        'a',
        handle: (r) async {
          if (r.url.path.endsWith('/trips/trip-a')) {
            requests++;
            return http.Response(jsonEncode(detail('trip-a')), 200);
          }
          return http.Response(
            r.url.path.endsWith('/me/preferences') ? '{}' : '[]',
            200,
          );
        },
      );
      state.trips.add(
        DeliveryTrip('trip-a', 'Company', 'A', 'B', 0)..riderId = 'rider-a',
      );
      state.riders = [
        {'id': 'rider-a', 'name': 'Rider Alpha', 'public_rider_id': 'MR000001'},
      ];
      final router = routes(() => state, '/manager/trip-review?trip=trip-a');
      await mount(tester, router);
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.selectedTrip?.id, 'trip-a');
      expect(state.tripDetail['id'], 'trip-a');
      expect(requests, 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(requests, 1);
      expect(
        find.text('0.00 km'),
        findsNothing,
        reason: 'no-fix bench data cannot appear as measured zero distance',
      );
      await close(tester, router, [state]);
    },
  );
  testWidgets(
    'rider URL restores authoritative cached identity and missing ID falls back',
    (tester) async {
      final state = account('b')
        ..riders = [
          {
            'id': 'rider-b',
            'name': 'Rider Beta',
            'public_rider_id': 'MR000002',
          },
        ];
      final router = routes(() => state, '/manager/rider-trips?rider=rider-b');
      await mount(tester, router);
      expect(state.selectedEntity?['id'], 'rider-b');
      expect(state.selectedEntity?['public_rider_id'], 'MR000002');
      router.go('/manager/rider-trips');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(router.routeInformationProvider.value.uri.path, '/manager/riders');
      await close(tester, router, [state]);
    },
  );
  testWidgets(
    'late account-A trip context cannot restore or redirect account B',
    (tester) async {
      final pending = Completer<http.Response>();
      var bTripRequests = 0;
      final a = account(
        'a',
        handle: (r) async => r.url.path.endsWith('/trips/trip-a')
            ? pending.future
            : http.Response('[]', 200),
      );
      a.trips.add(
        DeliveryTrip('trip-a', 'Acompany', 'Private A', 'A destination', 0)
          ..riderId = 'rider-a',
      );
      final b = account(
        'b',
        handle: (r) async {
          if (r.url.path.contains('/trips/')) bTripRequests++;
          return http.Response('[]', 200);
        },
      );
      b.riders = [
        {'id': 'rider-b', 'name': 'Rider Beta', 'public_rider_id': 'MR000002'},
      ];
      final current = ValueNotifier<AppState>(a);
      final router = routes(
        () => current.value,
        '/manager/trip-review?trip=trip-a',
        updates: current,
      );
      await mount(tester, router);
      current.value = b;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(router.routeInformationProvider.value.uri.path, '/manager/riders');
      expect(bTripRequests, 0);
      pending.complete(http.Response(jsonEncode(detail('trip-a')), 200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(router.routeInformationProvider.value.uri.path, '/manager/riders');
      expect(b.selectedTrip, isNull);
      expect(b.tripDetail, isEmpty);
      expect(find.textContaining('Private A'), findsNothing);
      await close(tester, router, [a, b]);
      current.dispose();
    },
  );
}
