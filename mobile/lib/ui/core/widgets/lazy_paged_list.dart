import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Returns the bottom system navigation-bar inset (handling both 3-button and
/// gesture nav bars on Android edge-to-edge screens).
double bottomSafeInset(BuildContext context) {
  return math.max(
    MediaQuery.viewPaddingOf(context).bottom,
    MediaQuery.paddingOf(context).bottom,
  );
}

/// Safe bottom padding for `showModalBottomSheet` content so action buttons
/// never sit behind either the on-screen keyboard OR the phone navigation bar.
double modalSheetBottomPadding(BuildContext context, {double extra = 20}) {
  return math.max(
        MediaQuery.viewInsetsOf(context).bottom,
        bottomSafeInset(context),
      ) +
      extra;
}

/// App-wide virtualized lazy-loading list view.
///
/// Renders items in incremental chunks of [pageSize] wrapped in
/// [RepaintBoundary] widgets and automatically reveals the next chunk as the
/// user approaches the bottom of the scroll viewport (or taps "Load more").
class LazyPagedListView<T> extends StatefulWidget {
  const LazyPagedListView({
    super.key,
    required this.items,
    required this.itemBuilder,
    this.itemKey,
    this.pageSize = 25,
    this.loadMoreThreshold = 320.0,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 92),
    this.separatorHeight = 10.0,
    this.separatorBuilder,
    this.emptyWidget,
    this.resetKey,
    this.physics,
    this.itemLabel = 'items',
  });

  final List<T> items;
  final Widget Function(BuildContext context, T item, int index) itemBuilder;
  final Object Function(T item)? itemKey;
  final int pageSize;
  final double loadMoreThreshold;
  final EdgeInsetsGeometry padding;
  final double separatorHeight;
  final IndexedWidgetBuilder? separatorBuilder;
  final Widget? emptyWidget;

  /// When [resetKey] changes (e.g. search text or filter), the visible window
  /// resets cleanly back to the first [pageSize] items.
  final Object? resetKey;
  final ScrollPhysics? physics;
  final String itemLabel;

  @override
  State<LazyPagedListView<T>> createState() => _LazyPagedListViewState<T>();
}

class _LazyPagedListViewState<T> extends State<LazyPagedListView<T>> {
  late int _visibleLimit;

  @override
  void initState() {
    super.initState();
    _visibleLimit = widget.pageSize;
  }

  @override
  void didUpdateWidget(covariant LazyPagedListView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetKey != oldWidget.resetKey ||
        widget.pageSize != oldWidget.pageSize) {
      _visibleLimit = widget.pageSize;
    } else if (_visibleLimit < widget.pageSize) {
      _visibleLimit = widget.pageSize;
    }
  }

  void _loadMore() {
    if (_visibleLimit >= widget.items.length) return;
    setState(() {
      _visibleLimit = math.min(
        widget.items.length,
        _visibleLimit + widget.pageSize,
      );
    });
  }

  bool _handleScroll(ScrollNotification notification) {
    if (_visibleLimit >= widget.items.length) return false;
    if (notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      final metrics = notification.metrics;
      if (metrics.axis == Axis.vertical &&
          metrics.pixels >= metrics.maxScrollExtent - widget.loadMoreThreshold) {
        _loadMore();
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return widget.emptyWidget ?? const SizedBox.shrink();
    }

    final total = widget.items.length;
    final visibleCount = math.min(_visibleLimit, total);
    final hasMore = visibleCount < total;
    final resolvedPadding = widget.padding.resolve(Directionality.of(context));
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final effectivePadding = safeBottom > 0
        ? resolvedPadding.copyWith(bottom: resolvedPadding.bottom + safeBottom)
        : resolvedPadding;

    return NotificationListener<ScrollNotification>(
      onNotification: _handleScroll,
      child: ListView.separated(
        padding: effectivePadding,
        physics: widget.physics,
        itemCount: hasMore ? visibleCount + 1 : visibleCount,
        separatorBuilder: (context, index) {
          if (widget.separatorBuilder != null) {
            return widget.separatorBuilder!(context, index);
          }
          return SizedBox(height: widget.separatorHeight);
        },
        itemBuilder: (context, index) {
          if (index >= visibleCount) {
            return LazyLoadMoreFooter(
              visibleCount: visibleCount,
              totalCount: total,
              itemLabel: widget.itemLabel,
              onLoadMore: _loadMore,
            );
          }
          final item = widget.items[index];
          final key = widget.itemKey != null ? ValueKey(widget.itemKey!(item)) : null;
          return RepaintBoundary(
            key: key,
            child: widget.itemBuilder(context, item, index),
          );
        },
      ),
    );
  }
}

/// Reusable subtle footer shown at the bottom of a lazily paginated list/section.
class LazyLoadMoreFooter extends StatelessWidget {
  const LazyLoadMoreFooter({
    super.key,
    required this.visibleCount,
    required this.totalCount,
    required this.onLoadMore,
    this.itemLabel = 'items',
  });

  final int visibleCount;
  final int totalCount;
  final VoidCallback onLoadMore;
  final String itemLabel;

  @override
  Widget build(BuildContext context) {
    final remaining = math.max(0, totalCount - visibleCount);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: OutlinedButton.icon(
          onPressed: onLoadMore,
          style: OutlinedButton.styleFrom(
            foregroundColor: AppTheme.forestGreenDeep,
            side: BorderSide(
              color: AppTheme.forestGreen.withValues(alpha: 0.3),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          icon: const Icon(Icons.expand_more, size: 18),
          label: Text(
            'Showing $visibleCount of $totalCount $itemLabel · Load $remaining more',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
