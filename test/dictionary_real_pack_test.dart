// Looks words up in a real built pack. Skipped unless YOMU_DICTIONARY_PACK
// names the .sqlite file from tool/dictionary/build_pack.py:
//
//   YOMU_DICTIONARY_PACK=out/yomu-dictionary-en-2025.sqlite \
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
}
