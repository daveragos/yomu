import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/yomu_colors.dart';
import '../providers/dictionary_provider.dart';
import '../services/dictionary/dictionary_pack.dart';

/// One downloadable dictionary to choose: its name, what it is like, its
/// size, and Download, the download's progress, or that it is in use. The
/// definition sheet and Settings both list [DictionaryPack.all] with it.
class DictionaryPackTile extends ConsumerWidget {
  const DictionaryPackTile({super.key, required this.pack, this.onRemove});

  final DictionaryPack pack;

  /// Shown as Remove on the installed dictionary; none when null.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.yomu;
    final state = ref.watch(dictionaryProvider);
    final notifier = ref.read(dictionaryProvider.notifier);
    final installed = state.installed == pack;
    final downloading = state.downloading == pack;

    final String size;
    if (installed) {
      size = 'In use · ${formatMegabytes(pack.installedBytes)} on this device';
    } else if (state.isInstalled) {
      size =
          '${formatMegabytes(pack.downloadBytes)} download · replaces '
          '${state.installed!.name}';
    } else {
      size = '${formatMegabytes(pack.downloadBytes)} download';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: installed ? colors.accent : colors.outline,
          width: installed ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pack.name,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      pack.summary,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      size,
                      style: TextStyle(color: colors.tint(0.5), fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (installed && onRemove != null)
                TextButton(
                  onPressed: onRemove,
                  style: TextButton.styleFrom(
                    foregroundColor: colors.textSecondary,
                  ),
                  child: const Text('Remove'),
                )
              else if (!installed && !downloading)
                IconButton(
                  tooltip: 'Download ${pack.name}',
                  // One download at a time.
                  onPressed: state.isDownloading || state.checking
                      ? null
                      : () => notifier.download(pack),
                  icon: Icon(
                    Icons.download_rounded,
                    color: state.isDownloading
                        ? colors.tint(0.24)
                        : colors.accent,
                  ),
                ),
            ],
          ),
          if (downloading) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: DictionaryProgress(
                progress: state.progress,
                totalBytes: pack.downloadBytes,
                onCancel: notifier.cancelDownload,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Download progress with a cancel button; also used in Settings.
class DictionaryProgress extends StatelessWidget {
  const DictionaryProgress({
    super.key,
    required this.progress,
    required this.totalBytes,
    required this.onCancel,
  });

  final double progress;
  final int totalBytes;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.yomu;
    final done = (progress * totalBytes).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: progress > 0 ? progress : null,
            minHeight: 6,
            color: colors.accent,
            backgroundColor: colors.tint(0.1),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                progress >= 1
                    ? 'Installing…'
                    : 'Downloading… ${formatMegabytes(done)} of '
                          '${formatMegabytes(totalBytes)}',
                style: TextStyle(color: colors.textSecondary, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: progress >= 1 ? null : onCancel,
              style: TextButton.styleFrom(
                foregroundColor: colors.textPrimary,
              ),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ],
    );
  }
}
