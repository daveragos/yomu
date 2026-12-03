import 'dart:async';
import 'dart:io' as io;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:collection/collection.dart';
import '../core/constants.dart';
import '../models/book_model.dart';
import '../models/bookmark_model.dart';
import '../services/database_service.dart';
import '../services/book_service.dart';
import '../services/library_files.dart';
import '../services/file_storage_service.dart';
import '../services/annotation_share_service.dart';
import '../services/incoming_files.dart';
import '../models/quest_model.dart';
import '../services/notification_service.dart';
import '../services/celebrations.dart';
import '../core/platform_caps.dart';
import '../models/vocabulary_model.dart';

enum BookSortBy { title, author, recent }

enum BookStatusFilter { all, unread, reading, finished }

final currentlyReadingProvider = StateProvider<Book?>((ref) => null);

class DeferredNotification {
  final String title;
  final String body;
  final int id;
  final CelebrationKind kind;

  /// See [Celebration.key].
  final String key;

  DeferredNotification({
    required this.title,
    required this.body,
    required this.id,
    required this.kind,
    required this.key,
  });
}

class LibraryState {
  final List<Book> allBooks;
  final List<Book> filteredBooks;
  final String searchQuery;
  final bool isLoading;
  final String selectedAuthor;
  final String selectedGenre;
  final String selectedFolder;
  final BookStatusFilter statusFilter;
  final bool onlyFavorites;
  final String? selectedSeries;
  final String? selectedTag;
  final String selectedFileType;
  final BookSortBy sortBy;
  final bool sortAscending;
  final int currentStreak;
  final int totalXP;
  final int level;
  final int totalPagesRead;
  final int totalMinutesRead;
  final double weeklyPageGoal;
  final double weeklyMinuteGoal;
  final double weeklyXPGoal;
  final String weeklyGoalType; // Kept for backward compat with ActivityGraph
  final Map<String, int> dailyPages;
  final Map<String, int> dailyMinutes;
  final Map<String, int> dailyXP;
  final Set<String> unlockedAchievements;
  final List<Map<String, dynamic>> sessionHistory;
  final List<DailyQuest> dailyQuests;
  final bool isStreakActiveToday;
  final bool notificationsEnabled;
  final int reminderHour;
  final int reminderMinute;

  final int lastCelebratedLevel;
  final bool isReading;
  final int totalLookups;
  final List<DeferredNotification> deferredNotifications;

  LibraryState({
    required this.allBooks,
    required this.filteredBooks,
    this.searchQuery = '',
    this.isLoading = false,
    this.selectedAuthor = 'All',
    this.selectedGenre = 'All',
    this.selectedFolder = 'All',
    this.statusFilter = BookStatusFilter.all,
    this.onlyFavorites = false,
    this.selectedSeries = 'All',
    this.selectedTag = 'All',
    this.selectedFileType = 'All',
    this.sortBy = BookSortBy.recent,
    this.sortAscending = false,
    this.currentStreak = 0,
    this.totalXP = 0,
    this.level = 1,
    this.lastCelebratedLevel = 1,
    this.totalPagesRead = 0,
    this.totalMinutesRead = 0,
    this.weeklyPageGoal = 100,
    this.weeklyMinuteGoal = 0,
    this.weeklyXPGoal = 0,
    this.weeklyGoalType = 'pages',
    this.dailyPages = const {},
    this.dailyMinutes = const {},
    this.dailyXP = const {},
    this.unlockedAchievements = const {},
    this.sessionHistory = const [],
    this.dailyQuests = const [],
    this.isStreakActiveToday = false,
    this.notificationsEnabled = true,
    this.reminderHour = 20,
    this.reminderMinute = 0,
    this.isReading = false,
    this.totalLookups = 0,
    this.deferredNotifications = const [],
  });

  double get weeklyGoalValue {
    if (weeklyGoalType == 'pages') return weeklyPageGoal;
    if (weeklyGoalType == 'minutes') return weeklyMinuteGoal;
    return weeklyXPGoal;
  }

  Map<String, int> get dailyReadingValues {
    if (weeklyGoalType == 'pages') return dailyPages;
    if (weeklyGoalType == 'minutes') return dailyMinutes;
    return dailyXP;
  }

  List<int> get activityData {
    final values = dailyReadingValues;
    final activity = List<int>.filled(31, 0);
    final now = DateTime.now();
    final todayNormalized = DateTime(now.year, now.month, now.day);

    for (var entry in values.entries) {
      final sessionDate = DateTime.parse(entry.key);
      final difference = todayNormalized.difference(sessionDate).inDays;
      if (difference >= 0 && difference < 31) {
        final val = entry.value;
        int level = 0;
        final double goal = weeklyGoalValue / 7.0;
        if (val >= goal * 2.0) {
          level = 4;
        } else if (val >= goal) {
          level = 3;
        } else if (val >= goal * 0.5) {
          level = 2;
        } else if (val > 0) {
          level = 1;
        }
        activity[30 - difference] = level;
      }
    }
    return activity;
  }

  String get rankName =>
      YomuConstants.getRankForLevel(level, unlockedAchievements.length).name;

  int get weeklyPagesRead => _sumForCurrentWeek(dailyPages);
  int get weeklyMinutesRead => _sumForCurrentWeek(dailyMinutes);
  int get weeklyXPRead => _sumForCurrentWeek(dailyXP);

  bool get dailyGoalReached {
    final today = DateTime.now().toIso8601String().split('T')[0];
    final progress = dailyReadingValues[today] ?? 0;
    return progress >= (weeklyGoalValue / 7.0);
  }

