import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/dictionary/dictionary_database.dart';
import '../services/dictionary/dictionary_installer.dart';
import '../services/dictionary/dictionary_pack.dart';

/// Where a looked-up word is shown.
enum LookupSource {
  /// Yomu's own definition sheet, from the downloaded dictionary.
  yomu,

  /// The device's dictionary, another app, or a web search
  /// (`SystemDictionary.lookUpElsewhere`).
  system,
}

@immutable
class DictionaryState {
  const DictionaryState({
    required this.lookupSource,
    this.checking = true,
    this.installed,
    this.downloading,
    this.progress = 0,
    this.error,
  });

  final LookupSource lookupSource;

  /// Until the installed dictionary has been looked for.
  final bool checking;

  /// The dictionary lookups use, if one is downloaded.
  final DictionaryPack? installed;

  /// The dictionary being downloaded. When it finishes it replaces
  /// [installed], which stays in use until then.
  final DictionaryPack? downloading;

  /// Fraction of [downloading] downloaded.
  final double progress;

  /// Why the last download failed, until the next one starts.
  final String? error;

  bool get isInstalled => installed != null;
  bool get isDownloading => downloading != null;

  DictionaryState copyWith({
    LookupSource? lookupSource,
    bool? checking,
    DictionaryPack? installed,
    bool clearInstalled = false,
    DictionaryPack? downloading,
    bool clearDownloading = false,
    double? progress,
    String? error,
    bool clearError = false,
  }) => DictionaryState(
    lookupSource: lookupSource ?? this.lookupSource,
    checking: checking ?? this.checking,
    installed: clearInstalled ? null : installed ?? this.installed,
    downloading: clearDownloading ? null : downloading ?? this.downloading,
    progress: progress ?? this.progress,
    error: clearError ? null : error ?? this.error,
  );
}

const _lookupSourceKey = 'lookup_source';

/// The iPhone's own Look Up sheet already opens inside Yomu, so iPhones
/// keep it until the reader picks Yomu's dictionary; everywhere else the
/// system choice leaves the app.
LookupSource get defaultLookupSource =>
    Platform.isIOS ? LookupSource.system : LookupSource.yomu;

final dictionaryProvider =
    StateNotifierProvider<DictionaryNotifier, DictionaryState>(
      (ref) => DictionaryNotifier(),
    );

/// The downloadable dictionaries: which one is installed, downloading one
/// (which replaces the other), removing it, and looking words up in it.
class DictionaryNotifier extends StateNotifier<DictionaryState> {
  DictionaryNotifier({
    this.packs = DictionaryPack.all,
    Future<Directory> Function()? directory,
  }) : _directory = directory ?? _defaultDirectory,
       super(DictionaryState(lookupSource: defaultLookupSource)) {
    _ready = _load();
  }

  /// The dictionaries readers can choose between.
  final List<DictionaryPack> packs;
  final Future<Directory> Function() _directory;
  late final Future<void> _ready;
  Future<DictionaryDatabase>? _db;
  DictionaryInstaller? _installer;

  /// Completes once the saved choice and the installed file are known.
  Future<void> get ready => _ready;

