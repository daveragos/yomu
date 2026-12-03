import 'dart:async';
import 'dart:typed_data';

import 'package:collection/collection.dart' show IterableExtension;
import 'package:image/image.dart' as images;

import '../ref_entities/epub_book_ref.dart';
import '../schema/opf/epub_manifest_item.dart';
import '../schema/opf/epub_metadata_meta.dart';

class BookCoverReader {
  /// The book's cover image, or null when it names none that can be read.
  ///
  /// Yomu patch (see YOMU_PATCHES.md): EPUB 3 marks the cover in the
  /// manifest with `properties="cover-image"`, which upstream ignored, and
  /// the EPUB 3 metadata reader keeps a `<meta name="cover">`'s name and
  /// content only in its attributes. A cover that is named but missing, or
  /// can't be decoded, used to throw, failing the whole book; it is now just
  /// no cover.
  static Future<images.Image?> readBookCover(EpubBookRef bookRef) async {
    final package = bookRef.Schema?.Package;
    final items = package?.Manifest?.Items ?? const <EpubManifestItem>[];
    final imagesByHref = bookRef.Content?.Images ?? const {};

    final candidates = <EpubManifestItem>[
      // EPUB 3: the manifest says which image is the cover.
      ...items.where((item) => (item.Properties ?? '')
          .split(RegExp(r'\s+'))
          .contains('cover-image')),
      // EPUB 2: <meta name="cover" content="manifest id">.
      ...?_metaCoverItem(package?.Metadata?.MetaItems, items),
    ];

    for (final item in candidates) {
      final file = imagesByHref[item.Href];
      if (file == null) continue;
      try {
        final bytes = await file.readContentAsBytes();
        final image = images.decodeImage(Uint8List.fromList(bytes));
        if (image != null) return image;
      } catch (_) {
        // A damaged image: try the next candidate, or go without a cover.
      }
    }
    return null;
  }

  static List<EpubManifestItem>? _metaCoverItem(
      List<EpubMetadataMeta>? metaItems, List<EpubManifestItem> items) {
    final meta = metaItems?.firstWhereOrNull((m) =>
        (m.Name ?? m.Attributes?['name'])?.toLowerCase() == 'cover');
    if (meta == null) return null;
    final id = (meta.Name != null ? meta.Content : meta.Attributes?['content'])
        ?.toLowerCase();
    if (id == null || id.isEmpty) return null;
    final item =
        items.firstWhereOrNull((item) => item.Id?.toLowerCase() == id);
    return item == null ? null : [item];
  }
}
