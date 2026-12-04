import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/yomu_colors.dart';
import '../providers/dictionary_provider.dart';
import '../screens/reading/widgets/definition_sheet.dart'
    show DictionaryProgress;
import '../services/dictionary/dictionary_pack.dart';
import '../services/system_dictionary.dart';
import 'glass_container.dart';
import 'segmented_choice.dart';

/// Settings: where looked-up words open, and the downloadable dictionary.
class DictionarySettingsCard extends ConsumerWidget {
  const DictionarySettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.yomu;
    final dictionary = ref.watch(dictionaryProvider);
    final notifier = ref.read(dictionaryProvider.notifier);
    final pack = notifier.pack;

    final String status;
    if (dictionary.isInstalled) {
      status = 'Downloaded · ${formatMegabytes(pack.installedBytes)} on this device';
    } else if (dictionary.isDownloading) {
      status = 'Downloading';
    } else {
      status = 'Not downloaded · ${formatMegabytes(pack.downloadBytes)}';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: GlassContainer(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Look up words in',
              style: TextStyle(color: colors.textPrimary, fontSize: 16),
            ),
            const SizedBox(height: 2),
            Text(
              'Yomu’s dictionary shows definitions without leaving the book.',
              style: TextStyle(color: colors.tint(0.5), fontSize: 12),
            ),
            const SizedBox(height: 14),
            SegmentedChoice<LookupSource>(
              selected: dictionary.lookupSource,
              onSelected: notifier.setLookupSource,
              options: [
                const SegmentedChoiceOption(
                  value: LookupSource.yomu,
                  label: 'Yomu dictionary',
                  icon: Icons.menu_book_rounded,
                ),
                SegmentedChoiceOption(
                  value: LookupSource.system,
                  label: SystemDictionary.label,
                  icon: Icons.open_in_new_rounded,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Divider(color: colors.tint(0.1), height: 1),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${pack.language} dictionary',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        status,
                        style: TextStyle(color: colors.tint(0.5), fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (dictionary.isInstalled)
                  TextButton(
                    onPressed: () => _confirmRemove(context, notifier),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                    ),
                    child: const Text('Remove'),
                  )
                else if (!dictionary.isDownloading &&
                    dictionary.status != DictionaryStatus.checking)
                  OutlinedButton.icon(
                    onPressed: notifier.download,
                    icon: Icon(
                      Icons.download_rounded,
                      size: 18,
                      color: colors.accent,
                    ),
                    label: const Text('Download'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: colors.outline),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
              ],
            ),
            if (dictionary.isDownloading) ...[
              const SizedBox(height: 12),
              DictionaryProgress(
                progress: dictionary.progress,
                totalBytes: pack.downloadBytes,
                onCancel: notifier.cancelDownload,
              ),
            ],
            if (dictionary.error != null) ...[
              const SizedBox(height: 10),
              Text(
                dictionary.error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Definitions from ${pack.source}, ${pack.license}.',
              style: TextStyle(color: colors.tint(0.4), fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRemove(
    BuildContext context,
    DictionaryNotifier notifier,
  ) async {
    final colors = context.yomu;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: colors.surface,
        title: Text(
          'Remove the dictionary?',
          style: TextStyle(color: colors.textPrimary),
        ),
        content: Text(
          'This frees ${formatMegabytes(notifier.pack.installedBytes)}. '
          'You can download it again any time.',
          style: TextStyle(color: colors.tint(0.70)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancel', style: TextStyle(color: colors.tint(0.60))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Remove', style: TextStyle(color: colors.textPrimary)),
          ),
        ],
      ),
    );
    if (confirm == true) await notifier.remove();
  }
}
