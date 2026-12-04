import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yomu/services/dictionary/dictionary_database.dart';
import 'package:yomu/services/dictionary/dictionary_installer.dart';
import 'package:yomu/services/dictionary/dictionary_pack.dart';

/// A tiny dictionary in the schema `tool/dictionary/build_pack.py` writes.
Future<void> _writeFixture(String path) async {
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

    INSERT INTO words VALUES (1, 'run'), (2, 'running'), (3, 'mouse'),
      (4, 'ice cream'), (5, 'sprint'), (6, 'scamper'), (7, 'dances'),
      (8, 'dance');
    INSERT INTO entries VALUES
      (1, 1, 'run', 'n', NULL, NULL),
      (2, 1, 'run', 'v', 'ɹʌn', NULL),
      (3, 2, 'running', 'n', NULL, NULL),
      (4, 3, 'mouse', 'n', 'maʊs', NULL),
      (5, 4, 'ice cream', 'n', NULL, NULL),
      (6, 5, 'sprint', 'v', NULL, NULL),
      (7, 6, 'scamper', 'v', NULL, NULL),
      (8, 7, 'dances', 'n', NULL, NULL),
      (9, 8, 'dance', 'v', NULL, NULL);
    INSERT INTO synsets VALUES
      (1, 'a score in baseball', NULL),
      (2, 'move fast by using one''s feet', 'Don''t run\nrun for the bus'),
      (3, 'carry out a process', NULL),
      (4, 'the act of running', NULL),
      (5, 'a small rodent', NULL),
      (6, 'frozen dessert', NULL),
      (7, 'a social gathering', NULL), (8, 'a school event', NULL),
      (9, 'a ballet season', NULL), (10, 'move to music', NULL);
    INSERT INTO senses VALUES
      (1, 0, 1), (2, 0, 2), (2, 1, 3), (3, 0, 4), (4, 0, 5), (5, 0, 6),
      (6, 0, 2), (7, 0, 2), (8, 0, 7), (8, 1, 8), (8, 2, 9), (9, 0, 10);
    INSERT INTO forms VALUES ('mice', 4), ('ran', 2);
  ''');
  await db.close();
}

void main() {
  sqfliteFfiInit();

  group('cleanLookupText', () {
    test('trims the punctuation a selection picks up', () {
      expect(cleanLookupText('“Run,”'), 'run');
      expect(cleanLookupText('  (mouse).  '), 'mouse');
      expect(cleanLookupText('dog’s'), "dog's");
      expect(cleanLookupText('well-known'), 'well-known');
      expect(cleanLookupText('ice\n  cream'), 'ice cream');
      expect(cleanLookupText('...'), '');
    });

    test('trimLookupSelection keeps the case for the vocabulary list', () {
      expect(trimLookupSelection('“Paris,”'), 'Paris');
      expect(trimLookupSelection(' ice\ncream. '), 'ice cream');
    });
  });

  group('lookupCandidates', () {
    test('keeps the word first', () {
      expect(lookupCandidates('running').first, 'running');
    });

    test('finds base forms by suffix', () {
      expect(lookupCandidates('running'), contains('run'));
      expect(lookupCandidates('stopped'), contains('stop'));
      expect(lookupCandidates('bigger'), contains('big'));
      expect(lookupCandidates('carried'), contains('carry'));
      expect(lookupCandidates('happiest'), contains('happy'));
      expect(lookupCandidates('boxes'), contains('box'));
      expect(lookupCandidates('churches'), contains('church'));
      expect(lookupCandidates('made'), isNot(contains('m')));
      expect(lookupCandidates('hoped'), contains('hope'));
      expect(lookupCandidates("dog's"), contains('dog'));
    });

    test('inflects only the last word of a phrase', () {
      expect(lookupCandidates('ice creams'), contains('ice cream'));
    });
  });

  group('DictionaryDatabase', () {
    late Directory dir;
    late DictionaryDatabase dictionary;

    setUpAll(() async {
      dir = await Directory.systemTemp.createTemp('yomu_dictionary_');
      final path = p.join(dir.path, 'dict.sqlite');
      await _writeFixture(path);
      dictionary = DictionaryDatabase.wrap(
        await databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(readOnly: true),
        ),
      );
    });

    tearDownAll(() async {
      await dictionary.close();
      await dir.delete(recursive: true);
    });

    test('is valid', () async {
      expect(await dictionary.isValid(), isTrue);
    });

    test('shows the part of speech with the most meanings first', () async {
      final result = await dictionary.lookUp('Run!');
      expect(result.map((h) => h.word), ['run']);
      final entries = result.single.entries;
      expect(entries.map((e) => e.partOfSpeechLabel), ['verb', 'noun']);
      expect(result.single.ipa, 'ɹʌn');
      final first = entries.first.senses.first;
      expect(first.definition, "move fast by using one's feet");
      expect(first.examples, ["Don't run", 'run for the bus']);
      expect(first.synonyms, ['sprint', 'scamper']);
    });

    test('puts a rare form after the word it is a form of', () async {
      // "running" has one meaning here, "run" three: the reader means run.
      final result = await dictionary.lookUp('running');
      expect(result.map((h) => h.word), ['run', 'running']);
    });

    test('keeps a word with meanings of its own first', () async {
      // "dances" has three meanings of its own, "dance" one.
      final result = await dictionary.lookUp('dances');
      expect(result.map((h) => h.word), ['dances', 'dance']);
    });

    test('follows irregular forms to their entry only', () async {
      final ran = await dictionary.lookUp('ran');
      expect(ran.single.word, 'run');
      expect(ran.single.entries.map((e) => e.partOfSpeech), ['v']);

      final mice = await dictionary.lookUp('mice');
      expect(mice.single.word, 'mouse');
    });

    test('looks a phrase up whole, then by its first word', () async {
      expect((await dictionary.lookUp('ice cream')).single.word, 'ice cream');
      expect((await dictionary.lookUp('run away')).single.word, 'run');
    });

    test('is empty for an unknown word', () async {
      expect(await dictionary.lookUp('zyzzyva'), isEmpty);
      expect(await dictionary.lookUp('  “ ” '), isEmpty);
    });
  });

  group('DictionaryInstaller', () {
    late Directory dir;
    late HttpServer server;
    late List<int> gz;
    late List<int> raw;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('yomu_install_');
      raw = List.generate(300000, (i) => i % 251);
      gz = gzip.encode(raw);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        if (request.uri.path == '/pack.gz') {
          request.response
            ..contentLength = gz.length
            ..add(gz);
        } else {
          request.response.statusCode = 404;
        }
        request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    DictionaryPack pack({String path = '/pack.gz', String? sha}) =>
        DictionaryPack(
          id: 'en',
          name: 'Test',
          summary: '',
          language: 'English',
          version: 'test',
          url: 'http://127.0.0.1:${server.port}$path',
          downloadBytes: gz.length,
          installedBytes: raw.length,
          sha256: sha ?? sha256.convert(gz).toString(),
          source: 'Test',
          license: 'Test',
          licenseUrl: '',
        );

    test('downloads, checks and unpacks the pack', () async {
      // An older edition, which the new one replaces.
      final old = File(p.join(dir.path, 'yomu-dictionary-en-old.sqlite'))
        ..writeAsStringSync('old');
      final progress = <double>[];
      final file = await DictionaryInstaller(
        pack: pack(),
        directory: dir,
      ).install(onProgress: progress.add);

      expect(p.basename(file.path), 'yomu-dictionary-en-test.sqlite');
      expect(await file.readAsBytes(), raw);
      expect(progress.last, 1.0);
      expect(old.existsSync(), isFalse);
      expect(dir.listSync().map((e) => p.basename(e.path)), [
        'yomu-dictionary-en-test.sqlite',
      ]);
    });

    test('rejects a damaged download and leaves nothing behind', () async {
      final installer = DictionaryInstaller(
        pack: pack(sha: '0' * 64),
        directory: dir,
      );
      await expectLater(
        installer.install(),
        throwsA(isA<DictionaryInstallException>()),
      );
      expect(dir.listSync(), isEmpty);
    });

    test('reports a missing download', () async {
      final installer = DictionaryInstaller(
        pack: pack(path: '/missing.gz'),
        directory: dir,
      );
      await expectLater(
        installer.install(),
        throwsA(
          isA<DictionaryInstallException>().having(
            (e) => e.message,
            'message',
            contains('404'),
          ),
        ),
      );
      expect(dir.listSync(), isEmpty);
    });
  });
}
