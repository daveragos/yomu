import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../components/desktop/adaptive_sheet.dart';
import '../../../core/breakpoints.dart';
import '../../../core/yomu_colors.dart';
import '../../../providers/dictionary_provider.dart';
import '../../../services/dictionary/dictionary_database.dart';
import '../../../services/dictionary/dictionary_pack.dart';
import '../../../services/system_dictionary.dart';

/// Looks [word] up where the reader chose in Settings: Yomu's own
/// definition sheet, or the system dictionary / another app.
///
/// [background] is the sheet's colour, so it matches the reader's menus.
Future<void> lookUpWord(
  BuildContext context,
  WidgetRef ref,
  String word, {
  Color? background,
}) async {
  final notifier = ref.read(dictionaryProvider.notifier);
  await notifier.ready;
  if (!context.mounted) return;
  if (ref.read(dictionaryProvider).lookupSource == LookupSource.system) {
    await SystemDictionary.lookUpElsewhere(word);
    return;
  }
  await showAdaptiveSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => DefinitionSheet(word: word, background: background),
  );
}

/// A word's definitions from the downloaded dictionary, or, until it is
/// downloaded, the offer to download it.
class DefinitionSheet extends ConsumerStatefulWidget {
  const DefinitionSheet({super.key, required this.word, this.background});

  final String word;
  final Color? background;

  @override
  ConsumerState<DefinitionSheet> createState() => _DefinitionSheetState();
}

class _DefinitionSheetState extends ConsumerState<DefinitionSheet> {
  Future<List<DictionaryHeadword>>? _results;
  int _selected = 0;
  final _expanded = <int>{};

  /// The word as the dictionary sees it, for headings.
  String get _plainWord {
    final clean = cleanLookupText(widget.word);
    return clean.isEmpty ? widget.word.trim() : clean;
  }

