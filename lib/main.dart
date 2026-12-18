import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:epubx/epubx.dart' show EpubChapter, EpubReader;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'book_entry.dart';
import 'book_parser.dart';

export 'book_entry.dart';
export 'book_parser.dart';

const _booksBoxName = 'vocalis_books';
const _ink = Color(0xFF30213F);
const _moss = Color(0xFF7B4DFF);
const _paper = Color(0xFFF8F5FF);
const _muted = Color(0xFF786F83);
const _line = Color(0xFFE9E1F2);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  await Hive.openBox<String>(_booksBoxName);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vocalis',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: _paper,
        colorScheme: ColorScheme.fromSeed(seedColor: _moss, surface: _paper),
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: _ink, height: 1.5),
        ),
      ),
      home: const LibraryScreen(),
    );
  }
}

String _voiceLabel(Map<String, dynamic> voice) {
  final name = voice['name']?.toString() ?? 'Voice';
  final locale = voice['locale']?.toString() ?? '';
  return locale.isEmpty ? name : '$name · $locale';
}

Future<void> _previewVoice(FlutterTts tts, Map<String, dynamic> voice) async {
  await tts.stop();
  await tts.setVoice(
    voice.map((key, value) => MapEntry(key, value.toString())),
  );
  await tts.speak('Hello, this is a preview of this voice.');
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final List<BookEntry> _books = [];
  final Box<String> _booksBox = Hive.box<String>(_booksBoxName);
  final FlutterTts _voiceTts = FlutterTts();
  List<Map<String, dynamic>> _voices = [];
  Map<String, dynamic>? _selectedVoice;
  bool _isLoadingVoices = true;
  bool _isImporting = false;

  @override
  void initState() {
    super.initState();
    for (final entry in _booksBox.toMap().entries) {
      try {
        final json = jsonDecode(entry.value) as Map<String, dynamic>;
        _books.add(BookEntry.fromJson(json));
      } catch (_) {
        unawaited(_booksBox.delete(entry.key));
      }
    }
    _loadVoices();
  }

  Future<void> _loadVoices() async {
    try {
      final result = await _voiceTts.getVoices;
      final voices =
          (result as List<dynamic>)
              .whereType<Map>()
              .map((voice) => Map<String, dynamic>.from(voice))
              .toList()
            ..sort((a, b) => _voiceLabel(a).compareTo(_voiceLabel(b)));
      if (mounted) {
        setState(() {
          _voices = voices;
          _selectedVoice = voices.isEmpty ? null : voices.first;
          _isLoadingVoices = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingVoices = false);
    }
  }

  Future<void> _addBook() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['txt', 'epub'],
      );
      if (file == null) return;
      setState(() => _isImporting = true);
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw const FormatException('The selected book could not be read.');
      }

      final book = await _parseBook(file.name, bytes);
      final duplicate = _books.where(
        (item) =>
            item.format == book.format &&
            item.title == book.title &&
            item.author == book.author &&
            item.text == book.text,
      );
      if (duplicate.isNotEmpty) {
        if (!mounted) return;
        setState(() => _isImporting = false);
        _showMessage('This book is already in your library.');
        _openBook(duplicate.first);
        return;
      }
      await _booksBox.put(book.id, jsonEncode(book.toJson()));
      if (!mounted) return;
      setState(() {
        _books.insert(0, book);
        _isImporting = false;
      });
      _openBook(book);
    } on FormatException catch (error) {
      if (!mounted) return;
      setState(() => _isImporting = false);
      _showMessage(error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _isImporting = false);
      _showMessage('Could not import this book: $error');
    }
  }

  Future<BookEntry> _parseBook(String fileName, Uint8List bytes) async {
    final extension = fileName.split('.').last.toLowerCase();
    if (extension == 'txt') {
      final text = utf8.decode(bytes, allowMalformed: true).trim();
      if (text.isEmpty) {
        throw const FormatException(
          'This text file does not contain any text.',
        );
      }
      return BookEntry(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: titleFromFileName(fileName),
        author: 'Unknown author',
        text: text,
        format: 'TXT',
      );
    }

    if (extension == 'epub') {
      final epub = await EpubReader.readBook(bytes);
      final chapters = <String>[];
      void collect(List<EpubChapter>? items) {
        for (final chapter in items ?? const <EpubChapter>[]) {
          final content = plainTextFromHtml(chapter.HtmlContent ?? '');
          if (content.isNotEmpty) {
            final title = chapter.Title?.trim();
            chapters.add(
              [
                if (title != null && title.isNotEmpty) title,
                content,
              ].join('\n\n'),
            );
          }
          collect(chapter.SubChapters);
        }
      }

      collect(epub.Chapters);
      final text = chapters.join('\n\n');
      if (text.isEmpty) {
        throw const FormatException('No readable text was found in this EPUB.');
      }
      return BookEntry(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: epub.Title?.trim().isNotEmpty == true
            ? epub.Title!.trim()
            : titleFromFileName(fileName),
        author: epub.Author?.trim().isNotEmpty == true
            ? epub.Author!.trim()
            : 'Unknown author',
        text: text,
        format: 'EPUB',
      );
    }

    throw const FormatException('Please choose a TXT or EPUB book.');
  }

  void _openBook(BookEntry book) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          book: book,
          initialVoice: _selectedVoice,
          onVoiceChanged: (voice) => setState(() => _selectedVoice = voice),
          onProgressChanged: (updated) => unawaited(_persistBook(updated)),
        ),
      ),
    );
  }

  Future<void> _persistBook(BookEntry book) async {
    final index = _books.indexWhere((item) => item.id == book.id);
    if (index < 0) return;
    setState(() => _books[index] = book);
    try {
      await _booksBox.put(book.id, jsonEncode(book.toJson()));
    } catch (error) {
      if (mounted) _showMessage('Could not save your reading position: $error');
    }
  }

  Future<void> _deleteBook(BookEntry book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove book?'),
        content: Text('Remove "${book.title}" from your Vocalis library?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB42318),
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final index = _books.indexWhere((item) => item.id == book.id);
      if (index < 0) return;
      await _booksBox.delete(book.id);
      if (!mounted) return;
      setState(() => _books.removeAt(index));

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('"${book.title}" was removed.'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Undo',
            textColor: Colors.white,
            onPressed: () => unawaited(_restoreDeletedBook(book, index)),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        _showMessage('Could not remove this book: $error');
      }
    }
  }

  Future<void> _restoreDeletedBook(BookEntry book, int originalIndex) async {
    try {
      await _booksBox.put(book.id, jsonEncode(book.toJson()));
      if (!mounted) return;
      setState(() {
        if (_books.any((item) => item.id == book.id)) return;
        final index = originalIndex.clamp(0, _books.length).toInt();
        _books.insert(index, book);
      });
    } catch (error) {
      if (mounted) {
        _showMessage('Could not restore this book: $error');
      }
    }
  }

  Future<void> _chooseVoice() async {
    if (_isLoadingVoices) {
      _showMessage('Loading voices for this device. Try again in a moment.');
      return;
    }
    if (_voices.isEmpty) {
      setState(() => _isLoadingVoices = true);
      await _loadVoices();
      if (!mounted) return;
      if (_voices.isEmpty) {
        _showMessage('No text-to-speech voices were found on this device.');
        return;
      }
    }

    final voice = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            const Text(
              'Choose a voice',
              style: TextStyle(
                color: _ink,
                fontFamily: 'Georgia',
                fontSize: 24,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Tap a voice to use it. Use the speaker to hear a sample.',
              style: TextStyle(color: _muted, fontSize: 14),
            ),
            const SizedBox(height: 12),
            for (final option in _voices)
              ListTile(
                leading: const Icon(
                  Icons.record_voice_over_outlined,
                  color: _moss,
                ),
                title: Text(_voiceLabel(option)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Preview voice',
                      onPressed: () async {
                        try {
                          await _previewVoice(_voiceTts, option);
                        } catch (error) {
                          if (context.mounted) {
                            Navigator.pop(context);
                            _showMessage(
                              'Could not preview this voice: $error',
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.volume_up_outlined),
                    ),
                    if (identical(option, _selectedVoice))
                      const Icon(Icons.check_circle, color: _moss),
                  ],
                ),
                onTap: () => Navigator.pop(context, option),
              ),
          ],
        ),
      ),
    );
    if (voice != null && mounted) {
      setState(() => _selectedVoice = voice);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  void dispose() {
    _voiceTts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _TopBar(onAddBook: _addBook),
                  const SizedBox(height: 48),
                  const Text(
                    'WELCOME TO VOCALIS',
                    style: TextStyle(
                      color: _moss,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.8,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Your books, read aloud.',
                    style: Theme.of(context).textTheme.displaySmall?.copyWith(
                      color: _ink,
                      fontFamily: 'Georgia',
                      fontSize: 43,
                      height: 1.1,
                      letterSpacing: -1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const SizedBox(
                    width: 470,
                    child: Text(
                      'Add a book, choose a voice, and listen while you read along.',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 16,
                        height: 1.7,
                      ),
                    ),
                  ),
                  const SizedBox(height: 30),
                  _HeroCard(
                    isImporting: _isImporting,
                    onAddBook: _addBook,
                    onChooseVoice: _chooseVoice,
                    voiceLabel: _selectedVoice == null
                        ? null
                        : _voiceLabel(_selectedVoice!),
                  ),
                  const SizedBox(height: 42),
                  Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Your library',
                              style: TextStyle(
                                color: _ink,
                                fontFamily: 'Georgia',
                                fontSize: 27,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Books you add will appear here.',
                              style: TextStyle(color: _muted, fontSize: 14),
                            ),
                          ],
                        ),
                      ),
                      if (_books.isNotEmpty)
                        OutlinedButton.icon(
                          onPressed: _addBook,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add a book'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (_books.isEmpty)
                    _EmptyLibrary(onAddBook: _addBook)
                  else
                    _BookGrid(
                      books: _books,
                      onOpenBook: _openBook,
                      onDeleteBook: _deleteBook,
                    ),
                  const SizedBox(height: 42),
                  const Text(
                    'THREE EASY STEPS',
                    style: TextStyle(
                      color: _moss,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.8,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const _FeatureRow(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onAddBook});

  final VoidCallback onAddBook;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: Image.asset(
            'assets/images/vocalis_logo.png',
            width: 42,
            height: 42,
            fit: BoxFit.cover,
          ),
        ),
        const SizedBox(width: 11),
        const Text(
          'vocalis',
          style: TextStyle(
            color: _ink,
            fontFamily: 'Georgia',
            fontSize: 24,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.8,
          ),
        ),
        const Spacer(),
        FilledButton.icon(
          onPressed: onAddBook,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add a book'),
          style: FilledButton.styleFrom(
            backgroundColor: _moss,
            foregroundColor: Colors.white,
          ),
        ),
        const SizedBox(width: 5),
      ],
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.isImporting,
    required this.onAddBook,
    required this.onChooseVoice,
    required this.voiceLabel,
  });

  final bool isImporting;
  final VoidCallback onAddBook;
  final VoidCallback onChooseVoice;
  final String? voiceLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: [Color(0xFF5C2BD6), Color(0xFF9B6BFF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: 44,
            top: 0,
            bottom: 0,
            child: Center(
              child: Icon(
                Icons.menu_book_rounded,
                size: 180,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 570),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Listen to your books,\nyour way.',
                    style: TextStyle(
                      color: Colors.white,
                      fontFamily: 'Georgia',
                      fontSize: 29,
                      height: 1.23,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Add a TXT or EPUB book, choose a voice, and press play.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.78),
                      fontSize: 14,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: isImporting ? null : onAddBook,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFFFF9FF),
                          foregroundColor: _ink,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                        ),
                        icon: isImporting
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.add, size: 19),
                        label: Text(
                          isImporting ? 'Preparing your book...' : 'Add a book',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: onChooseVoice,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                        ),
                        icon: const Icon(
                          Icons.record_voice_over_outlined,
                          size: 18,
                        ),
                        label: const Text('Choose a voice'),
                      ),
                    ],
                  ),
                  if (voiceLabel != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Selected voice: $voiceLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.82),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onAddBook});

  final VoidCallback onAddBook;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFCFF),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _line),
      ),
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: const Color(0xFFF0E8FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(
              Icons.library_books_outlined,
              color: _moss,
              size: 27,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Your shelf is waiting',
            style: TextStyle(
              color: _ink,
              fontFamily: 'Georgia',
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 5),
          const Text(
            'Add a TXT or EPUB book to begin your listening journey.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted, fontSize: 14),
          ),
          const SizedBox(height: 15),
          TextButton.icon(
            onPressed: onAddBook,
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            label: const Text('Add a book'),
            style: TextButton.styleFrom(foregroundColor: _moss),
          ),
        ],
      ),
    );
  }
}

