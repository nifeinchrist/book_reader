class BookEntry {
  const BookEntry({
    required this.id,
    required this.title,
    required this.author,
    required this.text,
    required this.format,
    this.progress = 0,
  });

  final String id;
  final String title;
  final String author;
  final String text;
  final String format;
  final double progress;

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'text': text,
    'format': format,
    'progress': progress,
  };

  factory BookEntry.fromJson(Map<String, dynamic> json) => BookEntry(
    id: json['id'] as String,
    title: json['title'] as String,
    author: json['author'] as String,
    text: json['text'] as String,
    format: json['format'] as String,
    progress: (json['progress'] as num?)?.toDouble() ?? 0,
  );

  BookEntry copyWith({double? progress}) => BookEntry(
    id: id,
    title: title,
    author: author,
    text: text,
    format: format,
    progress: progress ?? this.progress,
  );
}
