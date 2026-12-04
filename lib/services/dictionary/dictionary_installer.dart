import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'dictionary_pack.dart';

/// Why a download didn't finish.
class DictionaryInstallException implements Exception {
  const DictionaryInstallException(this.message);

  /// Plain words for the reader.
  final String message;

  @override
  String toString() => message;
}

/// Downloads a [DictionaryPack] into [directory], checks it against the
/// pack's checksum and unpacks it, without holding the file in memory.
///
/// Nothing is left behind if it fails or is cancelled: the download and
/// the unpacked file are written under temporary names and only renamed to
/// [DictionaryPack.fileName] once complete.
class DictionaryInstaller {
  DictionaryInstaller({
    required this.pack,
    required this.directory,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final DictionaryPack pack;
  final Directory directory;
  final http.Client _client;
  bool _cancelled = false;

  File get installedFile => File(p.join(directory.path, pack.fileName));

  /// Stops the download; [install] then throws.
  void cancel() {
    _cancelled = true;
    _client.close();
  }

  /// Downloads and unpacks the pack, reporting the fraction downloaded.
  Future<File> install({void Function(double progress)? onProgress}) async {
    final download = File('${installedFile.path}.gz.part');
    final unpacked = File('${installedFile.path}.part');
    try {
      await directory.create(recursive: true);
      final digest = await _download(download, onProgress);
      if (digest != pack.sha256) {
        throw const DictionaryInstallException(
          'The download was damaged. Try again.',
        );
      }
      await download
          .openRead()
          .transform(gzip.decoder)
          .pipe(unpacked.openWrite());
      _checkCancelled();
      final file = await unpacked.rename(installedFile.path);
      await _removeOtherEditions();
      return file;
    } on DictionaryInstallException {
      rethrow;
    } on SocketException {
      throw _cancelled
          ? const DictionaryInstallException('Download cancelled.')
          : const DictionaryInstallException(
              "Couldn't reach the download. Check your connection and try again.",
            );
    } on http.ClientException {
      throw _cancelled
          ? const DictionaryInstallException('Download cancelled.')
          : const DictionaryInstallException(
              "Couldn't reach the download. Check your connection and try again.",
            );
    } on FileSystemException {
      throw const DictionaryInstallException(
        "Couldn't save the dictionary. Check that there is free space.",
      );
    } catch (e) {
      // TLS failures (a wrong clock, a captive portal), a bad gzip stream.
      if (_cancelled) {
        throw const DictionaryInstallException('Download cancelled.');
      }
      debugPrint('Dictionary download failed: $e');
      throw const DictionaryInstallException(
        "Couldn't download the dictionary. Try again.",
      );
    } finally {
      _client.close();
      for (final f in [download, unpacked]) {
        try {
          if (await f.exists()) await f.delete();
        } on FileSystemException {
          // Left for the next download to overwrite.
        }
      }
    }
  }

  Future<String> _download(
    File target,
    void Function(double progress)? onProgress,
  ) async {
    final response = await _client.send(
      http.Request('GET', Uri.parse(pack.url)),
    );
    if (response.statusCode != 200) {
      throw DictionaryInstallException(
        'The download is unavailable right now (error ${response.statusCode}).',
      );
    }
    final total = response.contentLength ?? pack.downloadBytes;
    final sink = target.openWrite();
    final hashOutput = _DigestSink();
    final hasher = sha256.startChunkedConversion(hashOutput);
    var received = 0;
    try {
      await for (final chunk in response.stream) {
        _checkCancelled();
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        onProgress?.call(total > 0 ? (received / total).clamp(0, 1) : 0);
      }
    } finally {
      await sink.close();
    }
    _checkCancelled();
    hasher.close();
    return hashOutput.value.toString();
  }

  void _checkCancelled() {
    if (_cancelled) {
      throw const DictionaryInstallException('Download cancelled.');
    }
  }

  /// Older editions of this pack, replaced by the new one.
  Future<void> _removeOtherEditions() async {
    final prefix = 'yomu-dictionary-${pack.id}-';
    await for (final entity in directory.list()) {
      final name = p.basename(entity.path);
      if (entity is File &&
          name.startsWith(prefix) &&
          name != pack.fileName) {
        await entity.delete();
      }
    }
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
