import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:epubx/epubx.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A minimal EPUB with one chapter and a 4×6 cover image, declared the way
/// [opfVersion] books declare it.
Uint8List buildEpub({
  required String opfVersion,
  required String coverMeta,
  required String coverItemProperties,
  bool includeCoverFile = true,
  List<int>? coverBytes,
}) {
  final cover = coverBytes ?? img.encodePng(img.Image(width: 4, height: 6));
  final archive = Archive()
    ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
    ..addFile(
      ArchiveFile.string(
        'META-INF/container.xml',
        '<?xml version="1.0"?>'
            '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="OPS/content.opf" '
            'media-type="application/oebps-package+xml"/></rootfiles>'
            '</container>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'OPS/content.opf',
        '<?xml version="1.0"?>'
            '<package xmlns="http://www.idpf.org/2007/opf" version="$opfVersion" '
            'unique-identifier="id">'
            '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
            '<dc:title>Covers</dc:title><dc:identifier id="id">x</dc:identifier>'
            '$coverMeta'
            '</metadata>'
            '<manifest>'
            '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
            '<item id="ch" href="ch.xhtml" media-type="application/xhtml+xml"/>'
            '${opfVersion.startsWith('3') ? '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>' : ''}'
            '<item id="cover.png" href="images/cover.png" media-type="image/png" '
            '$coverItemProperties/>'
            '</manifest>'
            '<spine toc="ncx"><itemref idref="ch"/></spine>'
            '</package>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'OPS/toc.ncx',
        '<?xml version="1.0"?>'
            '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
            '<head/><docTitle><text>Covers</text></docTitle><navMap>'
            '<navPoint id="p1" playOrder="1"><navLabel><text>One</text></navLabel>'
            '<content src="ch.xhtml"/></navPoint>'
            '</navMap></ncx>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'OPS/nav.xhtml',
        '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
            '<head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="ch.xhtml">One</a></li></ol></nav></body></html>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'OPS/ch.xhtml',
        '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Hi</p></body></html>',
      ),
    );
  if (includeCoverFile) {
    archive.addFile(ArchiveFile('OPS/images/cover.png', cover.length, cover));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test('an EPUB 3 cover marked cover-image is found', () async {
    final book = await EpubReader.readBook(readCover: true, buildEpub(
      opfVersion: '3.0',
      coverMeta: '',
      coverItemProperties: 'properties="cover-image"',
    ));
    expect(book.CoverImage?.width, 4);
    expect(book.CoverImage?.height, 6);
  });

  test('an EPUB 3 book with only the EPUB 2 cover meta is found', () async {
    // How Standard Ebooks declares it: both, but the meta is parsed by the
    // EPUB 3 metadata reader.
    final book = await EpubReader.readBook(readCover: true, buildEpub(
      opfVersion: '3.0',
      coverMeta: '<meta name="cover" content="cover.png"/>',
      coverItemProperties: '',
    ));
    expect(book.CoverImage?.width, 4);
  });

  test('an EPUB 2 cover meta is still found', () async {
    final book = await EpubReader.readBook(readCover: true, buildEpub(
      opfVersion: '2.0',
      coverMeta: '<meta name="cover" content="cover.png"/>',
      coverItemProperties: '',
    ));
    expect(book.CoverImage?.width, 4);
  });

  test('a cover that is named but missing leaves the book without one',
      () async {
    final book = await EpubReader.readBook(readCover: true, buildEpub(
      opfVersion: '2.0',
      coverMeta: '<meta name="cover" content="no-such-id"/>',
      coverItemProperties: '',
    ));
    expect(book.Title, 'Covers');
    expect(book.CoverImage, isNull);
  });

  test('a cover image that cannot be decoded leaves the book readable',
      () async {
    final book = await EpubReader.readBook(readCover: true, buildEpub(
      opfVersion: '3.0',
      coverMeta: '',
      coverItemProperties: 'properties="cover-image"',
      coverBytes: [0x89, 0x50, 0x4E, 0x47, 1, 2, 3],
    ));
    expect(book.Title, 'Covers');
    expect(book.CoverImage, isNull);
  });

  test('the cover is only decoded when asked for', () async {
    final book = await EpubReader.readBook(buildEpub(
      opfVersion: '3.0',
      coverMeta: '',
      coverItemProperties: 'properties="cover-image"',
    ));
    expect(book.CoverImage, isNull);
  });
}
