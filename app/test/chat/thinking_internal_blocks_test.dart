// 思考里的内部块不能出现在界面上:收起时的一行预览和思考中的实时窗口,
// 显示的都要是过滤后的文字。

import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const _raw = '<freepi_plan>passo interno</freepi_plan>primeira linha visível\nsegunda linha';

Widget _app(ThinkingPill pill) => testApp(
  Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Align(alignment: Alignment.topLeft, child: pill),
      ),
    ),
  ),
);

void main() {
  setUpAll(loadTestFonts);

  testWidgets('the collapsed preview shows no internal block', (tester) async {
    await tester.pumpWidget(_app(const ThinkingPill(reasoning: _raw)));
    await pumpFrames(tester, 3);
    expect(find.text('primeira linha visível'), findsOneWidget);
    expect(find.textContaining('freepi_plan'), findsNothing);
  });

  testWidgets('the live window shows no internal block', (tester) async {
    await tester.pumpWidget(_app(const ThinkingPill(reasoning: _raw, active: true)));
    await pumpFrames(tester, 3);
    expect(find.byType(ThinkingTicker), findsOneWidget);
    expect(find.textContaining('freepi_plan'), findsNothing);
    expect(find.textContaining('passo interno'), findsNothing);
  });
}
