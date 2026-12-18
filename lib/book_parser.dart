String plainTextFromHtml(String html) {
  return html
      .replaceAll(
        RegExp(
          r'<(br|p|/p|div|/div|h[1-6]|/h[1-6]|li|/li)[^>]*>',
          caseSensitive: false,
        ),
        '\n',
      )
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAllMapped(
        RegExp(r'&#x([0-9a-fA-F]+);'),
        (match) => _decodeNumericEntity(int.parse(match.group(1)!, radix: 16)),
      )
      .replaceAllMapped(
        RegExp(r'&#([0-9]+);'),
        (match) => _decodeNumericEntity(int.parse(match.group(1)!)),
      )
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n\n')
      .trim();
}

String titleFromFileName(String fileName) {
  final name = fileName.replaceFirst(RegExp(r'\.[^.]+$'), '');
  return name.replaceAll(RegExp(r'[_-]+'), ' ').trim();
}

String _decodeNumericEntity(int codePoint) {
  if (codePoint < 0 ||
      codePoint > 0x10FFFF ||
      (codePoint >= 0xD800 && codePoint <= 0xDFFF)) {
    return '\uFFFD';
  }
  return String.fromCharCode(codePoint);
}
