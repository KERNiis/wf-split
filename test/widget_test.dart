import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wf_bypass/widgets/components.dart';

void main() {
  testWidgets('FramedEmblem and SectionLabel render', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              FramedEmblem(size: 52),
              SectionLabel('Состояние'),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(FramedEmblem), findsOneWidget);
    expect(find.byType(SectionLabel), findsOneWidget);
  });
}
