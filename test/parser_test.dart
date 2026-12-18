import 'package:book_reader/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes a TXT title from a file name', () {
    expect(titleFromFileName('the-last_book.epub'), 'the last book');
  });

  test('converts EPUB HTML and numeric entities to plain text', () {
    expect(
      plainTextFromHtml(
        '<h1>Chapter&nbsp;One</h1><p>Fish &amp; chips &#33; &#x263A;</p>',
      ),
      'Chapter One\n\nFish & chips ! ☺',
    );
  });

  test('replaces invalid numeric HTML entities safely', () {
    expect(
      plainTextFromHtml('Before &#xD800; after &#999999999999999999;'),
      'Before � after �',
    );
  });
}