  int _sumForCurrentWeek(Map<String, int> values) {
    final now = DateTime.now();
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - 1));

    int sum = 0;
    values.forEach((dateStr, val) {
      final date = DateTime.parse(dateStr);
      if (!date.isBefore(monday)) {
        sum += val;
      }
    });
    return sum;
  }

  LibraryState copyWith({
    List<Book>? allBooks,
    List<Book>? filteredBooks,
    String? searchQuery,
    bool? isLoading,
    String? selectedAuthor,
    String? selectedGenre,
    String? selectedFolder,
    BookStatusFilter? statusFilter,
    bool? onlyFavorites,
    String? selectedSeries,
    String? selectedTag,
    String? selectedFileType,
    BookSortBy? sortBy,
    bool? sortAscending,
    int? currentStreak,
    int? totalXP,
    int? level,
    int? lastCelebratedLevel,
    int? totalPagesRead,
    int? totalMinutesRead,
    double? weeklyPageGoal,
    double? weeklyMinuteGoal,
    double? weeklyXPGoal,
    String? weeklyGoalType,
    Map<String, int>? dailyPages,
    Map<String, int>? dailyMinutes,
    Map<String, int>? dailyXP,
    Set<String>? unlockedAchievements,
    List<Map<String, dynamic>>? sessionHistory,
    List<DailyQuest>? dailyQuests,
    bool? isStreakActiveToday,
    bool? notificationsEnabled,
    int? reminderHour,
    int? reminderMinute,
    bool? isReading,
    int? totalLookups,
    List<DeferredNotification>? deferredNotifications,
  }) {
    return LibraryState(
      allBooks: allBooks ?? this.allBooks,
      filteredBooks: filteredBooks ?? this.filteredBooks,
      searchQuery: searchQuery ?? this.searchQuery,
      isLoading: isLoading ?? this.isLoading,
      selectedAuthor: selectedAuthor ?? this.selectedAuthor,
      selectedGenre: selectedGenre ?? this.selectedGenre,
      selectedFolder: selectedFolder ?? this.selectedFolder,
      statusFilter: statusFilter ?? this.statusFilter,
      onlyFavorites: onlyFavorites ?? this.onlyFavorites,
      selectedSeries: selectedSeries ?? this.selectedSeries,
      selectedTag: selectedTag ?? this.selectedTag,
      selectedFileType: selectedFileType ?? this.selectedFileType,
      sortBy: sortBy ?? this.sortBy,
      sortAscending: sortAscending ?? this.sortAscending,
      currentStreak: currentStreak ?? this.currentStreak,
      totalXP: totalXP ?? this.totalXP,
      level: level ?? this.level,
      lastCelebratedLevel: lastCelebratedLevel ?? this.lastCelebratedLevel,
      totalPagesRead: totalPagesRead ?? this.totalPagesRead,
      totalMinutesRead: totalMinutesRead ?? this.totalMinutesRead,
      weeklyPageGoal: weeklyPageGoal ?? this.weeklyPageGoal,
      weeklyMinuteGoal: weeklyMinuteGoal ?? this.weeklyMinuteGoal,
      weeklyXPGoal: weeklyXPGoal ?? this.weeklyXPGoal,
      weeklyGoalType: weeklyGoalType ?? this.weeklyGoalType,
      dailyPages: dailyPages ?? this.dailyPages,
      dailyMinutes: dailyMinutes ?? this.dailyMinutes,
      dailyXP: dailyXP ?? this.dailyXP,
      unlockedAchievements: unlockedAchievements ?? this.unlockedAchievements,
      sessionHistory: sessionHistory ?? this.sessionHistory,
      dailyQuests: dailyQuests ?? this.dailyQuests,
      isStreakActiveToday: isStreakActiveToday ?? this.isStreakActiveToday,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      reminderHour: reminderHour ?? this.reminderHour,
      reminderMinute: reminderMinute ?? this.reminderMinute,
      isReading: isReading ?? this.isReading,
      totalLookups: totalLookups ?? this.totalLookups,
      deferredNotifications: deferredNotifications ?? this.deferredNotifications,
    );
  }
}

final libraryProvider = StateNotifierProvider<LibraryNotifier, LibraryState>((
  ref,
) {
  return LibraryNotifier(ref);
});

class LibraryNotifier extends StateNotifier<LibraryState> {
  final Ref _ref;
  final DatabaseService _dbService = DatabaseService();
  final BookService _bookService = BookService();

  LibraryNotifier(this._ref)
    : super(
        LibraryState(
          allBooks: [],
          filteredBooks: [],
          searchQuery: '',
          isLoading: true,
          selectedAuthor: 'All',
          selectedGenre: 'All',
          selectedFolder: 'All',
          statusFilter: BookStatusFilter.all,
          onlyFavorites: false,
          selectedSeries: 'All',
          selectedTag: 'All',
          selectedFileType: 'All',
          sortBy: BookSortBy.recent,
          sortAscending: false,
        ),
      ) {
    _init();
  }

  void setReadingActive(bool active) {
    bool wasReading = state.isReading;
    state = state.copyWith(isReading: active);

    // If we just stopped reading, process deferred notifications
    if (wasReading && !active && state.deferredNotifications.isNotEmpty) {
      _processDeferredNotifications();
    }
  }

  void _processDeferredNotifications() async {
    final notifications = List<DeferredNotification>.from(state.deferredNotifications);
    state = state.copyWith(deferredNotifications: []);

    for (var i = 0; i < notifications.length; i++) {
      // Show with a slight stagger if there are multiple
      await Future.delayed(Duration(milliseconds: i * 1500));
      _deliver(notifications[i]);
    }
  }

  Future<void> _init() async {
    try {
      await _loadGoal();
      try {
        await _dbService.followMovedAppFolder();
      } catch (e) {
        debugPrint('Error updating paths after the app folder moved: $e');
      }
      try {
        await _dbService.migrateCachedFilePaths();
      } catch (e) {
        debugPrint('Error moving books out of the cache dir: $e');
      }
      await loadBooks();
      await _loadQuests();
      unawaited(_fillMissingCovers());

      if (state.notificationsEnabled) {
        await _syncReminders();
      }
    } catch (e) {
      debugPrint('Error during LibraryNotifier init: $e');
      // Ensure loading is stopped even on init error
      state = state.copyWith(isLoading: false);
    }
  }

  /// Books added before Yomu read EPUB 3 covers and drew PDF covers came in
  /// without one. Looks for theirs in the background after startup. Books
  /// that turn out to have no cover are remembered and not opened again;
  /// any other coverless book (its file was missing, or its new cover was
  /// lost to a race) is tried again on the next launch.
  Future<void> _fillMissingCovers() async {
    const noCoverKey = 'booksWithoutCover';
    // Let startup settle first: a book reopened at launch saves progress.
    await Future<void>.delayed(const Duration(seconds: 3));
    try {
      final prefs = await SharedPreferences.getInstance();
      final noCover = (prefs.getStringList(noCoverKey) ?? const []).toSet();
      final coverless = state.allBooks
          .where((b) =>
              b.id != null &&
              b.coverPath.isEmpty &&
              !noCover.contains('${b.id}'))
          .toList();
      for (final book in coverless) {
        if (!await io.File(book.filePath).exists()) continue;
        final coverPath = await _bookService.coverFor(book.filePath);
        if (coverPath == null) {
          noCover.add('${book.id}');
          await prefs.setStringList(noCoverKey, noCover.toList());
          continue;
        }
        // The book may have changed while its cover was drawn.
        final current = state.allBooks.firstWhereOrNull((b) => b.id == book.id);
        if (current == null || current.coverPath.isNotEmpty) {
          await _deleteQuietly(coverPath);
          continue;
        }
        // Only the cover column: writing the whole row from this copy of the
        // book could undo progress saved meanwhile, and the other way round.
        final db = await _dbService.database;
        await db.update(
          'books',
          {'coverPath': coverPath},
          where: 'id = ?',
          whereArgs: [book.id],
        );
        _updateStateAndSync(current.copyWith(coverPath: coverPath));
      }
    } catch (e) {
      debugPrint('Error filling in missing covers: $e');
    }
  }

