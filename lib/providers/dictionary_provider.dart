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

enum DictionaryStatus { checking, notInstalled, downloading, installed }

@immutable
class DictionaryState {
  const DictionaryState({
    required this.status,
    required this.lookupSource,
    this.progress = 0,
    this.error,
  });

  final DictionaryStatus status;
  final LookupSource lookupSource;

  /// Fraction downloaded, while [DictionaryStatus.downloading].
  final double progress;

  /// Why the last download failed, until the next one starts.
  final String? error;

  bool get isInstalled => status == DictionaryStatus.installed;
  bool get isDownloading => status == DictionaryStatus.downloading;

  DictionaryState copyWith({
    DictionaryStatus? status,
    LookupSource? lookupSource,
    double? progress,
    String? error,
    bool clearError = false,
  }) => DictionaryState(
    status: status ?? this.status,
    lookupSource: lookupSource ?? this.lookupSource,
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

/// The downloadable dictionary: whether it is installed, downloading it,
/// removing it, and looking words up in it.
class DictionaryNotifier extends StateNotifier<DictionaryState> {
  DictionaryNotifier({
    this.pack = DictionaryPack.english,
    Future<Directory> Function()? directory,
  }) : _directory = directory ?? _defaultDirectory,
       super(
         DictionaryState(
           status: DictionaryStatus.checking,
           lookupSource: defaultLookupSource,
         ),
       ) {
    _ready = _load();
  }

  final DictionaryPack pack;
  final Future<Directory> Function() _directory;
  late final Future<void> _ready;

  /// Completes once the saved choice and the installed file are known.
  Future<void> get ready => _ready;
  DictionaryDatabase? _db;
  DictionaryInstaller? _installer;

  /// Downloaded data that can be fetched again, so not in the backed-up
  /// documents folder.
  static Future<Directory> _defaultDirectory() async => Directory(
    p.join((await getApplicationSupportDirectory()).path, 'dictionaries'),
  );

  Future<File> _file() async =>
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
    final installed = await (await _file()).exists();
    if (!mounted) return;
    state = state.copyWith(
      lookupSource: source,
      status: installed
          ? DictionaryStatus.installed
          : DictionaryStatus.notInstalled,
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

  /// Downloads and installs the dictionary. Failures end up in
  /// [DictionaryState.error]; returns whether it is installed.
  Future<bool> download() async {
    await _ready;
    if (state.isDownloading) return false;
    if (state.isInstalled) return true;
    state = state.copyWith(
      status: DictionaryStatus.downloading,
      progress: 0,
      clearError: true,
    );
    final installer = _installer = DictionaryInstaller(
      pack: pack,
      directory: await _directory(),
    );
    try {
      await installer.install(
        onProgress: (progress) {
          // A rebuild per percent is plenty.
          if (!mounted) return;
          if (progress - state.progress >= 0.01 || progress == 1) {
            state = state.copyWith(progress: progress);
          }
        },
      );
      if (!mounted) return true;
      state = state.copyWith(status: DictionaryStatus.installed, progress: 1);
      return true;
    } on DictionaryInstallException catch (e) {
      if (mounted) {
        state = state.copyWith(
          status: DictionaryStatus.notInstalled,
          error: _cancelledByUser ? null : e.message,
          clearError: _cancelledByUser,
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
    if (_installer == null) return;
    _cancelledByUser = true;
    _installer!.cancel();
  }

  /// Deletes the installed dictionary.
  Future<void> remove() async {
    await _ready;
    final db = _db;
    _db = null;
    await db?.close();
    final file = await _file();
    if (await file.exists()) await file.delete();
    if (mounted) {
      state = state.copyWith(status: DictionaryStatus.notInstalled);
    }
  }

  /// The headwords [text] could be, best first; empty when the dictionary
  /// has nothing for it. Throws [StateError] when it isn't installed.
  Future<List<DictionaryHeadword>> lookUp(String text) async {
    await _ready;
    if (!state.isInstalled) throw StateError('No dictionary installed');
    var db = _db;
    if (db == null) {
      db = await DictionaryDatabase.open((await _file()).path);
      if (!await db.isValid()) {
        // A damaged file: drop it so the sheet offers the download again.
        await db.close();
        await remove();
        throw StateError('The dictionary file was damaged');
      }
      _db = db;
    }
    return db.lookUp(text);
  }

  @override
  void dispose() {
    _installer?.cancel();
    _db?.close();
    super.dispose();
  }
}
