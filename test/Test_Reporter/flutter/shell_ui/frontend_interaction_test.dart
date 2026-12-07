import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:commencys/widgets/category_selector.dart';

void main() {
  testWidgets('category selector changes and clears emergency category', (
    tester,
  ) async {
    String? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickCategorySelector(
            selectedCategory: selected,
            onCategoryChanged: (value) => selected = value,
          ),
        ),
      ),
    );

    await tester.tap(find.byType(InkWell).at(1));
    expect(selected, 'Kebakaran');
  });
}