  Future<void> _deleteQuietly(String path) async {
    if (path.isEmpty || path.startsWith('http')) return;
    try {
      await io.File(path).delete();
    } catch (_) {}
  }

  Future<void> _loadGoal() async {
    final prefs = await SharedPreferences.getInstance();
    final pageGoal = prefs.getDouble('weeklyPageGoal');
    final minuteGoal = prefs.getDouble('weeklyMinuteGoal') ?? 0.0;
    final xpGoal = prefs.getDouble('weeklyXPGoal') ?? 0.0;

    final notificationsEnabled = prefs.getBool('notificationsEnabled') ?? true;
    final reminderHour = prefs.getInt('reminderHour') ?? 20;
    final reminderMinute = prefs.getInt('reminderMinute') ?? 0;

    // Migration
    double finalPageGoal = pageGoal ?? 100.0;
    String finalType = prefs.getString('weeklyGoalType') ?? 'pages';

    if (pageGoal == null) {
      // Check for old value
      final oldVal = prefs.getDouble('weeklyGoalValue');
      if (oldVal != null) {
        if (finalType == 'pages') {
          finalPageGoal = oldVal;
        }
        // If it was minutes, we migrate that too if minuteGoal is still 0
        if (finalType == 'minutes' && minuteGoal == 0) {
          // Temporarily set it, though we now have dedicated fields
          await prefs.setDouble('weeklyMinuteGoal', oldVal);
        }
      }
    }

    final celebrated = prefs.getInt('lastCelebratedLevel') ?? 1;
    state = state.copyWith(
      weeklyPageGoal: finalPageGoal,
      weeklyMinuteGoal: minuteGoal,
      weeklyXPGoal: xpGoal,
      weeklyGoalType: finalType,
      lastCelebratedLevel: celebrated,
      notificationsEnabled: notificationsEnabled,
      reminderHour: reminderHour,
      reminderMinute: reminderMinute,
      totalLookups: prefs.getInt('totalLookups') ?? 0,
    );
  }