  /// Data that can be downloaded again stays out of backups. On phones that
  /// means the cache folder: Android backs up the files folder (and stops
  /// backing up an app over 25 MB), iOS backs up Application Support. The
  /// system may clear the cache when space runs low; the sheet then offers
  /// the download again.
  static Future<Directory> _defaultDirectory() async {
    final base = Platform.isAndroid || Platform.isIOS
        ? await getApplicationCacheDirectory()
        : await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'dictionaries'));
  }

  Future<File> _file(DictionaryPack pack) async =>
      File(p.join((await _directory()).path, pack.fileName));

  Future<void> _load() async {
    var source = defaultLookupSource;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_lookupSourceKey);
      source = LookupSource.values.firstWhere(
        (s) => s.name == saved,
        orElse: () => defaultLookupSource,
      );
    } catch (_) {
      // Keep the default.
    }
    DictionaryPack? installed;
    try {
      // Normally one; after an interrupted switch, the newer file.
      DateTime? newest;
      for (final pack in packs) {
        final file = await _file(pack);
        if (!await file.exists()) continue;
        final modified = await file.lastModified();
        if (newest == null || modified.isAfter(newest)) {
          newest = modified;
          installed = pack;
        }
      }
    } catch (e) {
      debugPrint('Dictionary folder unavailable: $e');
    }
    if (!mounted) return;
    state = state.copyWith(
      lookupSource: source,
      checking: false,
      installed: installed,
    );
  }

  Future<void> setLookupSource(LookupSource source) async {
    state = state.copyWith(lookupSource: source);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lookupSourceKey, source.name);
    } catch (_) {
      // Holds until the app closes.
    }
  }

  /// Downloads and installs [pack], replacing the installed dictionary once
  /// it is complete. Failures end up in [DictionaryState.error]; returns
  /// whether [pack] is installed.
  Future<bool> download(DictionaryPack pack) async {
    await _ready;
    if (state.isDownloading) return false;
    if (state.installed == pack) return true;
    state = state.copyWith(
      downloading: pack,
      progress: 0,
      clearError: true,
    );
    DictionaryInstaller? installer;
    try {
      final directory = await _directory();
      if (_cancelledByUser) {
        throw const DictionaryInstallException('Download cancelled.');
      }
      installer = _installer = DictionaryInstaller(
        pack: pack,
        directory: directory,
      );
      await installer.install(
        onProgress: (progress) {
          // A rebuild per percent is plenty.
          if (!mounted) return;
          if (progress - state.progress >= 0.01 || progress == 1) {
            state = state.copyWith(progress: progress);
          }
        },
      );
      await _closeDatabase();
      // The one it replaces.
      for (final other in packs) {
        if (other == pack) continue;
        final file = await _file(other);
        if (await file.exists()) await file.delete();
      }
      if (!mounted) return true;
      state = state.copyWith(
        installed: pack,
        clearDownloading: true,
        progress: 1,
      );
      return true;
    } on DictionaryInstallException catch (e) {
      if (mounted) {
        state = state.copyWith(
          clearDownloading: true,
          error: _cancelledByUser ? null : e.message,
          clearError: _cancelledByUser,
        );
      }
      return false;
    } catch (e) {
      // Anything unexpected must not leave a download showing.
      debugPrint('Dictionary download failed: $e');
      if (mounted) {
        state = state.copyWith(
          clearDownloading: true,
          error: "Couldn't download the dictionary. Try again.",
        );
      }
      return false;
    } finally {
      _cancelledByUser = false;
      if (identical(_installer, installer)) _installer = null;
    }
  }

  bool _cancelledByUser = false;

  void cancelDownload() {
    if (!state.isDownloading) return;
    _cancelledByUser = true;
    _installer?.cancel();
  }

  /// Deletes the installed dictionary.
  Future<void> remove() async {
    await _ready;
    final pack = state.installed;
    await _closeDatabase();
    if (pack != null) {
      final file = await _file(pack);
      if (await file.exists()) await file.delete();
    }
    if (mounted) state = state.copyWith(clearInstalled: true);
  }

  Future<void> _closeDatabase() async {
    final db = _db;
    _db = null;
    try {
      await (await db)?.close();
    } catch (_) {
      // It never opened; nothing to close.
    }
  }

  /// The headwords [text] could be, best first; empty when the dictionary
  /// has nothing for it. Throws [StateError] when none is installed.
  Future<List<DictionaryHeadword>> lookUp(String text) async {
    await _ready;
    final pack = state.installed;
    if (pack == null) throw StateError('No dictionary installed');
    // One open for lookups that arrive together.
    final db = await (_db ??= _open(pack));
    return db.lookUp(text);
  }

  Future<DictionaryDatabase> _open(DictionaryPack pack) async {
    final file = await _file(pack);
    DictionaryDatabase? db;
    try {
      // The system cleared it (phones keep it in the cache folder), or it
      // was damaged: drop it so the sheet offers the download again.
      if (!await file.exists()) throw StateError('Dictionary file missing');
      db = await DictionaryDatabase.open(file.path);
      if (!await db.isValid()) throw StateError('Dictionary file damaged');
      return db;
    } catch (_) {
      await db?.close();
      _db = null;
      await remove();
      rethrow;
    }
  }

  @override
  void dispose() {
    _installer?.cancel();
    _db?.then((db) => db.close(), onError: (_) {});
    super.dispose();
  }
}