  Future<void> _openElsewhere() async {
    Navigator.of(context).pop();
    await SystemDictionary.lookUpElsewhere(widget.word.trim());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.yomu;
    final dictionary = ref.watch(dictionaryProvider);
    if (dictionary.isInstalled) {
      _results ??= ref.read(dictionaryProvider.notifier).lookUp(widget.word);
    } else {
      _results = null;
    }

    final maxHeight =
        MediaQuery.sizeOf(context).height *
        (Breakpoints.isWide(context) ? 0.85 : 0.75);

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: widget.background ?? colors.surfaceRaised,
        borderRadius: Breakpoints.isWide(context)
            ? BorderRadius.circular(24)
            : const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: SheetHandle(margin: EdgeInsets.only(top: 12))),
            Flexible(
              child: switch (dictionary.status) {
                DictionaryStatus.checking => _loading(colors),
                DictionaryStatus.installed => _definitions(colors),
                _ => _offer(colors, dictionary),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _loading(YomuColors colors) => Padding(
    padding: const EdgeInsets.all(40),
    child: Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2, color: colors.accent),
      ),
    ),
  );

  Widget _heading(YomuColors colors, String word, {String? ipa}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            word,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
          if (ipa != null) ...[
            const SizedBox(height: 4),
            Text(
              '/$ipa/',
              style: TextStyle(color: colors.textSecondary, fontSize: 15),
            ),
          ],
        ],
      ),
    );
  }

  // Not downloaded yet, or downloading.

  Widget _offer(YomuColors colors, DictionaryState dictionary) {
    final pack = ref.read(dictionaryProvider.notifier).pack;
    final size = formatMegabytes(pack.downloadBytes);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(colors, _plainWord),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Download the ${pack.language} dictionary once to read '
                  'definitions right here, even offline.',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 15,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '$size download · ${pack.source}',
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                ),
                if (dictionary.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    dictionary.error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (dictionary.isDownloading)
                  DictionaryProgress(
                    progress: dictionary.progress,
                    totalBytes: pack.downloadBytes,
                    onCancel: ref
                        .read(dictionaryProvider.notifier)
                        .cancelDownload,
                  )
                else
                  SizedBox(
                    height: 50,
                    child: ElevatedButton(
                      onPressed: () =>
                          ref.read(dictionaryProvider.notifier).download(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.accent,
                        foregroundColor: colors.onAccent,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text('Download dictionary ($size)'),
                    ),
                  ),
                const SizedBox(height: 8),
                _elsewhereButton(colors),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _elsewhereButton(YomuColors colors) => TextButton.icon(
    onPressed: _openElsewhere,
    icon: Icon(Icons.open_in_new_rounded, size: 18, color: colors.textSecondary),
    label: Text(
      'Open in ${SystemDictionary.label.toLowerCase()}',
      style: TextStyle(color: colors.textSecondary),
    ),
  );

  // Installed.

  Widget _definitions(YomuColors colors) {
    return FutureBuilder<List<DictionaryHeadword>>(
      future: _results,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _loading(colors);
        }
        if (snapshot.hasError) {
          debugPrint('Dictionary lookup failed: ${snapshot.error}');
          return _readError(colors);
        }
        final headwords = snapshot.data ?? const [];
        if (headwords.isEmpty) return _notFound(colors);
        final selected = _selected.clamp(0, headwords.length - 1);
        final headword = headwords[selected];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _heading(colors, headword.word, ipa: headword.ipa),
            if (headwords.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < headwords.length; i++)
                      _HeadwordChip(
                        label: headwords[i].word,
                        selected: i == selected,
                        onTap: () => setState(() {
                          _selected = i;
                          _expanded.clear();
                        }),
                      ),
                  ],
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < headword.entries.length; i++)
                      _entry(colors, i, headword.entries[i]),
                  ],
                ),
              ),
            ),
            _footer(colors),
          ],
        );
      },
    );
  }

  /// Meanings shown before "Show all".
  static const _collapsedSenses = 3;

  Widget _entry(YomuColors colors, int index, DictionaryEntry entry) {
    final expanded = _expanded.contains(index);
    final senses = expanded
        ? entry.senses
        : entry.senses.take(_collapsedSenses).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            entry.partOfSpeechLabel,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 14,
              fontStyle: FontStyle.italic,
            ),
          ),
          for (var i = 0; i < senses.length; i++)
            _sense(colors, i + 1, senses[i]),
          if (entry.senses.length > _collapsedSenses)
            TextButton(
              onPressed: () => setState(() {
                expanded ? _expanded.remove(index) : _expanded.add(index);
              }),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 0),
                foregroundColor: colors.accent,
              ),
              child: Text(
                expanded
                    ? 'Show fewer'
                    : 'Show all ${entry.senses.length} meanings',
              ),
            ),
        ],
      ),
    );
  }

  Widget _sense(YomuColors colors, int number, DictionarySense sense) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            child: Text(
              '$number.',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 15,
                height: 1.45,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sense.definition,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 15,
                    height: 1.45,
                  ),
                ),
                for (final example in sense.examples.take(2))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '“$example”',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 14,
                        height: 1.4,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                if (sense.synonyms.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Also: ${sense.synonyms.take(5).join(', ')}',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _notFound(YomuColors colors) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(colors, _plainWord),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text(
              'This word isn’t in the dictionary. Names and very new words '
              'often aren’t.',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 15,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 8),
          _footer(colors),
        ],
      ),
    );
  }

  Widget _readError(YomuColors colors) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(colors, _plainWord),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text(
              'Couldn’t read the dictionary just now.',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 15,
                height: 1.45,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 24, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _results = null),
                style: TextButton.styleFrom(foregroundColor: colors.accent),
                child: const Text('Try again'),
              ),
            ),
          ),
          _footer(colors),
        ],
      ),
    );
  }

  Widget _footer(YomuColors colors) {
    final pack = ref.read(dictionaryProvider.notifier).pack;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _elsewhereButton(colors),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(
              'Definitions from ${pack.source}, ${pack.license}',
              style: TextStyle(color: colors.tint(0.4), fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

/// A headword to switch to, when a word could be more than one ("running"
/// or "run").
class _HeadwordChip extends StatelessWidget {
  const _HeadwordChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.yomu;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? colors.accent : colors.outline,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? colors.textPrimary : colors.textSecondary,
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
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
