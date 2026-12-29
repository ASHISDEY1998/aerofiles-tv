import 'dart:async';

import 'package:aerofiles_tv/corner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> calls;
  late Completer<String?> pressed;

  Future<void> start(WidgetTester tester) async {
    calls = [];
    pressed = Completer();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.aerofiles.tv/system'),
      (call) async {
        calls.add(call.method);
        return call.method == 'cornerLearn' ? pressed.future : null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () => learnButton(context),
            child: const Text('Start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('Press the button now'), findsOneWidget);
  }

  testWidgets('a pressed button is confirmed by its name', (tester) async {
    await start(tester);
    pressed.complete('Prog red');
    await tester.pumpAndSettle();
    expect(find.text('Press the button now'), findsNothing);
    expect(find.text('Saved: button Prog red'), findsOneWidget);
  });

  testWidgets('cancel stops waiting, and a late press closes nothing else', (tester) async {
    await start(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls.last, 'cornerLearnStop');
    pressed.complete('Prog red');
    await tester.pumpAndSettle();
    expect(find.text('Start'), findsOneWidget);
    expect(find.textContaining('Saved'), findsNothing);
  });
}
