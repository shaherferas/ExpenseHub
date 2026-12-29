import 'package:expensehub/ivy_theme.dart';
import 'package:expensehub/main.dart';
import 'package:expensehub/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryRepository implements ExpenseRepository {
  @override
  Future<List<Map<String, Object?>>> list(String workspace) async => [];
  @override
  Future<void> save(Map<String, Object?> expense) async {}
  @override
  Future<void> remove(String id) async {}
  @override
  Future<List<String>> projects() async => [];
  @override
  Future<void> addProject(String name) async {}
}

void expectSpacedInputs(WidgetTester tester, {required double minimumGap}) {
  final fields = find.byType(IvyField);
  final count = fields.evaluate().length;
  expect(count, greaterThan(1));
  for (var i = 1; i < count; i++) {
    final previous = tester.getRect(find.descendant(
      of: fields.at(i - 1), matching: find.byType(InputDecorator)).first);
    final current = tester.getRect(find.descendant(
      of: fields.at(i), matching: find.byType(InputDecorator)).first);
    expect(current.top - previous.bottom, greaterThanOrEqualTo(minimumGap - 0.1));
  }
}

void main() {
  testWidgets('Actual expense editor separates adjacent input controls', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 1800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: ivyTheme(Brightness.dark),
      home: Editor(_MemoryRepository(), 'personal', const [], null),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(IvyField), findsNWidgets(9));
    expectSpacedInputs(tester, minimumGap: 16);
    expect(tester.takeException(), isNull);
  });

  for (final mode in ['light', 'dark', 'amoled']) {
    testWidgets('Filled fields stay separate with large labels in $mode mode', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey<FormState>();
      await tester.pumpWidget(MaterialApp(
        theme: ivyTheme(mode == 'light' ? Brightness.light : Brightness.dark,
            amoled: mode == 'amoled'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(body: Form(key: key, child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            IvyField(TextFormField(
              decoration: const InputDecoration(labelText: 'Description'),
              validator: (_) => 'Enter a description',
            )),
            IvyField(TextFormField(
              initialValue: '12.50',
              decoration: const InputDecoration(labelText: 'Amount'),
            )),
            IvyField(DropdownButtonFormField<String>(
              initialValue: 'USD',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Currency'),
              items: const [DropdownMenuItem(value: 'USD', child: Text('USD'))],
              onChanged: (_) {},
            )),
            IvyField(TextFormField(
              initialValue: 'Notes',
              decoration: const InputDecoration(labelText: 'Details'),
              maxLines: 2,
            )),
          ],
        ))),
      ));
      await tester.pumpAndSettle();
      expectSpacedInputs(tester, minimumGap: 24);
      expect(key.currentState!.validate(), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('Enter a description'), findsOneWidget);
      expectSpacedInputs(tester, minimumGap: 24);
      expect(tester.takeException(), isNull);
    });
  }
}
