import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_credits/theme/brutal_theme.dart';
import 'package:poker_credits/theme/tokens.dart';
import 'package:poker_credits/widget/player/turn_alert.dart';

Widget _host(bool myTurn, {bool reduceMotion = false}) => MaterialApp(
  theme: buildBrutalTheme(BrutalColors.light, Brightness.light),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
    child: child!,
  ),
  home: Scaffold(
    body: Center(
      child: TurnBlock(myTurn: myTurn, title: myTurn ? 'Your turn' : 'Waiting for Bob'),
    ),
  ),
);

Color _fill(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(find.descendant(of: find.byType(TurnBlock), matching: find.byType(DecoratedBox)).first);
  return (box.decoration as BoxDecoration).color!;
}

void main() {
  testWidgets('the block eases from waiting to your turn instead of snapping, and ends on the accent', (tester) async {
    await tester.pumpWidget(_host(false));
    expect(_fill(tester), BrutalColors.light.surface);

    await tester.pumpWidget(_host(true));
    await tester.pump(const Duration(milliseconds: 80));
    final mid = _fill(tester);
    expect(mid, isNot(BrutalColors.light.surface), reason: 'it has started to move');
    expect(mid, isNot(BrutalColors.light.accent), reason: 'it has not arrived yet');

    await tester.pumpAndSettle();
    expect(_fill(tester), BrutalColors.light.accent);
  });

  testWidgets('reduced motion: the change is instant', (tester) async {
    await tester.pumpWidget(_host(false, reduceMotion: true));
    await tester.pumpWidget(_host(true, reduceMotion: true));
    await tester.pump();
    expect(_fill(tester), BrutalColors.light.accent);
  });

  testWidgets('the first frame is drawn as it is, with no fade in', (tester) async {
    await tester.pumpWidget(_host(true));
    expect(_fill(tester), BrutalColors.light.accent);
  });
}