  Future<void> updateNotificationSettings({
    bool? enabled,
    int? hour,
    int? minute,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (enabled != null) {
      await prefs.setBool('notificationsEnabled', enabled);
    }
    if (hour != null) {
      await prefs.setInt('reminderHour', hour);
    }
    if (minute != null) {
      await prefs.setInt('reminderMinute', minute);
    }

    state = state.copyWith(
      notificationsEnabled: enabled ?? state.notificationsEnabled,
      reminderHour: hour ?? state.reminderHour,
      reminderMinute: minute ?? state.reminderMinute,
    );

    await _syncReminders();
  }

  /// Schedules or cancels the daily and weekend reminders to match the
  /// current settings. Failures are logged rather than thrown, so a
  /// scheduling problem can't break startup or the settings toggle.
  Future<void> _syncReminders() async {
    final notifications = NotificationService();
    try {
      if (state.notificationsEnabled) {
        await notifications.scheduleDailyReminder(
          id: 999,
          title: 'Time to read!',
          body: 'Keep your streak alive and dive back into your books.',
          hour: state.reminderHour,
          minute: state.reminderMinute,
        );
        await notifications.scheduleWeekendBoostNotifications();
      } else {
        await notifications.cancel(id: 999);
        await notifications.cancel(id: 1000);
        await notifications.cancel(id: 1001);
      }
    } catch (e) {
      debugPrint('Failed to update reading reminders: $e');
    }
  }

  Future<void> markLevelCelebrated(int level) async {
    state = state.copyWith(lastCelebratedLevel: level);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('lastCelebratedLevel', level);
  }

  Future<void> loadBooks() async {
    state = state.copyWith(isLoading: true);
    try {
      final books = await _dbService.getBooks();
      final sessions = await _dbService.getReadingSessions();
      final questXp = await _dbService.getTotalQuestXP();
      final lookupCount = await _dbService.getDictionaryLookupCount();

      final streak = _calculateStreak(sessions);
      final activity = _calculateDetailedActivity(sessions, books);
      final stats = _calculateStats(sessions, books, questXp, lookupCount);
      final visibleBooks = books.where((b) => !b.isDeleted).toList();

      state = state.copyWith(
        allBooks: visibleBooks,
        filteredBooks: _applyFilters(visibleBooks, state),
        isLoading: false,
        currentStreak: streak,
        isStreakActiveToday: _isStreakActiveToday(sessions),
        dailyPages: activity.pages,
        dailyMinutes: activity.minutes,
        dailyXP: activity.xp,
        totalXP: stats.xp,
        level: stats.level,
        totalPagesRead: stats.totalPages,
        totalMinutesRead: stats.totalMinutes,
        unlockedAchievements: stats.achievements,
        sessionHistory: sessions,
        totalLookups: lookupCount,
      );

      await _loadQuests();
    } catch (e) {
      debugPrint('Error loading books: $e');
      state = state.copyWith(isLoading: false);
    }
  }

  bool _isStreakActiveToday(List<Map<String, dynamic>> sessions) {
    if (sessions.isEmpty) return false;
    final today = DateTime.now().toIso8601String().split('T')[0];
    return sessions.any((s) => s['date'] == today);
  }

  Future<void> _loadQuests() async {
    final today = DateTime.now().toIso8601String().split('T')[0];
    final questMaps = await _dbService.getQuestsForDate(today);

    if (questMaps.isEmpty) {
      final newQuests = _generateDailyQuests(today);
      for (var q in newQuests) {
        await _dbService.insertQuest(q.toMap());
      }
      state = state.copyWith(dailyQuests: newQuests);
    } else {
      state = state.copyWith(
        dailyQuests: questMaps.map((m) => DailyQuest.fromMap(m)).toList(),
      );
    }
  }

  List<DailyQuest> _generateDailyQuests(String dateStr) {
    final date = DateTime.parse(dateStr);
    final isWeekend =
        date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
    final multiplier = isWeekend ? 2 : 1;

    return [
      DailyQuest(
        id: 'pages_$dateStr',
        title: 'Daily Reader',
        description: 'Read 5 pages today.',
        type: QuestType.pages,
        targetValue: 5,
        xpReward: 100 * multiplier,
        date: date,
      ),
      DailyQuest(
        id: 'minutes_$dateStr',
        title: 'Deep Focus',
        description: 'Read for 15 minutes.',
        type: QuestType.minutes,
        targetValue: 15,
        xpReward: 150 * multiplier,
        date: date,
      ),
      DailyQuest(
        id: 'early_$dateStr',
        title: 'Early Bird',
        description: 'Read before 9:00 AM.',
        type: QuestType.earlyBird,
        targetValue: 1,
        xpReward: 200 * multiplier,
        date: date,
      ),
    ];
  }

  _UserStats _calculateStats(
    List<Map<String, dynamic>> sessions,
    List<Book> books,
    int questXp,
    int lookupCount,
  ) {
    int totalPages = 0;
    int totalMinutes = 0;
    for (var s in sessions) {
      totalPages += (s['pagesRead'] as int? ?? 0);
      totalMinutes += (s['durationMinutes'] as int? ?? 0);
    }

    final finishedBooks = books.where((b) => b.progress >= 0.99).length;
    final streak = _calculateStreak(sessions);

    // XP calculation:
    // PDF: 10 per page, 5 per minute
    // EPUB: 40 per chapter (since epubs "pages" are chapters), 5 per minute
    int xp = 0;
    for (var s in sessions) {
      final p = (s['pagesRead'] as int? ?? 0);
      final m = (s['durationMinutes'] as int? ?? 0);

      // Boost calculation
      double multiplier = 1.0;
      final sessionTimestamp = s['timestamp'] != null
          ? DateTime.tryParse(s['timestamp']) ?? DateTime.parse(s['date'])
          : DateTime.parse(s['date']);

      // Early Bird: 6 AM - 9 AM (1.5x)
      if (sessionTimestamp.hour >= 6 && sessionTimestamp.hour < 9) {
        multiplier = 1.5;
      }
      // Night Owl: 10 PM - 1 AM (1.5x)
      else if (sessionTimestamp.hour >= 22 || sessionTimestamp.hour < 1) {
        multiplier = 1.5;
      }

      // Weekend Warrior: 2x XP on Sat/Sun (Overrides time boosts)
      if (sessionTimestamp.weekday == DateTime.saturday ||
          sessionTimestamp.weekday == DateTime.sunday) {
        multiplier = 2.0;
      }

      // Base XP: 10 per page + 5 per minute
      // (EPUBs are normalized to 10 "pages" per chapter in updateBookProgress)
      xp += ((p * 10 + m * 5) * multiplier).round();
    }

    // Add Quest XP from historical database
    xp += questXp;

    // Level calculation: 1 level per 1000 XP
    int level = (xp ~/ 1000) + 1;
    if (level > 99) level = 99;

    // Achievements check
    // Achievements check
    final achievements = <String>{};
    if (finishedBooks >= 1) achievements.add('the_first_page');
    if (streak >= 3) achievements.add('habit_builder');
    if (streak >= 7) achievements.add('seven_day_streak');
    if (streak >= 30) achievements.add('unstoppable');
    if (totalPages >= 1000) achievements.add('bookworm');
    if (totalPages >= 5000) achievements.add('scholar');
    if (finishedBooks >= 10) achievements.add('yomibito');
    if (finishedBooks >= 50) achievements.add('sensei');
    if (books.where((b) => !b.isDeleted).length >= 10) {
      achievements.add('bibliophile');
    }
    if (books.where((b) => !b.isDeleted).length >= 100) {
      achievements.add('collector');
    }

    // Time & Session based achievements
    final readOnSat = sessions.any((s) {
      final ts = s['timestamp'] != null
          ? DateTime.tryParse(s['timestamp']) ?? DateTime.parse(s['date'])
          : DateTime.parse(s['date']);
      return ts.weekday == DateTime.saturday;
    });
    final readOnSun = sessions.any((s) {
      final ts = s['timestamp'] != null
          ? DateTime.tryParse(s['timestamp']) ?? DateTime.parse(s['date'])
          : DateTime.parse(s['date']);
      return ts.weekday == DateTime.sunday;
    });
    if (readOnSat && readOnSun) achievements.add('weekend_warrior');

    for (var s in sessions) {
      final pages = (s['pagesRead'] as int? ?? 0);
      final minutes = (s['durationMinutes'] as int? ?? 0);
      final ts = s['timestamp'] != null
          ? DateTime.tryParse(s['timestamp']) ?? DateTime.parse(s['date'])
          : DateTime.parse(s['date']);

      if (pages >= 100) achievements.add('century_club');
      if (minutes >= 120) achievements.add('marathoner');
      if (ts.hour >= 6 && ts.hour < 9) achievements.add('early_bird');
      if (ts.hour >= 22 || ts.hour < 1) achievements.add('night_owl');
    }

    if (lookupCount >= 1) achievements.add('the_translator');
    if (lookupCount >= 20) achievements.add('vocabulary_builder');
    if (lookupCount >= 100) achievements.add('polyglot');

    return _UserStats(
      xp: xp,
      level: level,
      totalPages: totalPages,
      totalMinutes: totalMinutes,
      achievements: achievements,
    );
  }

  int _calculateStreak(List<Map<String, dynamic>> sessions) {
    if (sessions.isEmpty) return 0;

    final readDates = sessions
        .map((s) => s['date'] as String)
        .toSet()
        .map((d) => DateTime.parse(d))
        .toList();

    if (readDates.isEmpty) return 0;

    readDates.sort((a, b) => b.compareTo(a)); // Newest first

    final today = DateTime.now();
    final todayNormalized = DateTime(today.year, today.month, today.day);
    final yesterdayNormalized = todayNormalized.subtract(
      const Duration(days: 1),
    );

    if (!readDates.contains(todayNormalized) &&
        !readDates.contains(yesterdayNormalized)) {
      return 0;
    }

    int streak = 0;
    DateTime currentCheck = readDates.contains(todayNormalized)
        ? todayNormalized
        : yesterdayNormalized;

    while (readDates.contains(currentCheck)) {
      streak++;
      currentCheck = currentCheck.subtract(const Duration(days: 1));
    }

    return streak;
  }

  _DetailedActivityData _calculateDetailedActivity(
    List<Map<String, dynamic>> sessions,
    List<Book> books,
  ) {
    final pages = <String, int>{};
    final minutes = <String, int>{};
    final xpMap = <String, int>{};

    for (var session in sessions) {
      final date = session['date'] as String;
      final bookId = session['bookId'] as int?;
      final book = books.firstWhere(
        (b) => b.id == bookId,
        orElse: () => books.isNotEmpty
            ? books[0]
            : Book(
                title: 'Unknown',
                author: 'Unknown',
                coverPath: '',
                filePath: '',
                addedAt: DateTime.now(),
              ),
      );
      final isEpub = book.filePath.toLowerCase().endsWith('.epub');

      final p = (session['pagesRead'] as int? ?? 0);
      final m = (session['durationMinutes'] as int? ?? 0);

      final xp = isEpub ? (p * 40) + (m * 5) : (p * 10) + (m * 5);

      pages[date] = (pages[date] ?? 0) + p;
      minutes[date] = (minutes[date] ?? 0) + m;
      xpMap[date] = (xpMap[date] ?? 0) + xp;
    }

    return _DetailedActivityData(pages: pages, minutes: minutes, xp: xpMap);
  }

  // Helper getters for backward compat on graph if needed
  Map<String, int> get dailyReadingValues {
    if (state.weeklyGoalType == 'pages') return state.dailyPages;
    if (state.weeklyGoalType == 'minutes') return state.dailyMinutes;
    return state.dailyXP;
  }

  void setSearchQuery(String query) {
    final newState = state.copyWith(searchQuery: query);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setSortBy(BookSortBy sortBy) {
    final newState = state.copyWith(sortBy: sortBy);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void toggleSortOrder() {
    final newState = state.copyWith(sortAscending: !state.sortAscending);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setStatusFilter(BookStatusFilter filter) {
    // Toggle: if clicking already selected tab, clear it
    final targetFilter = state.statusFilter == filter
        ? BookStatusFilter.all
        : filter;
    final newState = state.copyWith(statusFilter: targetFilter);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void toggleFavoriteOnly() {
    final newState = state.copyWith(onlyFavorites: !state.onlyFavorites);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setAuthorFilter(String author) {
    // Toggle: if clicking already selected author, set to 'All'
    final targetAuthor = state.selectedAuthor == author ? 'All' : author;
    final newState = state.copyWith(selectedAuthor: targetAuthor);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setGenreFilter(String genre) {
    // Toggle: if clicking already selected genre, set to 'All'
    final targetGenre = state.selectedGenre == genre ? 'All' : genre;
    final newState = state.copyWith(selectedGenre: targetGenre);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setFolderFilter(String folder) {
    final newState = state.copyWith(selectedFolder: folder);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setSeriesFilter(String series) {
    final newState = state.copyWith(selectedSeries: series);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setFileTypeFilter(String fileType) {
    final newState = state.copyWith(selectedFileType: fileType);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  void setTagFilter(String tag) {
    final newState = state.copyWith(selectedTag: tag);
    state = newState.copyWith(
      filteredBooks: _applyFilters(state.allBooks, newState),
    );
  }

  List<Book> _applyFilters(List<Book> books, LibraryState currentState) {
    List<Book> filtered = List.from(books);

    // 1. Search filter
    if (currentState.searchQuery.isNotEmpty) {
      final query = currentState.searchQuery.toLowerCase();
      filtered = filtered
          .where(
            (b) =>
                b.title.toLowerCase().contains(query) ||
                b.author.toLowerCase().contains(query),
          )
          .toList();
    }

    // 2. Author filter
    if (currentState.selectedAuthor != 'All') {
      filtered = filtered
          .where((b) => b.author == currentState.selectedAuthor)
          .toList();
    }

    // 2.1 Genre filter
    if (currentState.selectedGenre != 'All') {
      filtered = filtered
          .where((b) => b.genre == currentState.selectedGenre)
          .toList();
    }

    // 3. Status filter
    if (currentState.statusFilter != BookStatusFilter.all) {
      filtered = filtered.where((b) {
        switch (currentState.statusFilter) {
          case BookStatusFilter.unread:
            return b.progress == 0;
          case BookStatusFilter.reading:
            return b.progress > 0 && b.progress < 0.95;
          case BookStatusFilter.finished:
            return b.progress >= 0.95;
          default:
            return true;
        }
      }).toList();
    }

    // 4. Favorites filter
    if (currentState.onlyFavorites) {
      filtered = filtered.where((b) => b.isFavorite).toList();
    }

    // 5. Folder filter
    if (currentState.selectedFolder != 'All') {
      filtered = filtered
          .where((b) => b.folderPath == currentState.selectedFolder)
          .toList();
    }

    // 6. Series filter
    if (currentState.selectedSeries != 'All') {
      filtered = filtered
          .where((b) => b.series == currentState.selectedSeries)
          .toList();
    }

    // 7. Tags filter
    if (currentState.selectedTag != 'All') {
      filtered = filtered
          .where(
            (b) =>
                b.tags != null &&
                b.tags!
                    .split(',')
                    .map((e) => e.trim())
                    .contains(currentState.selectedTag),
          )
          .toList();
    }

    // 7.5 FileType filter
    if (currentState.selectedFileType != 'All') {
      filtered = filtered.where((b) {
        if (currentState.selectedFileType == 'EPUB') {
          return b.filePath.toLowerCase().endsWith('.epub');
        } else if (currentState.selectedFileType == 'PDF') {
          return b.filePath.toLowerCase().endsWith('.pdf');
        }
        return true;
      }).toList();
    }

    // 8. Sorting
    filtered.sort((a, b) {
      int cmp;
      switch (currentState.sortBy) {
        case BookSortBy.title:
          cmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
          break;
        case BookSortBy.author:
          cmp = a.author.toLowerCase().compareTo(b.author.toLowerCase());
          break;
        case BookSortBy.recent:
          cmp = a.addedAt.compareTo(b.addedAt);
          break;
      }
      return currentState.sortAscending ? cmp : -cmp;
    });

    return filtered;
  }

  /// Adds the books at [paths] to the library. Paths of files that could not
  /// be read as a book are added to [unreadable].
  Future<List<Book>> importFiles(
    List<String> paths, {
    List<String>? unreadable,
  }) async {
    state = state.copyWith(isLoading: true);
    final List<Book> result = [];
    final existing = await _dbService.getBooks();

    for (var path in paths) {
      try {
        if (!await _importFile(path, existing, result)) {
          unreadable?.add(path);
        }
      } finally {
        // Once stored, file_picker's cache copy is no longer needed.
        if (!existing.any((b) => b.filePath == path)) {
          await FileStorageService.deleteCachedCopy(path);
        }
      }
    }
    await loadBooks();
    return result;
  }

  /// Adds the book at [path] to the library, or restores or relinks the
  /// entry it duplicates, and adds it to [result]. New entries are added to
  /// [existing] so a book picked twice in one go is only added once.
  ///
  /// Returns false when the file could not be read as a book.
  Future<bool> _importFile(
    String path,
    List<Book> existing,
    List<Book> result,
  ) async {
    final file = io.File(path);
    final book = await _bookService.processFile(file);
    if (book != null) {
      final duplicate = existing.firstWhereOrNull(
        (b) =>
            b.filePath == book.filePath ||
            (book.contentHash != null && b.contentHash == book.contentHash),
      );

      if (duplicate == null) {
        final stored = await LibraryFiles.keep(path);
        final bookToInsert = book.copyWith(
          filePath: stored,
          folderPath: p.dirname(stored),
        );
        final id = await _dbService.insertBook(bookToInsert);
        final inserted = bookToInsert.copyWith(id: id);
        existing.add(inserted);
        await _attachPendingAnnotations(inserted);
        result.add(inserted);
      } else if (duplicate.isDeleted) {
        debugPrint('Restoring soft-deleted book: ${duplicate.title}');
        final stored = await LibraryFiles.keep(path);
        final takeCover = duplicate.coverPath.isEmpty;
        if (!takeCover) await _deleteQuietly(book.coverPath);
        final bookToUpdate = duplicate.copyWith(
          isDeleted: false,
          folderPath: p.dirname(stored),
          filePath: stored, // Path might have changed
          coverPath: takeCover ? book.coverPath : null,
        );
        await _dbService.updateBook(bookToUpdate);
        await _dbService.restoreBook(duplicate.id!);
        await _attachPendingAnnotations(bookToUpdate);
        result.add(bookToUpdate);
      } else if (await LibraryFiles.needsRelink(duplicate.filePath)) {
        await _deleteQuietly(book.coverPath);
        // The same book again, and the entry's file can't be kept: point
        // the existing entry (progress, highlights, notes) at this copy.
        final stored = await LibraryFiles.keep(path);
        final relinked = duplicate.copyWith(
          filePath: stored,
          folderPath: p.dirname(stored),
        );
        await _dbService.updateBook(relinked);
        result.add(relinked);
      } else {
        debugPrint('Duplicate book found, skipping: ${book.title}');
        await _deleteQuietly(book.coverPath);
        result.add(duplicate);
      }
    }
    return book != null;
  }

  /// Imports a `.yomu` package: the shared book (unless the exact same book
  /// is already in the library) plus its annotations and voice notes.
  Future<SharedImportResult> importAnnotatedPackage(String path) async {
    final result = await AnnotationShareService().importPackage(
      path,
      addBookToLibrary: (bookPath) async =>
          (await importFiles([bookPath])).firstOrNull,
    );
    await loadBooks();
    return result;
  }

  /// Imports files picked in the app or opened with Yomu: books, and books
  /// shared with annotations. Anything else is skipped and counted.
  Future<IncomingImportSummary> importIncoming(List<String> paths) async {
    final sorted = await IncomingFiles.sort(paths);
    final packages = <SharedImportResult>[];
    final failures = <String>[];
    for (final path in sorted.packages) {
      try {
        packages.add(await importAnnotatedPackage(path));
      } catch (e) {
        debugPrint('Failed to import annotated book: $e');
        failures.add(
          e is FormatException ? e.message : 'Could not open the shared book.',
        );
      } finally {
        // Notes waiting for their book keep a copy of their own, so a cache
        // copy (from "Open in Yomu" on an iPhone, or a picker or share sheet
        // on Android) isn't needed any more.
        await FileStorageService.deleteCachedCopy(path);
      }
    }
    final unreadable = <String>[];
    final books = sorted.books.isEmpty
        ? <Book>[]
        : await importFiles(sorted.books, unreadable: unreadable);
    return IncomingImportSummary(
      books: books,
      packages: packages,
      failures: failures,
      unreadable: [for (final path in unreadable) p.basename(path)],
      skipped: sorted.unsupported.length,
    );
  }

  /// Attaches annotations someone shared before this exact book was added.
  Future<void> _attachPendingAnnotations(Book book) async {
    try {
      final applied = await AnnotationShareService().applyPendingFor(book);
      for (final r in applied) {
        debugPrint(
          'Attached ${r.added} shared annotations to ${book.title} '
          'from ${r.manifest.sharedBy}',
        );
      }
    } catch (e) {
      debugPrint('Failed to attach pending annotations: $e');
    }
  }

  Future<void> updateBookProgress(
    int bookId,
    double progress, {
    int? pagesRead,
    int? durationMinutes,
    int? currentPage,
    int? totalPages,
    String? lastPosition,
    bool estimateReadingTime = true,
  }) async {
    final book = state.allBooks.firstWhereOrNull((b) => b.id == bookId);
    if (book == null) return;
    final oldProgress = book.progress;

    // Calculate estimated reading time if we have total pages
    int estimatedMinutes = 0;
    if (totalPages != null && currentPage != null && totalPages > 0) {
      final pagesRemaining = totalPages - currentPage;
      if (pagesRemaining > 0) {
        final readingSpeed = await _getReadingSpeed();
        estimatedMinutes = (pagesRemaining / readingSpeed).ceil();
      }
    }

    final updatedBook = book.copyWith(
      progress: progress,
      lastReadAt: DateTime.now(),
      currentPage: currentPage ?? book.currentPage,
      totalPages: totalPages ?? book.totalPages,
      estimatedReadingMinutes: estimatedMinutes > 0
          ? estimatedMinutes
          : book.estimatedReadingMinutes,
      lastPosition: lastPosition ?? book.lastPosition,
    );
    await _dbService.updateBook(updatedBook);

    // Record session
    int finalPages = pagesRead ?? 0;
    int finalMinutes = durationMinutes ?? 0;

    // 1. Estimate Pages if null, based on progress
    // We only want to track pages read if progress moved and pagesRead wasn't provided.
    if (finalPages == 0 &&
        pagesRead == null &&
        durationMinutes != null &&
        durationMinutes > 0 &&
        progress > oldProgress + 0.001) {
      final effectiveTotalPages = book.totalPages > 0 ? book.totalPages : 300;
      finalPages = ((progress - oldProgress) * effectiveTotalPages)
          .round()
          .clamp(1, 100);
    }

    // 2. Estimate Minutes ONLY if allowed and not provided
    if (estimateReadingTime && finalMinutes == 0 && finalPages > 0) {
      finalMinutes = (finalPages * 1.2).ceil().clamp(1, 60);
    }

    if (finalPages > 0 || finalMinutes > 0) {
      await _dbService.insertReadingSession(bookId, finalPages, finalMinutes);
    }

    _updateStateAndSync(updatedBook);

    // Refresh stats
    final sessions = await _dbService.getReadingSessions();
    final questXp = await _dbService.getTotalQuestXP();
    final lookupCount = await _dbService.getDictionaryLookupCount();
    
    final activity = _calculateDetailedActivity(sessions, state.allBooks);
    final stats = _calculateStats(
      sessions,
      state.allBooks,
      questXp,
      lookupCount,
    );

    // Check for new achievements
    final newAchievements = stats.achievements.difference(
      state.unlockedAchievements,
    );
    for (var achievement in newAchievements) {
      final title = _getAchievementTitle(achievement);
      _celebrate(
        kind: CelebrationKind.achievement,
        key: 'achievement:$achievement',
        id: achievement.hashCode,
        title: 'Achievement unlocked',
        body: 'You earned "$title".',
      );
    }

    state = state.copyWith(
      currentStreak: _calculateStreak(sessions),
      dailyPages: activity.pages,
      dailyMinutes: activity.minutes,
      dailyXP: activity.xp,
      totalXP: stats.xp,
      level: stats.level,
      totalPagesRead: stats.totalPages,
      totalMinutesRead: stats.totalMinutes,
      unlockedAchievements: stats.achievements,
      sessionHistory: sessions,
      isStreakActiveToday: _isStreakActiveToday(sessions),
      totalLookups: lookupCount,
    );

    await _updateQuests(finalPages, finalMinutes);
  }

  String _getAchievementTitle(String key) {
    switch (key) {
      case 'the_first_page':
        return 'The First Page';
      case 'habit_builder':
        return 'Habit Builder';
      case 'seven_day_streak':
        return '7-Day Streak';
      case 'unstoppable':
        return 'Unstoppable';
      case 'bookworm':
        return 'Bookworm';
      case 'scholar':
        return 'Scholar';
      case 'yomibito':
        return 'Yomibito';
      case 'sensei':
        return 'Sensei';
      case 'century_club':
        return 'Century Club';
      case 'marathoner':
        return 'Marathoner';
      case 'early_bird':
        return 'Early Bird';
      case 'night_owl':
        return 'Night Owl';
      case 'bibliophile':
        return 'Bibliophile';
      case 'collector':
        return 'Collector';
      case 'weekend_warrior':
        return 'Weekend Warrior';
      case 'the_translator':
        return 'Word Seeker';
      case 'vocabulary_builder':
        return 'Vocab Builder';
      case 'polyglot':
        return 'Lexicoguru';
      default:
        return 'New Achievement';
    }
  }

  Future<void> _updateQuests(int pagesRead, int minutesRead) async {
    if (pagesRead <= 0 && minutesRead <= 0) return;

    final now = DateTime.now();
    final updatedQuests = <DailyQuest>[];
    bool changed = false;

    for (var quest in state.dailyQuests) {
      if (quest.isCompleted) {
        updatedQuests.add(quest);
        continue;
      }

      int newVal = quest.currentValue;
      bool newlyCompleted = false;

      switch (quest.type) {
        case QuestType.pages:
          newVal += pagesRead;
          break;
        case QuestType.minutes:
          newVal += minutesRead;
          break;
        case QuestType.earlyBird:
          if (now.hour < 9) {
            newVal = 1;
          }
          break;
        case QuestType.nightOwl:
          if (now.hour >= 22 || now.hour < 1) {
            newVal = 1;
          }
          break;
        case QuestType.bookFinished:
          break;
        case QuestType.dictionaryLookup:
          newVal += 1;
          break;
      }

      if (newVal >= quest.targetValue) {
        newVal = quest.targetValue;
        newlyCompleted = true;
      }

      if (newVal != quest.currentValue || newlyCompleted) {
        final updated = quest.copyWith(
          currentValue: newVal,
          isCompleted: newlyCompleted,
        );
        updatedQuests.add(updated);
        await _dbService.updateQuestProgress(
          updated.id,
          updated.currentValue,
          updated.isCompleted,
        );
        changed = true;
      } else {
        updatedQuests.add(quest);
      }
    }

    if (changed) {
      final oldQuests = state.dailyQuests;
      state = state.copyWith(dailyQuests: updatedQuests);

      // Notify for newly completed quests
      for (var q in updatedQuests) {
        final wasCompleted = oldQuests.any(
          (oq) => oq.id == q.id && oq.isCompleted,
        );
        if (q.isCompleted && !wasCompleted) {
          _celebrate(
            kind: CelebrationKind.quest,
            key: 'quest:${q.id}',
            id: q.id.hashCode,
            title: 'Quest complete',
            body: '${q.title} · +${q.xpReward} XP',
          );
        }
      }

      final sessions = await _dbService.getReadingSessions();
      final questXp = await _dbService.getTotalQuestXP();
      final lookupCount = await _dbService.getDictionaryLookupCount();
      final stats = _calculateStats(
        sessions,
        state.allBooks,
        questXp,
        lookupCount,
      );

      // Check for level up notification
      if (stats.level > state.level) {
        final newRank = YomuConstants.getRankForLevel(
          stats.level,
          stats.achievements.length,
        );
        final oldRank = YomuConstants.getRankForLevel(
          state.level,
          state.unlockedAchievements.length,
        );

        if (newRank.name != oldRank.name) {
          _celebrate(
            kind: CelebrationKind.rank,
            key: 'rank:${newRank.name}',
            id: 1001,
            title: 'New rank',
            body: 'You are now ${newRank.name}.',
          );
        } else {
          _celebrate(
            kind: CelebrationKind.level,
            key: 'level:${stats.level}',
            id: 1002,
            title: 'Level up',
            body: 'You reached level ${stats.level}.',
          );
        }
      }

      state = state.copyWith(totalXP: stats.xp, level: stats.level);
    }
  }

  /// Calculate user's average reading speed in pages per minute
  Future<double> _getReadingSpeed() async {
    final sessions = await _dbService.getReadingSessions();

    if (sessions.isEmpty) {
      return 1.0; // Default: 1 page per minute
    }

    int totalPages = 0;
    int totalMinutes = 0;

    for (var session in sessions) {
      totalPages += (session['pagesRead'] as int? ?? 0);
      totalMinutes += (session['durationMinutes'] as int? ?? 0);
    }

    if (totalMinutes == 0) {
      return 1.0;
    }

    return (totalPages / totalMinutes).clamp(0.1, 100.0);
  }


  Future<void> markBookAsOpened(Book book) async {
    if (book.lastReadAt == null) {
      final updatedBook = book.copyWith(lastReadAt: DateTime.now());
      await _dbService.updateBook(updatedBook);

      // Update local state to remove "NEW" tag instantly
      state = state.copyWith(
        allBooks: state.allBooks
            .map((b) => b.id == updatedBook.id ? updatedBook : b)
            .toList(),
        filteredBooks: state.filteredBooks
            .map((b) => b.id == updatedBook.id ? updatedBook : b)
            .toList(),
      );
    }
  }

  Future<void> updateWeeklyGoals({
    double? pages,
    double? minutes,
    double? xp,
    String? activeType,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    final newPages = pages ?? state.weeklyPageGoal;
    final newMinutes = minutes ?? state.weeklyMinuteGoal;
    final newXP = xp ?? state.weeklyXPGoal;
    final newType = activeType ?? state.weeklyGoalType;

    if (pages != null) await prefs.setDouble('weeklyPageGoal', pages);
    if (minutes != null) await prefs.setDouble('weeklyMinuteGoal', minutes);
    if (xp != null) await prefs.setDouble('weeklyXPGoal', xp);
    if (activeType != null) await prefs.setString('weeklyGoalType', activeType);

    state = state.copyWith(
      weeklyPageGoal: newPages,
      weeklyMinuteGoal: newMinutes,
      weeklyXPGoal: newXP,
      weeklyGoalType: newType,
    );

    // Re-calculate activity data
    final sessions = await _dbService.getReadingSessions();
    final activity = _calculateDetailedActivity(sessions, state.allBooks);

    state = state.copyWith(
      dailyPages: activity.pages,
      dailyMinutes: activity.minutes,
      dailyXP: activity.xp,
    );
  }

  Future<void> deleteBook(int id, {bool deleteHistory = false}) async {
    if (deleteHistory) {
      await _dbService.hardDeleteBook(id);
    } else {
      await _dbService.softDeleteBook(id);
    }
    await loadBooks();
  }

  Future<void> toggleBookFavorite(Book book) async {
    final updatedBook = book.copyWith(isFavorite: !book.isFavorite);
    await _dbService.updateBook(updatedBook);
    await loadBooks();
  }

  void clearFilters() {
    state = state.copyWith(
      searchQuery: '',
      selectedAuthor: 'All',
      selectedGenre: 'All',
      selectedFolder: 'All',
      statusFilter: BookStatusFilter.all,
      onlyFavorites: false,
      selectedSeries: 'All',
      selectedTag: 'All',
      selectedFileType: 'All',
      sortBy: BookSortBy.recent,
      sortAscending: false,
    );
    state = state.copyWith(filteredBooks: _applyFilters(state.allBooks, state));
  }

  Future<void> batchAddTag(List<int> bookIds, String newTag) async {
    final cleanTag = newTag.trim();
    if (cleanTag.isEmpty) return;

    for (int id in bookIds) {
      final book = state.allBooks.firstWhereOrNull((b) => b.id == id);
      if (book != null) {
        String updatedTags = book.tags ?? '';
        final currentTags = updatedTags
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();

        if (!currentTags.contains(cleanTag)) {
          currentTags.add(cleanTag);
          final finalTags = currentTags.join(', ');
          final updatedBook = book.copyWith(tags: finalTags);
          await _dbService.updateBook(updatedBook);
          _updateStateAndSync(updatedBook);
        }
      }
    }
  }

  Future<void> updateBook(Book updatedBook) async {
    await _dbService.updateBook(updatedBook);
    _updateStateAndSync(updatedBook);
  }

  Future<void> updateBookAudio(
    int bookId, {
    Object? audioPath = Book.sentinel,
    Object? audioLastPosition = Book.sentinel,
    Object? audioLastIndex = Book.sentinel,
    List<AudioTrack>? audioTracks,
  }) async {
    final book = state.allBooks.firstWhereOrNull((b) => b.id == bookId);
    if (book == null) return;

    final updatedBook = book.copyWith(
      audioTracks: audioTracks ?? book.audioTracks,
      audioPath: audioPath,
      audioLastPosition: audioLastPosition,
      audioLastIndex: audioLastIndex,
    );
    await updateBook(updatedBook);
  }

  // Bookmark specialized methods
  Future<void> addBookmark(Bookmark bookmark) async {
    await _dbService.insertBookmark(bookmark);
  }

  Future<List<Bookmark>> getBookmarks(int bookId) async {
    return await _dbService.getBookmarks(bookId);
  }

  Future<void> deleteBookmark(int bookmarkId) async {
    await _dbService.deleteBookmark(bookmarkId);
  }

  void _updateStateAndSync(Book updatedBook) {
    // Update state
    state = state.copyWith(
      allBooks: state.allBooks
          .map((b) => b.id == updatedBook.id ? updatedBook : b)
          .toList(),
      filteredBooks: state.filteredBooks
          .map((b) => b.id == updatedBook.id ? updatedBook : b)
          .toList(),
    );

    // Sync current reader
    final currentBook = _ref.read(currentlyReadingProvider);
    if (currentBook?.id == updatedBook.id) {
      _ref.read(currentlyReadingProvider.notifier).state = updatedBook;
    }
  }

  Future<void> recordDictionaryLookup(String word, int bookId) async {
    await _dbService.insertDictionaryLookup(word, bookId);
    final count = await _dbService.getDictionaryLookupCount();

    state = state.copyWith(totalLookups: count);

    // Update dictionary-related quests
    final updatedQuests = <DailyQuest>[];
    bool changed = false;

    for (var quest in state.dailyQuests) {
      if (quest.type == QuestType.dictionaryLookup && !quest.isCompleted) {
        int newVal = quest.currentValue + 1;
        bool newlyCompleted = newVal >= quest.targetValue;
        updatedQuests.add(
          quest.copyWith(
            currentValue: newlyCompleted ? quest.targetValue : newVal,
            isCompleted: newlyCompleted,
          ),
        );
        await _dbService.updateQuestProgress(
          quest.id,
          newVal,
          newlyCompleted,
        );
        changed = true;
      } else {
        updatedQuests.add(quest);
      }
    }

    if (changed) {
      state = state.copyWith(dailyQuests: updatedQuests);
    }

    // Refresh achievements and level
    await loadBooks();
  }

  Future<List<VocabularyLookup>> getVocabularyForBook(int bookId) async {
    return await _dbService.getDictionaryLookupsForBook(bookId);
  }

  /// Reports an achievement, finished quest, new level or new rank: as a
  /// toast in the window on desktop, as a system notification elsewhere.
  /// While the reader is open it waits and is shown once the reader closes.
  void _celebrate({
    required CelebrationKind kind,
    required String key,
    required int id,
    required String title,
    required String body,
  }) {
    final notification = DeferredNotification(
      id: id,
      title: title,
      body: body,
      kind: kind,
      key: key,
    );
    if (state.isReading) {
      state = state.copyWith(
        deferredNotifications: [...state.deferredNotifications, notification],
      );
    } else {
      _deliver(notification);
    }
  }

  void _deliver(DeferredNotification notification) {
    if (PlatformCaps.isDesktop) {
      Celebrations.show(
        Celebration(
          kind: notification.kind,
          key: notification.key,
          title: notification.title,
          body: notification.body,
        ),
      );
    } else {
      NotificationService().showNotification(
        id: notification.id,
        title: notification.title,
        body: notification.body,
      );
    }
  }
}

class _UserStats {
  final int xp;
  final int level;
  final int totalPages;
  final int totalMinutes;
  final Set<String> achievements;

  _UserStats({
    required this.xp,
    required this.level,
    required this.totalPages,
    required this.totalMinutes,
    required this.achievements,
  });
}

class _DetailedActivityData {
  final Map<String, int> pages;
  final Map<String, int> minutes;
  final Map<String, int> xp;

  _DetailedActivityData({
    required this.pages,
    required this.minutes,
    required this.xp,
  });
}
