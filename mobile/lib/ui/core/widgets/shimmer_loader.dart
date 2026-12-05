import 'package:flutter/material.dart';

/// Smooth sweeping-gradient shimmer skeleton box for active metric loading states.
/// Supports both dark hero surfaces ([onDark] = true) and light cards.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({
    super.key,
    required this.width,
    required this.height,
    this.borderRadius = 8.0,
    this.onDark = false,
  });

  final double width;
  final double height;
  final double borderRadius;
  final bool onDark;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = widget.onDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFFE5ECE6);
    final highlightColor = widget.onDark
        ? Colors.white.withValues(alpha: 0.34)
        : const Color(0xFFF6FAF6);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final slide = (_controller.value * 2.4) - 1.2;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: LinearGradient(
              begin: Alignment(slide - 0.8, 0),
              end: Alignment(slide + 0.8, 0),
              colors: [baseColor, highlightColor, baseColor],
              stops: const [0.1, 0.5, 0.9],
            ),
          ),
        );
      },
    );
  }
}

/// Compact animated pill badge indicating live metric hydration.
class ShimmerStatusBadge extends StatefulWidget {
  const ShimmerStatusBadge({
    super.key,
    this.label = 'Loading metrics...',
    this.onDark = true,
  });

  final String label;
  final bool onDark;

  @override
  State<ShimmerStatusBadge> createState() => _ShimmerStatusBadgeState();
}

class _ShimmerStatusBadgeState extends State<ShimmerStatusBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.onDark
        ? Colors.white.withValues(alpha: 0.16)
        : const Color(0xFFEAF3EC);
    final fg = widget.onDark ? Colors.white : const Color(0xFF0F3D24);
    final dot = widget.onDark ? const Color(0xFF86EFAC) : const Color(0xFF16A34A);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: Tween<double>(begin: 0.35, end: 1.0).animate(_pulse),
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dot,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            widget.label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated 6-column skeleton chart shown while 6-month cashflow is loading.
class ShimmerBarChartPlaceholder extends StatelessWidget {
  const ShimmerBarChartPlaceholder({super.key});

  static const _barHeights = [48.0, 76.0, 62.0, 96.0, 70.0, 112.0];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 152,
      child: Column(
        children: [
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final h in _barHeights)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      ShimmerBox(width: 10, height: h, borderRadius: 4),
                      const SizedBox(width: 3),
                      ShimmerBox(width: 10, height: h * 0.55, borderRadius: 4),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              ShimmerBox(width: 24, height: 10, borderRadius: 4),
              ShimmerBox(width: 24, height: 10, borderRadius: 4),
              ShimmerBox(width: 24, height: 10, borderRadius: 4),
              ShimmerBox(width: 24, height: 10, borderRadius: 4),
              ShimmerBox(width: 24, height: 10, borderRadius: 4),
              ShimmerBox(width: 24, height: 10, borderRadius: 4),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact animated skeleton rows for Top Clients or Recent Invoices while loading.
class ShimmerListPlaceholder extends StatelessWidget {
  const ShimmerListPlaceholder({
    super.key,
    this.rows = 3,
    this.showAvatar = false,
  });

  final int rows;
  final bool showAvatar;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < rows; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == rows - 1 ? 4 : 12),
            child: Row(
              children: [
                if (showAvatar) ...[
                  const ShimmerBox(width: 36, height: 36, borderRadius: 18),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShimmerBox(
                        width: i.isEven ? 150 : 125,
                        height: 13,
                        borderRadius: 6,
                      ),
                      const SizedBox(height: 6),
                      ShimmerBox(
                        width: i.isEven ? 95 : 115,
                        height: 10,
                        borderRadius: 5,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const ShimmerBox(width: 74, height: 14, borderRadius: 6),
              ],
            ),
          ),
      ],
    );
  }
}