class _BookGrid extends StatelessWidget {
  const _BookGrid({
    required this.books,
    required this.onOpenBook,
    required this.onDeleteBook,
  });

  final List<BookEntry> books;
  final ValueChanged<BookEntry> onOpenBook;
  final ValueChanged<BookEntry> onDeleteBook;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 16,
      runSpacing: 16,
      children: [
        for (final book in books)
          SizedBox(
            width: 230,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => onOpenBook(book),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFCFF),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: _line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        Container(
                          height: 132,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF7443E8), Color(0xFFB88CFF)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.menu_book_rounded,
                            size: 38,
                            color: Colors.white,
                          ),
                        ),
                        Positioned(
                          right: 6,
                          top: 6,
                          child: IconButton(
                            tooltip: 'Remove ${book.title}',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.92,
                              ),
                              foregroundColor: const Color(0xFFB42318),
                            ),
                            onPressed: () => onDeleteBook(book),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _ink,
                        fontFamily: 'Georgia',
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      book.author,
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                    const SizedBox(height: 11),
                    Row(
                      children: [
                        const Icon(
                          Icons.headphones_rounded,
                          color: _moss,
                          size: 16,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          book.format,
                          style: const TextStyle(color: _muted, fontSize: 12),
                        ),
                        const Spacer(),
                        const Text(
                          'Open',
                          style: TextStyle(color: _moss, fontSize: 13),
                        ),
                        const Icon(Icons.chevron_right, color: _moss, size: 18),
                      ],
                    ),
                    if (book.progress > 0) ...[
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: book.progress.clamp(0, 1),
                          minHeight: 4,
                          backgroundColor: const Color(0xFFECE4FA),
                          color: _moss,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Continue · ${(book.progress * 100).round()}%',
                        style: const TextStyle(color: _muted, fontSize: 11),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow();

  @override
  Widget build(BuildContext context) {
    const features = [
      (Icons.upload_file_outlined, 'Add a book', 'Choose a TXT or EPUB file.'),
      (
        Icons.record_voice_over_outlined,
        'Choose a voice',
        'Pick from voices on your device.',
      ),
      (
        Icons.headphones_outlined,
        'Press play',
        'Adjust the speed as you listen.',
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < 650
            ? constraints.maxWidth
            : (constraints.maxWidth - 28) / 3;
        return Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final feature in features)
              SizedBox(
                width: width,
                child: Container(
                  padding: const EdgeInsets.all(17),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFCFF),
                    border: Border.all(color: _line),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(feature.$1, size: 20, color: _moss),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              feature.$2,
                              style: const TextStyle(
                                color: _ink,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              feature.$3,
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 12,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.book,
    this.initialVoice,
    this.onVoiceChanged,
    this.onProgressChanged,
  });

  final BookEntry book;
  final Map<String, dynamic>? initialVoice;
  final ValueChanged<Map<String, dynamic>>? onVoiceChanged;
  final ValueChanged<BookEntry>? onProgressChanged;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final FlutterTts _tts = FlutterTts();
  final ScrollController _readerController = ScrollController();
  List<Map<String, dynamic>> _voices = [];
  List<String> _speechChunks = [];
  Map<String, dynamic>? _selectedVoice;
  double _rate = 0.25;
  double _lastSavedProgress = 0;
  double? _pendingProgress;
  int _nextChunkIndex = 0;
  int _currentChunkIndex = 0;
  int _speechStartOffset = 0;
  int _resumeOffsetWithinChunk = 0;
  int _latestChunkEnd = 0;
  String? _currentChunk;
  Timer? _progressTimer;
  bool _isSpeaking = false;
  bool _isPaused = false;
  bool _runnerActive = false;
  bool _isLoadingVoices = true;
  bool _stopRequested = false;

  @override
  void initState() {
    super.initState();
    _lastSavedProgress = widget.book.progress;
    _readerController.addListener(_scheduleScrollProgress);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_lastSavedProgress > 0 && _readerController.hasClients) {
        final maxScroll = _readerController.position.maxScrollExtent;
        _readerController.jumpTo(maxScroll * _lastSavedProgress);
      }
    });
    _tts.setPauseHandler(() {
      if (mounted) setState(() => _isPaused = true);
    });
    _tts.setContinueHandler(() {
      if (mounted) setState(() => _isPaused = false);
    });
    _tts.setProgressHandler(_onSpeechProgress);
    _tts.setErrorHandler((_) {
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isPaused = false;
          _runnerActive = false;
        });
        _message('Speech playback stopped unexpectedly.');
      }
    });
    _loadVoices();
  }

  Future<void> _loadVoices() async {
    try {
      final result = await _tts.getVoices;
      final voices =
          (result as List<dynamic>)
              .whereType<Map>()
              .map((voice) => Map<String, dynamic>.from(voice))
              .toList()
            ..sort((a, b) => _voiceLabel(a).compareTo(_voiceLabel(b)));
      if (mounted) {
        setState(() {
          _voices = voices;
          _isLoadingVoices = false;
          _selectedVoice =
              widget.initialVoice ?? (voices.isEmpty ? null : voices.first);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingVoices = false);
    }
  }

  Future<void> _play() async {
    if (_isPaused) {
      await _resume();
      return;
    }
    if (_runnerActive || _isSpeaking) return;
    if (_voices.isEmpty && _isLoadingVoices) {
      _message('Loading voices for this device. Try again in a moment.');
      return;
    }
    try {
      _stopRequested = false;
      await _tts.setSpeechRate(_rate);
      final voice = _selectedVoice;
      if (voice != null) {
        await _tts.setVoice(
          voice.map((key, value) => MapEntry(key, value.toString())),
        );
      }
      final text = widget.book.text;
      _speechStartOffset = _lastSavedProgress >= 1
          ? 0
          : (_lastSavedProgress * text.length).floor();
      _speechChunks = _splitText(text.substring(_speechStartOffset));
      _nextChunkIndex = 0;
      _currentChunkIndex = 0;
      _currentChunk = null;
      _resumeOffsetWithinChunk = 0;
      _latestChunkEnd = 0;
      if (_speechChunks.isEmpty) return;
      setState(() {
        _isSpeaking = true;
        _isPaused = false;
      });
      await _tts.awaitSpeakCompletion(true);
      _runnerActive = true;
      await _speakRemainingChunks();
    } catch (_) {
      _runnerActive = false;
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isPaused = false;
        });
        _message(
          'Could not start speech. Check that a device voice is available.',
        );
      }
    }
  }

  Future<void> _speakRemainingChunks() async {
    while (_nextChunkIndex < _speechChunks.length &&
        !_stopRequested &&
        !_isPaused) {
      _currentChunkIndex = _nextChunkIndex;
      _currentChunk = _speechChunks[_currentChunkIndex];
      _resumeOffsetWithinChunk = 0;
      _latestChunkEnd = 0;
      await _tts.speak(_currentChunk!);
      if (_stopRequested || _isPaused) {
        _runnerActive = false;
        return;
      }
      _nextChunkIndex++;
    }

    _runnerActive = false;
    if (!_stopRequested && !_isPaused && mounted) {
      setState(() => _isSpeaking = false);
      _scheduleProgressSave(1);
    }
  }

  Future<void> _resume() async {
    final chunk = _currentChunk;
    if (chunk == null) {
      setState(() {
        _isPaused = false;
        _isSpeaking = true;
      });
      _runnerActive = true;
      await _speakRemainingChunks();
      return;
    }
    try {
      _stopRequested = false;
      final remainingOffset = _latestChunkEnd.clamp(0, chunk.length).toInt();
      final remainingChunk = chunk.substring(remainingOffset);
      _resumeOffsetWithinChunk += remainingOffset;
      _latestChunkEnd = 0;
      _currentChunk = remainingChunk.isEmpty ? null : remainingChunk;
      setState(() {
        _isPaused = false;
        _isSpeaking = true;
      });
      if (remainingChunk.isEmpty) {
        _nextChunkIndex = _currentChunkIndex + 1;
      } else {
        await _tts.speak(remainingChunk);
        if (_stopRequested || _isPaused) {
          _runnerActive = false;
          return;
        }
        _nextChunkIndex = _currentChunkIndex + 1;
      }
      if (_stopRequested) return;
      _runnerActive = true;
      await _speakRemainingChunks();
    } catch (_) {
      _runnerActive = false;
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isPaused = false;
        });
        _message('Could not resume reading aloud.');
      }
    }
  }

  Future<void> _pause() async {
    if (!_isSpeaking || _isPaused) return;
    setState(() => _isPaused = true);
    try {
      await _tts.pause();
    } catch (error) {
      if (mounted) {
        setState(() => _isPaused = false);
        _message('Could not pause playback: $error');
      }
    }
  }

  void _scheduleScrollProgress() {
    if (!_readerController.hasClients) return;
    final position = _readerController.position;
    if (position.maxScrollExtent <= 0) return;
    _scheduleProgressSave(position.pixels / position.maxScrollExtent);
  }

  void _onSpeechProgress(String text, int start, int end, String word) {
    if (widget.book.text.isEmpty || _speechChunks.isEmpty) return;
    _latestChunkEnd = end;
    final completedCharacters = _speechChunks
        .take(_currentChunkIndex)
        .fold<int>(0, (total, chunk) => total + chunk.length);
    final progress =
        (_speechStartOffset +
            completedCharacters +
            _resumeOffsetWithinChunk +
            end) /
        widget.book.text.length;
    _scheduleProgressSave(progress);
  }

  void _scheduleProgressSave(double value) {
    final progress = value.clamp(0, 1).toDouble();
    if ((progress - _lastSavedProgress).abs() < 0.005) return;
    _lastSavedProgress = progress;
    _pendingProgress = progress;
    _progressTimer?.cancel();
    _progressTimer = Timer(const Duration(milliseconds: 500), () {
      final pending = _pendingProgress;
      _pendingProgress = null;
      if (mounted && pending != null) {
        widget.onProgressChanged?.call(widget.book.copyWith(progress: pending));
      }
    });
  }

  List<String> _splitText(String text) {
    const maxLength = 1800;
    final chunks = <String>[];
    var current = StringBuffer();
    for (final paragraph in text.split(RegExp(r'\n+'))) {
      if (paragraph.length > maxLength) {
        if (current.isNotEmpty) {
          chunks.add(current.toString());
          current = StringBuffer();
        }
        for (var start = 0; start < paragraph.length; start += maxLength) {
          chunks.add(
            paragraph.substring(
              start,
              (start + maxLength).clamp(0, paragraph.length),
            ),
          );
        }
      } else if (current.length + paragraph.length + 1 > maxLength) {
        chunks.add(current.toString());
        current = StringBuffer(paragraph);
      } else {
        if (current.isNotEmpty) current.write('\n');
        current.write(paragraph);
      }
    }
    if (current.isNotEmpty) chunks.add(current.toString());
    return chunks;
  }

  Future<void> _stop() async {
    _stopRequested = true;
    _isPaused = false;
    await _tts.stop();
    _runnerActive = false;
    if (mounted) {
      setState(() {
        _isSpeaking = false;
        _isPaused = false;
      });
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _chooseVoice() async {
    if (_isLoadingVoices) {
      _message('Loading voices for this device. Try again in a moment.');
      return;
    }
    if (_voices.isEmpty) {
      _message('No text-to-speech voices were found on this device.');
      return;
    }
    final voice = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            const Text(
              'Choose a voice',
              style: TextStyle(
                color: _ink,
                fontFamily: 'Georgia',
                fontSize: 24,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Voice and accent options depend on your device.',
              style: TextStyle(color: _muted, fontSize: 14),
            ),
            const SizedBox(height: 12),
            for (final option in _voices)
              ListTile(
                leading: const Icon(
                  Icons.record_voice_over_outlined,
                  color: _moss,
                ),
                title: Text(_voiceLabel(option)),
                trailing: identical(option, _selectedVoice)
                    ? const Icon(Icons.check_circle, color: _moss)
                    : null,
                onTap: () => Navigator.pop(context, option),
              ),
          ],
        ),
      ),
    );
    if (voice != null && mounted) {
      setState(() => _selectedVoice = voice);
      widget.onVoiceChanged?.call(voice);
    }
  }

  @override
  void dispose() {
    _stopRequested = true;
    _progressTimer?.cancel();
    final pending = _pendingProgress;
    if (pending != null) {
      widget.onProgressChanged?.call(widget.book.copyWith(progress: pending));
    }
    _tts.stop();
    _readerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paragraphs = widget.book.text.split(RegExp(r'\n+'));
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _paper,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/images/vocalis_logo.png',
                width: 34,
                height: 34,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 9),
            const Text(
              'Vocalis',
              style: TextStyle(
                color: _ink,
                fontFamily: 'Georgia',
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: _chooseVoice,
            icon: const Icon(Icons.record_voice_over_outlined, size: 19),
            label: const Text('Voice'),
            style: TextButton.styleFrom(foregroundColor: _moss),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    controller: _readerController,
                    padding: const EdgeInsets.fromLTRB(28, 25, 28, 30),
                    children: [
                      Text(
                        widget.book.format.toUpperCase(),
                        style: const TextStyle(
                          color: _moss,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        widget.book.title,
                        style: const TextStyle(
                          color: _ink,
                          fontFamily: 'Georgia',
                          fontSize: 34,
                          fontWeight: FontWeight.w600,
                          height: 1.18,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        widget.book.author,
                        style: const TextStyle(color: _muted),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 22),
                        child: Divider(color: _line),
                      ),
                      for (final paragraph in paragraphs.where(
                        (p) => p.trim().isNotEmpty,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: Text(
                            paragraph.trim(),
                            style: const TextStyle(
                              color: Color(0xFF443750),
                              fontFamily: 'Georgia',
                              fontSize: 18,
                              height: 1.85,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                _PlayerBar(
                  isSpeaking: _isSpeaking,
                  isPaused: _isPaused,
                  rate: _rate,
                  voiceLabel: _selectedVoice == null
                      ? (_isLoadingVoices ? 'Loading voices…' : 'Device voice')
                      : _voiceLabel(_selectedVoice!),
                  onPlay: _play,
                  onPause: _pause,
                  onStop: _stop,
                  onRateChanged: (rate) async {
                    setState(() => _rate = rate);
                    await _tts.setSpeechRate(rate);
                  },
                  onChooseVoice: _chooseVoice,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerBar extends StatelessWidget {
  const _PlayerBar({
    required this.isSpeaking,
    required this.isPaused,
    required this.rate,
    required this.voiceLabel,
    required this.onPlay,
    required this.onPause,
    required this.onStop,
    required this.onRateChanged,
    required this.onChooseVoice,
  });

  final bool isSpeaking;
  final bool isPaused;
  final double rate;
  final String voiceLabel;
  final VoidCallback onPlay;
  final VoidCallback onPause;
  final VoidCallback onStop;
  final ValueChanged<double> onRateChanged;
  final VoidCallback onChooseVoice;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 18),
      decoration: const BoxDecoration(
        color: Color(0xFFFFFCFF),
        border: Border(top: BorderSide(color: _line)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton.filled(
                onPressed: isSpeaking && !isPaused ? onPause : onPlay,
                style: IconButton.styleFrom(
                  backgroundColor: _moss,
                  foregroundColor: Colors.white,
                ),
                icon: Icon(
                  isSpeaking && !isPaused
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
              if (isSpeaking) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Stop',
                  onPressed: onStop,
                  icon: const Icon(Icons.stop_rounded, color: _ink),
                ),
              ],
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPaused
                          ? 'Paused'
                          : isSpeaking
                          ? 'Reading aloud'
                          : 'Ready when you are',
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      voiceLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Choose voice',
                onPressed: onChooseVoice,
                icon: const Icon(Icons.tune_rounded, color: _moss),
              ),
            ],
          ),
          Row(
            children: [
              const Text(
                'Speed',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
              Expanded(
                child: Slider(
                  value: rate,
                  min: 0.125,
                  max: 0.75,
                  onChanged: onRateChanged,
                  activeColor: _moss,
                ),
              ),
              Text(
                '${(rate * 2 + 0.5).toStringAsFixed(1)}×',
                style: const TextStyle(color: _ink, fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
