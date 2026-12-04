/// A dictionary Yomu can download and use offline. One is installed at a
/// time; readers choose between [all].
///
/// Built by the scripts in `tool/dictionary/`, which print the sizes and
/// checksum below, and published as an asset of the GitHub release in
/// [url]. A new edition gets a new [version] (and file name), so an old
/// download is never mistaken for it.
class DictionaryPack {
  const DictionaryPack({
    required this.id,
    required this.name,
    required this.summary,
    required this.language,
    required this.version,
    required this.url,
    required this.downloadBytes,
    required this.installedBytes,
    required this.sha256,
    required this.source,
    required this.license,
    required this.licenseUrl,
  });

  /// Short name used for the installed file, e.g. `en`.
  final String id;

  /// What readers choose between, e.g. "WordNet".
  final String name;

  /// One line on what this dictionary is like, to choose by.
  final String summary;

  /// What the reader sees, e.g. "English".
  final String language;

  final String version;

  /// The gzipped SQLite file.
  final String url;

  final int downloadBytes;
  final int installedBytes;

  /// SHA-256 of the gzipped file, in lowercase hex.
  final String sha256;

  /// Where the definitions come from, for the credit line.
  final String source;
  final String license;
  final String licenseUrl;

  /// The installed file's name: one per edition.
  String get fileName => 'yomu-dictionary-$id-$version.sqlite';

  /// Open English WordNet, the maintained edition of Princeton WordNet.
  static const english = DictionaryPack(
    id: 'en',
    name: 'WordNet',
    summary: 'Compact: 127,000 words with examples and synonyms.',
    language: 'English',
    version: '2025',
    // `--dart-define=YOMU_DICTIONARY_URL=...` tries a pack served locally,
    // before it is uploaded.
    url: String.fromEnvironment(
      'YOMU_DICTIONARY_URL',
      defaultValue:
          'https://github.com/daveragos/yomu/releases/download/'
          'dictionary-en-2025/yomu-dictionary-en-2025.sqlite.gz',
    ),
    downloadBytes: 11762399,
    installedBytes: 25362432,
    sha256: 'a6a9efee40db2c6dfeb9b3984b34301768b87380e1e536237b4af4ca022c4601',
    source: 'Open English WordNet 2025',
    license: 'CC BY 4.0',
    licenseUrl: 'https://creativecommons.org/licenses/by/4.0/',
  );

  /// English Wiktionary, from the kaikki.org extract
  /// (`tool/dictionary/build_wiktionary_pack.py`).
  static const wiktionary = DictionaryPack(
    id: 'enwikt',
    name: 'Wiktionary',
    summary:
        'Richer: 697,000 words, with names, slang, usage labels and word '
        'origins.',
    language: 'English',
    version: '2026-10',
    url: String.fromEnvironment(
      'YOMU_WIKTIONARY_URL',
      defaultValue:
          'https://github.com/daveragos/yomu/releases/download/'
          'dictionary-enwikt-2026-10/yomu-dictionary-enwikt-2026-10.sqlite.gz',
    ),
    downloadBytes: 85988616,
    installedBytes: 197763072,
    sha256: 'a8525553c85ffdfdfe123a9e85fda18c42e4c449160d94aa9ffc3e96855baa6f',
    source: 'Wiktionary',
    license: 'CC BY-SA 4.0',
    licenseUrl: 'https://creativecommons.org/licenses/by-sa/4.0/',
  );

  /// Every dictionary readers can choose, the smaller first.
  static const all = [english, wiktionary];
}

/// [bytes] as "11.8 MB".
String formatMegabytes(int bytes) =>
    '${(bytes / 1000000).toStringAsFixed(1)} MB';
