import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/breakpoints.dart';
import '../core/yomu_colors.dart';
import '../components/book_card.dart';
import '../components/glass_container.dart';
import '../providers/library_provider.dart';
import '../models/book_model.dart';
import '../services/book_service.dart';
import 'reading_screen.dart';
import './library/widgets/empty_library_view.dart';
import './library/widgets/library_header.dart';
import './library/widgets/add_book_fab.dart';
import 'edit_book_screen.dart';
import '../components/book_overlay_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';
import '../utils/tutorial_helper.dart';
import 'reading/widgets/share_with_notes.dart';
import 'reading/widgets/shared_notes_prompts.dart';
import '../components/pending_notes_banner.dart';
import '../providers/shared_welcome_provider.dart';
import '../services/annotation_share_service.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _selectedBookIds = {};
  bool _isSelectionMode = false;

  final GlobalKey _fabKey = GlobalKey();
  final GlobalKey _firstBookMenuKey = GlobalKey();
  final GlobalKey _filterKey = GlobalKey();

  bool _fabTutorialShown = true;
  bool _bookCardTutorialShown = true;

  /// Notes shared without their book, waiting for it.
  List<PendingNotes> _pending = const [];

  Future<void> _loadPending() async {
    try {
      final pending = await AnnotationShareService().listPending();
      if (mounted) setState(() => _pending = pending);
    } catch (e) {
      debugPrint('Could not list waiting notes: $e');
    }
  }

  Future<void> _placePending(PendingNotes notes) async {
    final result = await offerToPlaceNotes(
      context,
      pendingPath: notes.path,
      manifest: notes.manifest,
      book: notes.similarBook!,
    );
    await _loadPending();
    if (result == null || !mounted) return;
    await ref.read(libraryProvider.notifier).loadBooks();
    ref.read(sharedWelcomeProvider.notifier).state = SharedWelcome(
      bookId: result.book!.id!,
      sharedBy: result.manifest.sharedBy,
      newNotes: result.added,
      newReplies: result.repliesAdded,
    );
    _showBookDetails(result.book!);
  }

  Future<void> _discardPending(PendingNotes notes) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.yomu.surface,
        title: Text(
          'Discard these notes?',
          style: TextStyle(color: context.yomu.textPrimary),
        ),
        content: Text(
          '${notes.manifest.sharedBy ?? 'Someone'}\'s notes on '
          '"${notes.manifest.title}" will be deleted. You can\'t undo this.',
          style: TextStyle(color: context.yomu.tint(0.70)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('KEEP'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'DISCARD',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AnnotationShareService().discardPending(notes.path);
    await _loadPending();
  }

  void _toggleSelection(Book book) {
    if (book.id == null) return;
    setState(() {
      if (_selectedBookIds.contains(book.id)) {
        _selectedBookIds.remove(book.id);
        if (_selectedBookIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _selectedBookIds.add(book.id!);
        _isSelectionMode = true;
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedBookIds.clear();
      _isSelectionMode = false;
    });
  }

  @override
  void initState() {
    super.initState();
    _checkFirstLaunch();
    _loadPending();
  }

  Future<void> _checkFirstLaunch() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;

    final isMainFirstLaunch = prefs.getBool('is_first_launch') ?? true;
    if (isMainFirstLaunch) return;

    _fabTutorialShown = !(prefs.getBool('is_first_launch_library_fab') ?? true);
    _bookCardTutorialShown =
        !(prefs.getBool('is_first_launch_library_book_card') ?? true);

    if (!_fabTutorialShown) {
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) _showFabTutorial();
      });
    } else if (!_bookCardTutorialShown) {
      final state = ref.read(libraryProvider);
      if (state.allBooks.isNotEmpty) {
        Future.delayed(const Duration(milliseconds: 500), () {
          if (mounted) _showBookCardTutorial();
        });
      }
    }
  }

  void _showFabTutorial() {
    final targets = [
      TutorialHelper.createTarget(
        identify: "filter_target",
        keyTarget: _filterKey,
        alignSkip: Alignment.bottomRight,
        title: "Filter & Sort",
        description:
            "Tap here to filter your library by genre, author, folder, or sorting method.",
        contentAlign: ContentAlign.bottom,
        crossAxisAlignment: CrossAxisAlignment.end,
        textAlign: TextAlign.right,
      ),
      TutorialHelper.createTarget(
        identify: "fab_target",
        keyTarget: _fabKey,
        alignSkip: Alignment.topLeft,
        title: "Add Books",
        description: "Tap the + button to add new books to your library.",
        contentAlign: Breakpoints.isWide(context)
            ? ContentAlign.bottom
            : ContentAlign.top,
        crossAxisAlignment: CrossAxisAlignment.end,
        textAlign: TextAlign.right,
      ),
    ];

    TutorialHelper.showTutorial(
      context: context,
      targets: targets,
      onFinish: _setFabTutorialShown,
      onSkip: () {
        _setFabTutorialShown();
        return true;
      },
    );
  }

  void _setFabTutorialShown() {
    SharedPreferences.getInstance().then((prefs) {
      prefs.setBool('is_first_launch_library_fab', false);
    });
    _fabTutorialShown = true;
    final state = ref.read(libraryProvider);
    if (!_bookCardTutorialShown && state.allBooks.isNotEmpty) {
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) _showBookCardTutorial();
      });
    }
  }

  void _showBookCardTutorial() {
    final targets = [
      TutorialHelper.createTarget(
        identify: "book_menu_target",
        keyTarget: _firstBookMenuKey,
        alignSkip: Alignment.bottomRight,
        title: "Edit Book Info",
        description:
            "Tap the three dots to edit the book's cover, title, or author.\n\nLong-pressing the card is used to select multiple books!",
        contentAlign: ContentAlign.bottom,
      ),
    ];

    TutorialHelper.showTutorial(
      context: context,
      targets: targets,
      onFinish: _setBookCardTutorialShown,
      onSkip: () {
        _setBookCardTutorialShown();
        return true;
      },
    );
  }

  void _setBookCardTutorialShown() {
    SharedPreferences.getInstance().then((prefs) {
      prefs.setBool('is_first_launch_library_book_card', false);
    });
    _bookCardTutorialShown = true;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _handleSelectiveImport() async {
    final notifier = ref.read(libraryProvider.notifier);
    final bookService = BookService();

    final hasPermission = await bookService.requestPermissions();
    if (!hasPermission) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('Storage permission is required to import books.'),
            ),
          );
      }
      return;
    }

    final paths = await bookService.pickImportPaths();
    if (paths.isEmpty) return;
    final summary = await notifier.importIncoming(paths);
    await _loadPending();

    final count = summary.books.length;
    final messages = [
      if (count > 0) 'Imported $count ${count == 1 ? 'book' : 'books'}.',
      ...summary.messages(),
    ];
    if (mounted && messages.isNotEmpty) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(messages.join('\n')),
            duration: Duration(seconds: messages.length > 1 ? 6 : 4),
            action: SnackBarAction(
              label: 'OK',
              onPressed: () {},
              textColor: context.yomu.accent,
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryProvider);

    // Adding the book that waiting notes were made in uses them up.
    ref.listen(
      libraryProvider.select((s) => s.allBooks.length),
      (_, _) => _loadPending(),
    );

    ref.listen(libraryProvider, (previous, next) {
      if (_fabTutorialShown &&
          !_bookCardTutorialShown &&
          (previous == null || previous.allBooks.isEmpty) &&
          next.allBooks.isNotEmpty) {
        Future.delayed(const Duration(milliseconds: 500), () {
          if (mounted) _showBookCardTutorial();
        });
      }
    });

    final isWide = Breakpoints.isWide(context);

    return Scaffold(
      backgroundColor: context.yomu.background,
      appBar: AppBar(
        toolbarHeight: 0,
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: state.isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_isSelectionMode)
                  _buildSelectionHeader()
                else
                  LibraryHeader(
                    searchController: _searchController,
                    filterKey: _filterKey,
                    onAddBooks: _handleSelectiveImport,
                    // The header button replaces the floating one in wide
                    // windows, so the tutorial's key moves with it.
                    addButtonKey: isWide ? _fabKey : null,
                  ),
                if (!_isSelectionMode && _pending.isNotEmpty)
                  PendingNotesBanner(
                    pending: _pending,
                    onPlace: _placePending,
                    onAddBook: _handleSelectiveImport,
                    onDiscard: _discardPending,
                  ),
                Expanded(
                  child: state.allBooks.isEmpty
                      ? EmptyLibraryView(onImportFiles: _handleSelectiveImport)
                      : _buildBookGrid(state.filteredBooks),
                ),
              ],
            ),
      floatingActionButton: isWide
          ? null
          : Padding(
        padding: EdgeInsets.only(
          bottom: (MediaQuery.paddingOf(context).bottom - 30).clamp(
            0.0,
            double.infinity,
          ),
        ),
        child: AddBookFab(key: _fabKey, onPressed: _handleSelectiveImport),
      ),
    );
  }

  Widget _buildBookGrid(List<Book> books) {
    final isWide = Breakpoints.isWide(context);
    final padding = isWide
        ? const EdgeInsets.fromLTRB(
            Breakpoints.desktopGutter,
            20,
            Breakpoints.desktopGutter,
            48,
          )
        : const EdgeInsets.only(left: 16, right: 16, top: 16, bottom: 120);
    final crossAxisSpacing = isWide ? 24.0 : 16.0;
    // Two columns on phones; wider windows add columns so covers stay
    // book-sized instead of growing with the window.
    final maxCardWidth = isWide ? 205.0 : 220.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final usable = constraints.maxWidth - padding.horizontal;
        final columns =
            (usable / (maxCardWidth + crossAxisSpacing)).ceil().clamp(1, 99);
        final cardWidth = math.max(
          BookCard.padding * 2 + 1,
          (usable - crossAxisSpacing * (columns - 1)) / columns,
        );
        return _bookGridView(
          books,
          padding: padding,
          // Rows are as tall as a card needs, measured, so a two-line title
          // or a larger text size never runs off the bottom of the card.
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: BookCard.heightFor(context, cardWidth),
            crossAxisSpacing: crossAxisSpacing,
            mainAxisSpacing: isWide ? 28 : 16,
          ),
        );
      },
    );
  }

  Widget _bookGridView(
    List<Book> books, {
    required EdgeInsets padding,
    required SliverGridDelegate gridDelegate,
  }) {
    return GridView.builder(
      padding: padding,
      gridDelegate: gridDelegate,
      itemCount: books.length,
      itemBuilder: (context, index) {
        final book = books[index];
        final isSelected = _selectedBookIds.contains(book.id);
        return BookCard(
          book: book,
          isSelected: isSelected,
          selectionMode: _isSelectionMode,
          menuKey: index == 0 ? _firstBookMenuKey : null,
          onTap: () {
            if (_isSelectionMode) {
              _toggleSelection(book);
            } else {
              _showBookDetails(book);
            }
          },
          onLongPress: (pos) {
            if (!_isSelectionMode) {
              _toggleSelection(book);
            } else {
              _showBookOptions(book, pos);
            }
          },
          onMenuPressed: (pos) => _showBookOptions(book, pos),
          onSecondaryTap: (pos) => _showBookOptions(book, pos),
        );
      },
    );
  }

  Widget _buildSelectionHeader() {
    final colors = context.yomu;
    return Padding(
      padding: Breakpoints.isWide(context)
          ? const EdgeInsets.fromLTRB(
              Breakpoints.desktopGutter,
              24,
              Breakpoints.desktopGutter,
              8,
            )
          : const EdgeInsets.all(16),
      child: GlassContainer(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        borderRadius: 12,
        child: Row(
          children: [
            IconButton(
              icon: Icon(Icons.close, color: colors.tint(0.70)),
              onPressed: _clearSelection,
            ),
            const SizedBox(width: 8),
            Text(
              '${_selectedBookIds.length} selected',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Select All',
              icon: Icon(Icons.select_all, color: colors.tint(0.70)),
              onPressed: () {
                setState(() {
                  final filteredBooks = ref.read(libraryProvider).filteredBooks;
                  for (final book in filteredBooks) {
                    if (book.id != null) _selectedBookIds.add(book.id!);
                  }
                  _isSelectionMode = true;
                });
              },
            ),
            IconButton(
              tooltip: 'Add to Category',
              icon: Icon(Icons.label_outline, color: colors.tint(0.70)),
              onPressed: _showBatchTagDialog,
            ),
            IconButton(
              tooltip: 'Remove Selected',
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              onPressed: _handleBatchDelete,
            ),
          ],
        ),
      ),
    );
  }

  void _showBatchTagDialog() async {
    if (_selectedBookIds.isEmpty) return;
    final textController = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.yomu.surface,
        title: Text(
          'Add to Category',
          style: TextStyle(color: context.yomu.textPrimary),
        ),
        content: TextField(
          controller: textController,
          style: TextStyle(color: context.yomu.textPrimary),
          decoration: InputDecoration(
            hintText: 'Enter category name',
            hintStyle: TextStyle(color: context.yomu.tint(0.54)),
            filled: true,
            fillColor: context.yomu.surface.withValues(alpha: 0.8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: context.yomu.tint(0.60)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Add',
              style: TextStyle(color: context.yomu.accent),
            ),
          ),
        ],
      ),
    );

    if (confirm == true && textController.text.trim().isNotEmpty) {
      final notifier = ref.read(libraryProvider.notifier);
      await notifier.batchAddTag(
        _selectedBookIds.toList(),
        textController.text.trim(),
      );
      _clearSelection();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(content: Text('Category added to selected books')),
          );
      }
    }
  }

  void _handleBatchDelete() async {
    if (_selectedBookIds.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.yomu.surface,
        title: Text(
          'Remove Books',
          style: TextStyle(color: context.yomu.textPrimary),
        ),
        content: Text(
          'Are you sure you want to remove ${_selectedBookIds.length} books? Your reading progress and history will be kept if you re-import them.',
          style: TextStyle(color: context.yomu.tint(0.70)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: context.yomu.tint(0.60)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Remove',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final notifier = ref.read(libraryProvider.notifier);
      for (final id in _selectedBookIds) {
        notifier.deleteBook(id);
      }
      _clearSelection();
    }
  }

  void _showBookDetails(Book book) {
    ref.read(currentlyReadingProvider.notifier).state = book;
    ref.read(libraryProvider.notifier).markBookAsOpened(book);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const ReadingScreen()),
    );
  }

  void _showBookOptions(Book book, Offset tapPosition) {
    BookOverlayMenu.show(
      context: context,
      book: book,
      position: tapPosition,
      onAction: (action) {
        switch (action) {
          case 'favorite':
            ref.read(libraryProvider.notifier).toggleBookFavorite(book);
            break;
          case 'edit':
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => EditBookScreen(book: book),
              ),
            );
            break;
          case 'share_notes':
            shareBookWithNotes(context, book);
            break;
          case 'delete':
            _showDeleteConfirmation(book);
            break;
        }
      },
    );
  }

  void _showDeleteConfirmation(Book book) async {
    bool deleteHistory = false;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final colors = context.yomu;
          return AlertDialog(
            backgroundColor: colors.surface,
            title: Text(
              'Remove Book',
              style: TextStyle(color: colors.textPrimary),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Are you sure you want to remove "${book.title}"?',
                  style: TextStyle(color: colors.tint(0.70)),
                ),
                const SizedBox(height: 16),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Remove reading history',
                    style: TextStyle(fontSize: 14, color: colors.tint(0.70)),
                  ),
                  value: deleteHistory,
                  activeColor: colors.accent,
                  onChanged: (val) {
                    setDialogState(() {
                      deleteHistory = val ?? false;
                    });
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  'Cancel',
                  style: TextStyle(color: colors.tint(0.60)),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text(
                  'Remove',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            ],
          );
        },
      ),
    );

    if (confirm == true) {
      ref
          .read(libraryProvider.notifier)
          .deleteBook(book.id!, deleteHistory: deleteHistory);
    }
  }
}
