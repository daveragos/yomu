import 'dart:io';

import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show sqfliteFfiInit, databaseFactoryFfi;

/// One meaning of a word.
class DictionarySense {
  const DictionarySense({
    required this.definition,
    this.examples = const [],
    this.synonyms = const [],
  });

  final String definition;
  final List<String> examples;

  /// Other words with this meaning.
  final List<String> synonyms;
}

/// A word as one part of speech: "run" the verb, or "run" the noun.
class DictionaryEntry {
  const DictionaryEntry({
    required this.lemma,
    required this.partOfSpeech,
    required this.senses,
    this.ipaUs,
    this.ipaGb,
  });

  final String lemma;

  /// `n`, `v`, `a` or `r` in WordNet; written out ("preposition") in
  /// Wiktionary.
  final String partOfSpeech;
  final List<DictionarySense> senses;
  final String? ipaUs;
  final String? ipaGb;

  String get partOfSpeechLabel => switch (partOfSpeech) {
    'n' => 'noun',
    'v' => 'verb',
    'a' => 'adjective',
    'r' => 'adverb',
    _ => partOfSpeech,
  };
}

/// A headword and its entries, most used part of speech first.
class DictionaryHeadword {
  const DictionaryHeadword(this.word, this.entries, {this.etymologies = const []});

  final String word;
  final List<DictionaryEntry> entries;

  /// The word's origins, each once. They come from all its entries, also
  /// those a word form leaves out: "ran" shows run the verb, whose origin
  /// the pack may keep on run the noun.
  final List<String> etymologies;

  /// How many meanings the entries have between them.
  int get senseCount => entries.fold(0, (n, e) => n + e.senses.length);

  /// The first pronunciation among the entries, US first.
  String? get ipa {
    for (final e in entries) {
      final ipa = e.ipaUs ?? e.ipaGb;
      if (ipa != null && ipa.isNotEmpty) return ipa;
    }
    return null;
  }
}

/// A downloaded dictionary pack, opened read-only (schema in
/// `tool/dictionary/build_pack.py`).
class DictionaryDatabase {
  DictionaryDatabase._(this._db);

  final Database _db;

