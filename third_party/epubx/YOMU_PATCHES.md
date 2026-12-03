# epubx, vendored for Yomu

`lib/`, `LICENSE` and `pubspec.yaml` are upstream
[rbcprolabs/epubx.dart](https://github.com/rbcprolabs/epubx.dart) at commit
`1c0347b20c9123866bff760f8571ec50fefb037d` (unreleased 4.0.1, which moves to
`image` 4 as pdfrx 2.12 requires), with the patches below.

## Patches

- `lib/src/utils/zip_path_utils.dart`: `combine` resolved `.`/`..` with
  `Uri.parse(path).normalizePath().path`, which percent-encodes the path.
  Books whose files have spaces or non-ASCII characters in their names then
  failed to open ("file OPS/images/Screen%20shot….png not found in
  archive"). `normalize` now resolves the segments without encoding.
- `lib/src/readers/book_cover_reader.dart`: the cover was found only through
  an EPUB 2 `<meta name="cover">`, and the EPUB 3 metadata reader keeps that
  tag's name and content only in `Attributes`, so EPUB 3 books (Standard
  Ebooks, most new ones) imported without a cover. The reader now also takes
  the manifest item with `properties="cover-image"`, reads the meta tag from
  either place, and returns null instead of throwing when a named cover is
  missing or can't be decoded, which used to fail the whole book.
- `lib/src/epub_reader.dart`: `readBook` decodes the cover only when called
  with `readCover: true`. The reader (epub_view) never uses it, and decoding
  a full-size cover each time a book opened cost time and memory.

When upstream fixes these, point `dependency_overrides` in the app's
`pubspec.yaml` back at it and delete this folder.
