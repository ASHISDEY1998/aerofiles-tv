import 'package:aerofiles_tv/motion.dart';
import 'package:aerofiles_tv/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('what leaves keeps its last look, loses the focus, and then goes', (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    Future<void> show(bool shown, String text, {bool still = false}) => tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Presence(
            shown: shown,
            builder: (inside) => FadeTransition(
              opacity: inside,
              child: Focus(focusNode: node, child: Text(text)),
            ),
          ),
        ),
      ),
    );
    await show(true, 'one');
    await tester.pumpAndSettle();
    node.requestFocus();
    await tester.pump();
    expect(node.hasFocus, isTrue);

    await show(false, 'two');
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('one'), findsOneWidget);
    expect(node.hasFocus, isFalse);

    // Back before it has gone: the same one, and it can be reached again
    await show(true, 'three');
    node.requestFocus();
    await tester.pumpAndSettle();
    expect(find.text('three'), findsOneWidget);
    expect(node.hasFocus, isTrue);

    await show(false, '');
    await tester.pumpAndSettle();
    expect(find.text('three'), findsNothing);

    // With animations off it is there at once
    await show(true, 'four', still: true);
    await tester.pump();
    expect(tester.widget<FadeTransition>(find.byType(FadeTransition).last).opacity.value, 1);
  });

  test('a beta gets betas until that is turned off, a stable version does not', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await Store.open();
    expect(store.beta, isFalse);
    store.runsBeta = true;
    expect(store.beta, isTrue);
    SharedPreferences.setMockInitialValues({'beta': false});
    expect(((await Store.open())..runsBeta = true).beta, isFalse);
  });
}
