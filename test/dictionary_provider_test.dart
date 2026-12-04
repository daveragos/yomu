import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yomu/providers/dictionary_provider.dart';
import 'package:yomu/services/dictionary/dictionary_pack.dart';

/// A one-word dictionary in the pack's schema, gzipped.
Future<List<int>> _packBytes(Directory dir) async {
  final path = p.join(dir.path, 'fixture.sqlite');
  final db = await databaseFactoryFfi.openDatabase(path);
  await db.execute('''
    CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
    CREATE TABLE words(id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
    CREATE TABLE entries(id INTEGER PRIMARY KEY, word_id INTEGER NOT NULL,
      lemma TEXT NOT NULL, pos TEXT NOT NULL, ipa_us TEXT, ipa_gb TEXT);
    CREATE TABLE synsets(id INTEGER PRIMARY KEY, definition TEXT NOT NULL,
      examples TEXT);
    CREATE TABLE senses(entry_id INTEGER NOT NULL, rank INTEGER NOT NULL,
      synset_id INTEGER NOT NULL, PRIMARY KEY(entry_id, rank));
    CREATE TABLE forms(form TEXT NOT NULL, entry_id INTEGER NOT NULL,
      PRIMARY KEY(form, entry_id));
    INSERT INTO meta VALUES ('version', 'test');
    INSERT INTO words VALUES (1, 'lurch');
    INSERT INTO entries VALUES (1, 1, 'lurch', 'v', NULL, NULL);
    INSERT INTO synsets VALUES (1, 'move abruptly', NULL);
    INSERT INTO senses VALUES (1, 0, 1);
  ''');
  await db.close();
  final bytes = gzip.encode(await File(path).readAsBytes());
  await File(path).delete();
  return bytes;
}

DictionaryPack _pack(String url, List<int> gz) => DictionaryPack(
  id: 'en',
  language: 'English',
  version: 'test',
  url: url,
  downloadBytes: gz.length,
  installedBytes: 0,
  sha256: sha256.convert(gz).toString(),
  source: 'Test',
  license: 'Test',
  licenseUrl: '',
);

void main() {
  sqfliteFfiInit();
  // DictionaryDatabase opens through sqflite's default factory on macOS.
  databaseFactory = databaseFactoryFfi;

  late Directory dir;
  late HttpServer server;
  late List<int> gz;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('yomu_dictionary_provider_');
    gz = await _packBytes(dir);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response
        ..contentLength = gz.length
        ..add(gz)
        ..close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('downloads, looks up, and removes the dictionary', () async {
    final installDir = Directory(p.join(dir.path, 'dictionaries'));
    final notifier = DictionaryNotifier(
      pack: _pack('http://127.0.0.1:${server.port}/pack.gz', gz),
      directory: () async => installDir,
    );
    await notifier.ready;
    expect(notifier.state.status, DictionaryStatus.notInstalled);

    expect(await notifier.download(), isTrue);
    expect(notifier.state.status, DictionaryStatus.installed);
    final result = await notifier.lookUp('lurched');
    expect(result.single.word, 'lurch');

    await notifier.remove();
    expect(notifier.state.status, DictionaryStatus.notInstalled);
    expect(installDir.listSync(), isEmpty);
    notifier.dispose();
  });

  test('a failed TLS handshake ends the download with an error', () async {
    // An https:// URL to a plain HTTP server fails the handshake, which the
    // HTTP client doesn't wrap in its own exception.
    final notifier = DictionaryNotifier(
      pack: _pack('https://127.0.0.1:${server.port}/pack.gz', gz),
      directory: () async => Directory(p.join(dir.path, 'dictionaries')),
    );
    expect(await notifier.download(), isFalse);
    expect(notifier.state.status, DictionaryStatus.notInstalled);
    expect(notifier.state.error, isNotNull);
    // Not stuck: the next attempt runs (and fails the same way).
    expect(await notifier.download(), isFalse);
    expect(notifier.state.isDownloading, isFalse);
    notifier.dispose();
  });

  test('a folder that cannot be found ends the download with an error',
      () async {
    final notifier = DictionaryNotifier(
      pack: _pack('http://127.0.0.1:${server.port}/pack.gz', gz),
      directory: () async => throw const FileSystemException('no folder'),
    );
    await notifier.ready;
    expect(notifier.state.status, DictionaryStatus.notInstalled);
    expect(await notifier.download(), isFalse);
    expect(notifier.state.isDownloading, isFalse);
    expect(notifier.state.error, isNotNull);
    notifier.dispose();
  });

  test('offers the download again when the file is gone', () async {
    final installDir = Directory(p.join(dir.path, 'dictionaries'));
    final notifier = DictionaryNotifier(
      pack: _pack('http://127.0.0.1:${server.port}/pack.gz', gz),
      directory: () async => installDir,
    );
    expect(await notifier.download(), isTrue);
    // The system clears the cache folder.
    await installDir.delete(recursive: true);

    await expectLater(notifier.lookUp('lurch'), throwsStateError);
    expect(notifier.state.status, DictionaryStatus.notInstalled);
    notifier.dispose();
  });

  test('two lookups at once share one connection', () async {
    final notifier = DictionaryNotifier(
      pack: _pack('http://127.0.0.1:${server.port}/pack.gz', gz),
      directory: () async => Directory(p.join(dir.path, 'dictionaries')),
    );
    expect(await notifier.download(), isTrue);
    final results = await Future.wait([
      notifier.lookUp('lurch'),
      notifier.lookUp('lurch'),
    ]);
    expect(results.map((r) => r.single.word), ['lurch', 'lurch']);
    notifier.dispose();
  });
}