  static Future<DictionaryDatabase> open(String path) async {
    // sqflite has no Linux/Windows plugin; there it runs through FFI, as
    // DatabaseService does for the library.
    if (Platform.isLinux || Platform.isWindows) {
      sqfliteFfiInit();
      return DictionaryDatabase._(
        await databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
        ),
      );
    }
    return DictionaryDatabase._(
      await openDatabase(path, readOnly: true, singleInstance: false),
    );
  }

  /// Wraps an already open database; for tests.
  static DictionaryDatabase wrap(Database db) => DictionaryDatabase._(db);

  Future<void> close() => _db.close();

  /// Whether the file is a dictionary this version of Yomu can read.
  Future<bool> isValid() async {
    try {
      final rows = await _db.rawQuery(
        "SELECT value FROM meta WHERE key = 'version'",
      );
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// The headwords that [text] could be, best first: the word as written,
  /// then the words it is an inflection of ("ran" → "run", "mice" →
  /// "mouse", "running" → "running", "run"). Empty when nothing matches.
  ///
  /// A phrase ("ice cream", "look up") is looked up as a whole first, then
  /// as its first word.
  Future<List<DictionaryHeadword>> lookUp(String text) async {
    final query = cleanLookupText(text);
    if (query.isEmpty) return const [];
    final words = query.split(' ');
    if (words.length > 1) {
      final phrase = words.length <= 4
          ? await _lookUpKey(query)
          : const <DictionaryHeadword>[];
      return phrase.isNotEmpty ? phrase : _lookUpKey(cleanLookupText(words.first));
    }
    return _lookUpKey(query);
  }

  Future<List<DictionaryHeadword>> _lookUpKey(String query) async {
    if (query.isEmpty) return const [];

    // Irregular forms point at specific entries ("better" → good, well).
    // The base word with the most meanings first: "ran" is run before
    // the rare rin.
    final formRows = await _db.rawQuery(
      'SELECT e.word_id AS word_id, e.id AS entry_id, w.key AS key '
      'FROM forms f JOIN entries e ON e.id = f.entry_id '
      'JOIN words w ON w.id = e.word_id WHERE f.form = ? '
      'ORDER BY (SELECT count(*) FROM senses s WHERE s.entry_id = e.id) '
      'DESC, e.id',
      [query],
    );

    final candidates = lookupCandidates(query);
    final placeholders = List.filled(candidates.length, '?').join(',');
    final wordRows = await _db.rawQuery(
      'SELECT id, key FROM words WHERE key IN ($placeholders)',
      candidates,
    );
    final idByKey = {
      for (final r in wordRows) r['key'] as String: r['id'] as int,
    };

    // Word id → the entries to show, or null for all of them.
    final wanted = <int, Set<int>?>{};
    final order = <int>[];
    void want(int wordId, int? entryId) {
      if (!wanted.containsKey(wordId)) {
        order.add(wordId);
        wanted[wordId] = entryId == null ? null : <int>{};
      }
      final entries = wanted[wordId];
      if (entries == null) return;
      if (entryId == null) {
        wanted[wordId] = null;
      } else {
        entries.add(entryId);
      }
    }

    final exact = idByKey[query];
    if (exact != null) want(exact, null);
    for (final r in formRows) {
      want(r['word_id'] as int, r['entry_id'] as int);
    }
    for (final c in candidates.skip(1)) {
      final id = idByKey[c];
      if (id != null) want(id, null);
    }

    final result = <DictionaryHeadword>[];
    for (final wordId in order.take(maxHeadwords)) {
      final headword = await _headword(wordId, wanted[wordId]);
      if (headword != null) result.add(headword);
    }
    // A form with only a rare meaning of its own ("were": a shapeshifter,
    // "went": an obsolete word for a path) comes after the word it is a
    // form of, which is what a reader almost always means.
    if (exact != null &&
        result.length > 1 &&
        result.first.senseCount <= rareSenses &&
        result[1].senseCount > result.first.senseCount) {
      result.insert(1, result.removeAt(0));
    }
    return result;
  }

  /// At most this many meanings make a word's own entry "rare" next to the
  /// word it is a form of.
  static const rareSenses = 2;

  /// How many headwords one lookup shows at most.
  static const maxHeadwords = 3;

  /// Whether this pack has Wiktionary's extra columns: each meaning's own
  /// synonyms, and word origins. WordNet's synonyms come from meanings
  /// shared between words instead.
  late final Future<bool> _hasOwnSynonyms = () async {
    final columns = await _db.rawQuery('PRAGMA table_info(synsets)');
    return columns.any((c) => c['name'] == 'synonyms');
  }();

  Future<DictionaryHeadword?> _headword(int wordId, Set<int>? only) async {
    final ownSynonyms = await _hasOwnSynonyms;
    final extras = ownSynonyms
        ? 'e.etymology AS etymology, y.synonyms AS own_synonyms, '
        : '';
    final rows = await _db.rawQuery(
      'SELECT e.id AS entry_id, e.lemma AS lemma, e.pos AS pos, '
      'e.ipa_us AS ipa_us, e.ipa_gb AS ipa_gb, $extras'
      'y.id AS synset_id, y.definition AS definition, y.examples AS examples '
      'FROM entries e JOIN senses s ON s.entry_id = e.id '
      'JOIN synsets y ON y.id = s.synset_id '
      'WHERE e.word_id = ? ORDER BY e.id, s.rank',
      [wordId],
    );
    if (rows.isEmpty) return null;

    final synonyms = ownSynonyms
        ? const <int, List<String>>{}
        : await _synonyms({for (final r in rows) r['synset_id'] as int}, wordId);

    final entries = <int, _EntryBuilder>{};
    final origins = <String>{};
    for (final r in rows) {
      final origin = r['etymology'] as String?;
      if (origin != null && origin.isNotEmpty) origins.add(origin);
      final entryId = r['entry_id'] as int;
      if (only != null && !only.contains(entryId)) continue;
      final b = entries.putIfAbsent(
        entryId,
        () => _EntryBuilder(
          lemma: r['lemma'] as String,
          pos: r['pos'] as String,
          ipaUs: r['ipa_us'] as String?,
          ipaGb: r['ipa_gb'] as String?,
        ),
      );
      final examples = r['examples'] as String?;
      final own = r['own_synonyms'] as String?;
      b.senses.add(
        DictionarySense(
          definition: r['definition'] as String,
          examples: examples == null ? const [] : examples.split('\n'),
          synonyms: own != null
              ? own.split('\n')
              : synonyms[r['synset_id'] as int] ?? const [],
        ),
      );
    }
    if (entries.isEmpty) return null;

    // The part of speech with the most meanings is usually the one meant.
    final built = entries.values.map((b) => b.build()).toList()
      ..sort((a, b) => b.senses.length.compareTo(a.senses.length));
    return DictionaryHeadword(
      _displayWord(built),
      built,
      etymologies: origins.toList(),
    );
  }

  /// "Paris" for a name, "run" otherwise: the lemma as most entries spell
  /// it.
  static String _displayWord(List<DictionaryEntry> entries) {
    final lower = entries.where((e) => e.lemma == e.lemma.toLowerCase());
    return (lower.isNotEmpty ? lower.first : entries.first).lemma;
  }

  Future<Map<int, List<String>>> _synonyms(
    Set<int> synsetIds,
    int exceptWordId,
  ) async {
    final placeholders = List.filled(synsetIds.length, '?').join(',');
    final rows = await _db.rawQuery(
      'SELECT s.synset_id AS synset_id, e.lemma AS lemma '
      'FROM senses s JOIN entries e ON e.id = s.entry_id '
      'WHERE s.synset_id IN ($placeholders) AND e.word_id <> ? '
      'ORDER BY s.synset_id, e.id',
      [...synsetIds, exceptWordId],
    );
    final result = <int, List<String>>{};
    for (final r in rows) {
      final list = result.putIfAbsent(r['synset_id'] as int, () => []);
      final lemma = r['lemma'] as String;
      if (!list.any((l) => l.toLowerCase() == lemma.toLowerCase())) {
        list.add(lemma);
      }
    }
    return result;
  }
}

class _EntryBuilder {
  _EntryBuilder({
    required this.lemma,
    required this.pos,
    this.ipaUs,
    this.ipaGb,
  });

  final String lemma;
  final String pos;
  final String? ipaUs;
  final String? ipaGb;
  final senses = <DictionarySense>[];

  DictionaryEntry build() => DictionaryEntry(
    lemma: lemma,
    partOfSpeech: pos,
    senses: senses,
    ipaUs: ipaUs,
    ipaGb: ipaGb,
  );
}

final _edgePunctuation = RegExp(r"^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$", unicode: true);

/// [text] trimmed of the punctuation a selection picks up around a word
/// ("“Run,”" → "Run"), with curly apostrophes made straight and spaces
/// collapsed. Keeps its case, for the vocabulary list.
String trimLookupSelection(String text) {
  return text
      .replaceAll(RegExp('[‘’ʼ]'), "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(_edgePunctuation, '');
}

/// [text] as a dictionary key: [trimLookupSelection], lowercase.
String cleanLookupText(String text) => trimLookupSelection(text).toLowerCase();

/// Suffix rules from WordNet's morphy: (ending, replacement).
const _suffixRules = <(String, String)>[
  ('ies', 'y'),
  ('ied', 'y'),
  ('ier', 'y'),
  ('iest', 'y'),
  ('ches', 'ch'),
  ('shes', 'sh'),
  ('sses', 'ss'),
  ('xes', 'x'),
  ('zes', 'z'),
  ('ses', 's'),
  ('men', 'man'),
  ('es', 'e'),
  ('es', ''),
  ('s', ''),
  ('ing', 'e'),
  ('ing', ''),
  ('ed', 'e'),
  ('ed', ''),
  ('est', 'e'),
  ('est', ''),
  ('er', 'e'),
  ('er', ''),
];

/// [query] (already cleaned) followed by the base forms it could be an
/// inflection of. Not every candidate is a word; the dictionary decides.
List<String> lookupCandidates(String query) {
  final result = <String>[query];
  void add(String c) {
    if (c.length > 1 && !result.contains(c)) result.add(c);
  }

  // A possessive: "dog's", "dogs'".
  if (query.endsWith("'s")) add(query.substring(0, query.length - 2));
  if (query.endsWith("s'")) add(query.substring(0, query.length - 1));

  // Only the last word of a phrase inflects: "looked up" stays as written,
  // but "ice creams" → "ice cream".
  final split = query.lastIndexOf(' ');
  final head = split < 0 ? '' : query.substring(0, split + 1);
  final last = query.substring(split + 1);

  for (final (ending, replacement) in _suffixRules) {
    if (!last.endsWith(ending) || last.length <= ending.length + 1) continue;
    final stem = last.substring(0, last.length - ending.length);
    add(head + stem + replacement);
    // "running" → "runn" → "run", "bigger" → "big".
    if (replacement.isEmpty &&
        (ending == 'ing' || ending == 'ed' || ending == 'er' || ending == 'est') &&
        stem.length > 2 &&
        stem[stem.length - 1] == stem[stem.length - 2] &&
        !'aeiou'.contains(stem[stem.length - 1])) {
      add(head + stem.substring(0, stem.length - 1));
    }
  }
  return result;
}
