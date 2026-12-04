import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yomu/providers/dictionary_provider.dart';
import 'package:yomu/services/dictionary/dictionary_pack.dart';

/// A one-word dictionary, gzipped: WordNet's schema, or with
/// [wiktionaryColumns] the Wiktionary pack's (own synonyms, origins).
Future<List<int>> _packBytes(
  Directory dir, {
  required String definition,
  bool wiktionaryColumns = false,
}) async {
  final path = p.join(dir.path, 'fixture-$definition.sqlite');
  final db = await databaseFactoryFfi.openDatabase(path);
  final extraEntry = wiktionaryColumns ? ', etymology TEXT' : '';
  final extraSynset = wiktionaryColumns ? ', synonyms TEXT' : '';
  await db.execute('''
    CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
    CREATE TABLE words(id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
    CREATE TABLE entries(id INTEGER PRIMARY KEY, word_id INTEGER NOT NULL,
      lemma TEXT NOT NULL, pos TEXT NOT NULL, ipa_us TEXT,
      ipa_gb TEXT$extraEntry);
    CREATE TABLE synsets(id INTEGER PRIMARY KEY, definition TEXT NOT NULL,
      examples TEXT$extraSynset);
    CREATE TABLE senses(entry_id INTEGER NOT NULL, rank INTEGER NOT NULL,
      synset_id INTEGER NOT NULL, PRIMARY KEY(entry_id, rank));
    CREATE TABLE forms(form TEXT NOT NULL, entry_id INTEGER NOT NULL,
      PRIMARY KEY(form, entry_id));
    INSERT INTO meta VALUES ('version', 'test');
    INSERT INTO words VALUES (1, 'lurch');
    INSERT INTO senses VALUES (1, 0, 1);
  ''');
  if (wiktionaryColumns) {
    await db.insert('entries', {
      'id': 1, 'word_id': 1, 'lemma': 'lurch', 'pos': 'verb',
      'etymology': 'Origin uncertain.',
    });
    await db.insert('synsets', {
      'id': 1, 'definition': definition, 'synonyms': 'stagger\nreel',
    });
  } else {
    await db.insert('entries', {
      'id': 1, 'word_id': 1, 'lemma': 'lurch', 'pos': 'v',
    });
    await db.insert('synsets', {'id': 1, 'definition': definition});
  }
  await db.close();
  final bytes = gzip.encode(await File(path).readAsBytes());
  await File(path).delete();
  return bytes;
}

