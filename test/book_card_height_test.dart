import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yomu/components/book_card.dart';
import 'package:yomu/core/theme.dart';
import 'package:yomu/models/book_model.dart';

Book book(String title) => Book(
      title: title,
      author: 'Jane Austen',
      coverPath: '',
      filePath: '/books/x.epub',
      addedAt: DateTime(2026),
    );

/// A card at [width], given exactly the height [BookCard.heightFor] asks for.
Widget sized(String title, double width, double textScale, {double shortBy = 0}) =>
    MaterialApp(
      theme: YomuTheme.darkTheme,
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 900),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Builder(
          builder: (context) => Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: BookCard.heightFor(context, width) - shortBy,
                child: BookCard(book: book(title), onMenuPressed: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );

/// Pumps [widget] and lets the theme's fonts finish loading, which relays
/// out the text once more.
Future<void> settle(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
}

void main() {
  for (final title in [
    'Walden',
    'Pride and Prejudice',
    'The Count of Monte Cristo, Volume One of Five',
  ]) {
    for (final width in [150.0, 171.5, 220.0]) {
      for (final scale in [1.0, 1.3, 1.6]) {
        testWidgets('"$title" fits a $width-wide card at ${scale}x text',
            (tester) async {
          await settle(tester, sized(title, width, scale));
          // A RenderFlex overflow is reported as an exception here.
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('a card shorter than it asks for does overflow', (tester) async {
    // Shows the test above would catch a card that doesn't fit.
    await settle(tester, sized('Pride and Prejudice', 171.5, 1.0, shortBy: 8));
    expect(tester.takeException(), isNotNull);
  });
}
