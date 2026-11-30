import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mersad_app/auth.dart';
import 'package:mersad_app/state.dart';

import 'app_state_test.dart' show MemoryGateway;

void main() {
  testWidgets(
    'manager login preserves every source control at narrow widths without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final width in [320.0, 375.0, 414.0, 768.0, 1024.0]) {
        tester.view.physicalSize = Size(width, 900);
        final state = AppState(persist: false, gateway: MemoryGateway())
          ..previewMode = true
          ..role = 'manager';
        await tester.pumpWidget(
          MaterialApp(
            home: AuthPage(
              key: UniqueKey(),
              state: state,
              role: 'manager',
              stage: 'login',
            ),
          ),
        );
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: 'manager login at$width',
        );
        expect(find.text('Remember me'), findsOneWidget);
        expect(find.text('Forgot password?'), findsOneWidget);
        expect(find.text('Sign In'), findsOneWidget);
        expect(find.text('Create account'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        state.dispose();
      }
    },
  );
}