DictionaryPack _pack(String id, String url, List<int> gz) => DictionaryPack(
  id: id,
  name: id,
  summary: '',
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
  late Directory installDir;
  late HttpServer server;
  late DictionaryPack wordnet;
  late DictionaryPack wiktionary;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('yomu_dictionary_provider_');
    installDir = Directory(p.join(dir.path, 'dictionaries'));
    final files = {
      '/wordnet.gz': await _packBytes(dir, definition: 'move abruptly'),
      '/wiktionary.gz': await _packBytes(
        dir,
        definition: 'To move suddenly.',
        wiktionaryColumns: true,
      ),
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final body = files[request.uri.path];
      if (body == null) {
        request.response.statusCode = 404;
      } else {
        request.response
          ..contentLength = body.length
          ..add(body);
      }
      request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    wordnet = _pack('en', '$base/wordnet.gz', files['/wordnet.gz']!);
    wiktionary = _pack(
      'enwikt',
      '$base/wiktionary.gz',
      files['/wiktionary.gz']!,
    );
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  DictionaryNotifier notifier({Future<Directory> Function()? directory}) =>
      DictionaryNotifier(
        packs: [wordnet, wiktionary],
        directory: directory ?? () async => installDir,
      );

  test('downloads, looks up, and removes a dictionary', () async {
    final dictionary = notifier();
    await dictionary.ready;
    expect(dictionary.state.isInstalled, isFalse);
    expect(dictionary.state.checking, isFalse);

    expect(await dictionary.download(wordnet), isTrue);
    expect(dictionary.state.installed, wordnet);
    expect(dictionary.state.isDownloading, isFalse);
    final result = await dictionary.lookUp('lurched');
    expect(result.single.word, 'lurch');
    expect(result.single.entries.single.senses.single.definition,
        'move abruptly');

    await dictionary.remove(wordnet);
    expect(dictionary.state.isInstalled, isFalse);
    expect(installDir.listSync(), isEmpty);
    dictionary.dispose();
  });

  test('downloading the other dictionary replaces the installed one',
      () async {
    final dictionary = notifier();
    expect(await dictionary.download(wordnet), isTrue);
    expect((await dictionary.lookUp('lurch')).single.entries.single
        .senses.single.definition, 'move abruptly');

    expect(await dictionary.download(wiktionary), isTrue);
    expect(dictionary.state.installed, wiktionary);
    final headword = (await dictionary.lookUp('lurch')).single;
    final sense = headword.entries.single.senses.single;
    expect(sense.definition, 'To move suddenly.');
    expect(sense.synonyms, ['stagger', 'reel']);
    expect(headword.entries.single.partOfSpeechLabel, 'verb');
    expect(headword.etymologies, ['Origin uncertain.']);
    // Only the new one is kept.
    expect(
      installDir.listSync().map((f) => p.basename(f.path)),
      [wiktionary.fileName],
    );

    // A restart finds it.
    final restarted = notifier();
    await restarted.ready;
    expect(restarted.state.installed, wiktionary);
    dictionary.dispose();
    restarted.dispose();
  });

  test('Remove on the replaced dictionary keeps the one that replaced it',
      () async {
    final dictionary = notifier();
    expect(await dictionary.download(wordnet), isTrue);
    // A "Remove WordNet?" dialog was open while Wiktionary finished.
    expect(await dictionary.download(wiktionary), isTrue);
    await dictionary.remove(wordnet);
    expect(dictionary.state.installed, wiktionary);
    expect(
      installDir.listSync().map((f) => p.basename(f.path)),
      [wiktionary.fileName],
    );
    expect((await dictionary.lookUp('lurch')).single.word, 'lurch');
    dictionary.dispose();
  });

  test('an interrupted switch is tidied up on the next start', () async {
    final dictionary = notifier();
    expect(await dictionary.download(wordnet), isTrue);
    dictionary.dispose();
    // The app stopped after the new file was in place, before the old one
    // was deleted.
    final old = File(p.join(installDir.path, wordnet.fileName));
    final copy = File(p.join(installDir.path, wiktionary.fileName));
    await old.copy(copy.path);
    await copy.setLastModified(DateTime.now().add(const Duration(minutes: 1)));

    final restarted = notifier();
    await restarted.ready;
    expect(restarted.state.installed, wiktionary);
    expect(old.existsSync(), isFalse);
    restarted.dispose();
  });

  test('a failed switch keeps the installed dictionary', () async {
    final dictionary = notifier();
    expect(await dictionary.download(wordnet), isTrue);
    final broken = _pack('enwikt', 'http://127.0.0.1:${server.port}/none', []);
    expect(await dictionary.download(broken), isFalse);
    expect(dictionary.state.installed, wordnet);
    expect(dictionary.state.error, contains('404'));
    expect((await dictionary.lookUp('lurch')).single.word, 'lurch');
    dictionary.dispose();
  });

  test('a failed TLS handshake ends the download with an error', () async {
    // An https:// URL to a plain HTTP server fails the handshake, which the
    // HTTP client doesn't wrap in its own exception.
    final dictionary = notifier();
    final tls = _pack(
      'en',
      'https://127.0.0.1:${server.port}/wordnet.gz',
      [],
    );
    expect(await dictionary.download(tls), isFalse);
    expect(dictionary.state.isInstalled, isFalse);
    expect(dictionary.state.error, isNotNull);
    // Not stuck: the next attempt runs (and fails the same way).
    expect(await dictionary.download(tls), isFalse);
    expect(dictionary.state.isDownloading, isFalse);
    dictionary.dispose();
  });

  test('a folder that cannot be found ends the download with an error',
      () async {
    final dictionary = notifier(
      directory: () async => throw const FileSystemException('no folder'),
    );
    await dictionary.ready;
    expect(dictionary.state.isInstalled, isFalse);
    expect(await dictionary.download(wordnet), isFalse);
    expect(dictionary.state.isDownloading, isFalse);
    expect(dictionary.state.error, isNotNull);
    dictionary.dispose();
  });

  test('offers the download again when the file is gone', () async {
    final dictionary = notifier();
    expect(await dictionary.download(wordnet), isTrue);
    // The system clears the cache folder.
    await installDir.delete(recursive: true);

    await expectLater(dictionary.lookUp('lurch'), throwsStateError);
    expect(dictionary.state.isInstalled, isFalse);
    dictionary.dispose();
  });

  test('two lookups at once share one connection', () async {
    final dictionary = notifier();
    expect(await dictionary.download(wordnet), isTrue);
    final results = await Future.wait([
      dictionary.lookUp('lurch'),
      dictionary.lookUp('lurch'),
    ]);
    expect(results.map((r) => r.single.word), ['lurch', 'lurch']);
    dictionary.dispose();
  });
}
