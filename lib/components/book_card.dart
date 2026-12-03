import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../core/breakpoints.dart';
import '../core/constants.dart';
import '../core/yomu_colors.dart';
import '../components/glass_container.dart';
import 'desktop/hover_lift.dart';

import '../models/book_model.dart';

class BookCard extends StatefulWidget {
  final Book book;
  final VoidCallback? onTap;
  final Function(Offset)? onLongPress;
  final Function(Offset)? onMenuPressed;

  /// Right-click, with the pointer's global position (for placing a menu).
  final Function(Offset)? onSecondaryTap;
  final GlobalKey? menuKey;
  final bool isSelected;
  final bool selectionMode;

  const BookCard({
    super.key,
    required this.book,
    this.onTap,
    this.onLongPress,
    this.onMenuPressed,
    this.onSecondaryTap,
    this.menuKey,
    this.isSelected = false,
    this.selectionMode = false,
  });

  /// Padding inside the card, around the cover and the text.
  static const double padding = 8;

  static TextStyle? titleStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            height: 1.1,
          );

  static TextStyle? authorStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: context.yomu.textSecondary,
            fontSize: 12,
          );

  /// The height a card needs at [width]: the 2:3 cover, room for a
  /// two-line title and the author, measured at the reader's text size.
  /// A grid sized from this never cuts the text off, whatever the title.
  static double heightFor(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    double linesHeight(TextStyle? style, int lines) {
      final painter = TextPainter(
        text: TextSpan(
          text: List.filled(lines, 'Hg').join('\n'),
          style: style,
        ),
        maxLines: lines,
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final cover = (width - padding * 2) * 3 / 2;
    final text = linesHeight(titleStyle(context), 2) +
        2 +
        linesHeight(authorStyle(context), 1);
    // The menu button sits beside the text and can be the taller of the two.
    const menuButton = 18 + 4 * 2;
    // Two pixels for the card's hairline border, and four to spare for
    // names drawn in a taller fallback font (Ethiopic, CJK, emoji).
    return padding * 2 +
        cover +
        4 +
        (text > menuButton ? text : menuButton) +
        2 +
        4;
  }

  @override
  State<BookCard> createState() => _BookCardState();
}

class _BookCardState extends State<BookCard> {
  Offset _tapPosition = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final isWide = Breakpoints.isWide(context);
    final colors = context.yomu;
    // Phones never hover, so the lift only shows up with a pointer.
    return HoverLift(
      borderRadius: BorderRadius.circular(YomuConstants.borderRadius),
      child: GestureDetector(
      onTapDown: (details) {
        setState(() {
          _tapPosition = details.globalPosition;
        });
      },
      onTap: widget.onTap,
      onLongPress: () {
        if (widget.onLongPress != null) widget.onLongPress!(_tapPosition);
      },
      onSecondaryTapDown: widget.onSecondaryTap == null
          ? null
          : (details) => widget.onSecondaryTap!(details.globalPosition),
      child: GlassContainer(
        padding: const EdgeInsets.all(BookCard.padding),
        borderRadius: YomuConstants.borderRadius,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top: Book Cover (Fixed Aspect Ratio)
            AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  YomuConstants.borderRadius - 8,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    widget.book.coverPath.startsWith('http')
                        ? CachedNetworkImage(
                            imageUrl: widget.book.coverPath,
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            placeholder: (context, url) =>
                                Container(color: colors.surface),
                            errorWidget: (context, url, error) => Padding(
                              padding: const EdgeInsets.all(30.0),
                              child: Image.asset(
                                'assets/icon.png',
                                fit: BoxFit.contain,
                              ),
                            ),
                          )
                        : widget.book.coverPath.isNotEmpty
                        ? Image.file(
                            File(widget.book.coverPath),
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            errorBuilder: (context, error, stackTrace) =>
                                Padding(
                                  padding: const EdgeInsets.all(30.0),
                                  child: Image.asset(
                                    'assets/icon.png',
                                    fit: BoxFit.contain,
                                    alignment: Alignment.topCenter,
                                  ),
                                ),
                          )
                        : Padding(
                            padding: const EdgeInsets.all(30.0),
                            child: Image.asset(
                              'assets/icon.png',
                              fit: BoxFit.contain,
                              alignment: Alignment.topCenter,
                            ),
                          ),
                    // New Tag
                    if (widget.book.progress == 0)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accent,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'NEW',
                            style: TextStyle(
                              color: colors.onAccent,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    if (widget.book.isFavorite)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Icon(
                          Icons.favorite,
                          color: Colors.red,
                          size: 16,
                        ),
                      ),
                    // Bottom metadata strip. It sits on a dark scrim over
                    // the cover, so its text stays white in both appearances.
                    if (widget.book.progress > 0 && widget.book.progress < 1.0)
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            border: Border(
                              top: BorderSide(
                                color: Colors.white.withValues(alpha: 0.1),
                                width: 0.5,
                              ),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        1,
                                      ),
                                      child: LinearProgressIndicator(
                                        value: widget.book.progress,
                                        backgroundColor: Colors.white
                                            .withValues(alpha: 0.1),
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                              colors.accent,
                                            ),
                                        minHeight: 2,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${(widget.book.progress * 100).toStringAsFixed(0)}%',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 4,
                                runSpacing: 0,
                                children: [
                                  if (widget.book.totalPages > 0)
                                    Text(
                                      '${widget.book.filePath.toLowerCase().endsWith('.epub') ? 'Ch.' : 'Pg.'} ${widget.book.currentPage + 1}/${widget.book.totalPages}',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 9,
                                      ),
                                    ),
                                  if (widget.book.estimatedReadingMinutes >
                                      0)
                                    Text(
                                      '• ${_formatReadingTime(widget.book.estimatedReadingMinutes)}',
                                      style: const TextStyle(
                                        color: Colors.white60,
                                        fontSize: 9,
                                      ),
                                    ),
                                  if (widget.book.lastReadAt != null)
                                    Text(
                                      '• ${_formatLastRead(widget.book.lastReadAt!)}',
                                      style: const TextStyle(
                                        color: Colors.white38,
                                        fontSize: 8,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    // Selection Overlay
                    if (widget.selectionMode)
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            color: widget.isSelected
                                ? Colors.black45
                                : Colors.black26,
                          ),
                          child: Center(
                            child: Container(
                              decoration: BoxDecoration(
                                color: widget.isSelected
                                    ? colors.accent
                                    : Colors.white24,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                              ),
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                widget.isSelected ? Icons.check : Icons.add,
                                color: widget.isSelected
                                    ? colors.onAccent
                                    : Colors.white,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            // Middle: Title and Author
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: BookCard.titleStyle(context),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.book.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BookCard.authorStyle(context),
                      ),
                    ],
                  ),
                ),
                if (widget.onMenuPressed != null && !widget.selectionMode)
                  _withTooltip(isWide ? 'More options' : null, InkWell(
                    key: widget.menuKey,
                    onTapDown: (details) {
                      setState(() {
                        _tapPosition = details.globalPosition;
                      });
                    },
                    onTap: () => widget.onMenuPressed!(_tapPosition),
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.all(4.0),
                      child: Icon(
                        Icons.more_vert,
                        size: 18,
                        color: colors.textSecondary.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    ),
                  )),
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _withTooltip(String? message, Widget child) =>
      message == null ? child : Tooltip(message: message, child: child);

  String _formatReadingTime(int minutes) {
    if (minutes < 60) {
      return '~$minutes min left';
    } else if (minutes < 1440) {
      final hours = (minutes / 60).floor();
      final mins = minutes % 60;
      if (mins == 0) {
        return '~$hours hr left';
      }
      return '~$hours hr $mins min left';
    } else {
      final days = (minutes / 1440).floor();
      return '~$days day${days > 1 ? 's' : ''} left';
    }
  }

  String _formatLastRead(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inMinutes < 1) {
      return 'Just now';
    } else if (difference.inMinutes < 60) {
      return 'Read ${difference.inMinutes}m ago';
    } else if (difference.inHours < 24) {
      return 'Read ${difference.inHours}h ago';
    } else if (difference.inDays < 7) {
      return 'Read ${difference.inDays}d ago';
    } else {
      return 'Read on ${dateTime.day}/${dateTime.month}/${dateTime.year}';
    }
  }
}
