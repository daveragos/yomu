// Looks words up in real built packs. Each test is skipped unless its
// variable names the .sqlite file from tool/dictionary/:
//
//   YOMU_DICTIONARY_PACK=out/yomu-dictionary-en-2025.sqlite \
//   YOMU_WIKTIONARY_PACK=out/yomu-dictionary-enwikt-2026-10.sqlite \
//     flutter test test/dictionary_real_pack_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:yomu/services/dictionary/dictionary_database.dart';

void main() {
  final path = Platform.environment['YOMU_DICTIONARY_PACK'];
  late DictionaryDatabase dictionary;

  setUpAll(() async {
    if (path == null) return;
    sqfliteFfiInit();
    dictionary = DictionaryDatabase.wrap(
      await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(readOnly: true),
      ),
    );
  });

  Future<List<String>> words(String text) async =>
      (await dictionary.lookUp(text)).map((h) => h.word).toList();

  test('finds common words and their base forms', () async {
    expect(await dictionary.isValid(), isTrue);
    expect(await words('serendipity'), ['serendipity']);
    expect(await words('running'), ['running', 'run']);
    expect((await words('ran')).first, 'run');
    expect(await words('mice'), ['mouse']);
    expect(await words('went'), contains('go'));
    expect(await words('happier'), contains('happy'));
    expect(await words('“Children,”'), contains('child'));
    expect(await words('ice cream'), ['ice cream']);
    expect(await words('running late'), ['running', 'run']);

    final run = (await dictionary.lookUp('run')).single;
    expect(run.entries.first.partOfSpeech, 'v');
    expect(run.entries.first.senses.length, greaterThan(30));
    expect(run.ipa, isNotNull);
  }, skip: path == null ? 'Set YOMU_DICTIONARY_PACK to a built pack' : false);

  final wiktPath = Platform.environment['YOMU_WIKTIONARY_PACK'];

  test('Wiktionary has the words WordNet lacks', () async {
    sqfliteFfiInit();
    final wikt = DictionaryDatabase.wrap(
      await databaseFactoryFfi.openDatabase(
        wiktPath!,
        options: OpenDatabaseOptions(readOnly: true),
      ),
    );
    Future<List<String>> wiktWords(String text) async =>
        (await wikt.lookUp(text)).map((h) => h.word).toList();

    expect(await wikt.isValid(), isTrue);
    expect((await wiktWords('the')).first, 'the');
    expect((await wiktWords('yeeted')), contains('yeet'));
    // The common word before rare ones that share the form.
    expect((await wiktWords('ran')).take(2), contains('run'));
    expect(await wiktWords('went'), contains('go'));
    expect(await wiktWords('“Children,”'), contains('child'));

    final serendipity = (await wikt.lookUp('serendipity')).first;
    expect(serendipity.etymologies.single, contains('Walpole'));
    expect(serendipity.ipa, isNotNull);

    final yeet = (await wikt.lookUp('yeet')).first;
    expect(
      yeet.entries.expand((e) => e.senses).map((s) => s.definition),
      contains(startsWith('(slang)')),
    );
    // Surnames are left out, the city stays.
    final paris = (await wikt.lookUp('Paris')).first;
    final meanings = paris.entries.expand((e) => e.senses).map(
      (s) => s.definition,
    );
    expect(meanings, contains(contains('capital')));
    expect(meanings.where((m) => m.contains('surname')), isEmpty);
    await wikt.close();
  }, skip: wiktPath == null ? 'Set YOMU_WIKTIONARY_PACK to a built pack' : false);
}
