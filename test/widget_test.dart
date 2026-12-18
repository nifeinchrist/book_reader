import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

import 'package:book_reader/main.dart';

late Directory _hiveDirectory;

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    _hiveDirectory = await Directory.systemTemp.createTemp('vocalis_test_');
    Hive.init(_hiveDirectory.path);
    await Hive.openBox<String>('vocalis_books');
  });

  setUp(() async {
    await Hive.box<String>('vocalis_books').clear();
  });

  tearDownAll(() async {
    await Hive.close();
    await _hiveDirectory.delete(recursive: true);
  });

  testWidgets('Vocalis opens with an inviting empty library', (tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('vocalis'), findsOneWidget);
    expect(find.text('Your books, read aloud.'), findsOneWidget);
    expect(find.text('Your shelf is waiting'), findsOneWidget);
    expect(find.text('Add a book'), findsWidgets);
    expect(find.text('Choose a voice'), findsWidgets);
  });

  testWidgets('restores saved books and displays reading progress', (
    tester,
  ) async {
    final book = BookEntry(
      id: 'saved-book',
      title: 'Saved book',
      author: 'A reader',
      text: 'The saved passage.',
      format: 'TXT',
      progress: 0.35,
    );
    await tester.runAsync(
      () => Hive.box<String>(
        'vocalis_books',
      ).put(book.id, jsonEncode(book.toJson())),
    );

    await tester.pumpWidget(const MyApp());

    expect(find.text('Saved book'), findsOneWidget);
    expect(find.text('Continue · 35%'), findsOneWidget);
  });
}
