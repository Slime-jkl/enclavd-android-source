import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:enclavd/theme/enclavd_theme.dart';

/// Every Material-backed press gets the app's short tick, not just the
/// custom AppButton/AppXsButton widgets.
void main() {
  testWidgets('theme splash factory gives plain Material buttons one haptic',
      (tester) async {
    var taps = 0;
    final haptics = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(
      theme: buildEnclavdTheme(),
      home: Scaffold(
        body: Center(
          child: IconButton(
            onPressed: () => taps++,
            icon: const Icon(Icons.settings),
          ),
        ),
      ),
    ));

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();

    expect(taps, 1);
    expect(haptics, hasLength(1));
    expect(haptics.single.arguments, 'HapticFeedbackType.lightImpact');
  });
}
