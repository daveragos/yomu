/// A dictionary Yomu can download and use offline.
///
/// Built by `tool/dictionary/build_pack.py`, which prints the sizes and
/// checksum below, and published as an asset of the GitHub release in
/// [url]. A new edition gets a new [version] (and file name), so an old
/// download is never mistaken for it.
class DictionaryPack {
  const DictionaryPack({
    required this.id,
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
}

/// [bytes] as "11.8 MB".
String formatMegabytes(int bytes) =>
    '${(bytes / 1000000).toStringAsFixed(1)} MB';
