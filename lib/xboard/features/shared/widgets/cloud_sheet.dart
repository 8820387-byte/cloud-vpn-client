import 'package:flutter/material.dart';
import 'cloud_design.dart';

/// Opens a panel from the bottom on phones; on wide windows it stays centred.
/// Dragging is off so a sheet that is busy can only close through [PopScope].
Future<T?> showCloudSheet<T>(BuildContext context, WidgetBuilder builder) {
  final theme = cloudTheme(Theme.of(context));
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    backgroundColor: theme.colorScheme.surface,
    clipBehavior: Clip.antiAlias,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) => Theme(
      data: theme,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Builder(builder: builder),
      ),
    ),
  );
}

class CloudSheetHeader extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final bool canClose;
  const CloudSheetHeader({
    super.key,
    required this.title,
    this.actions = const [],
    this.canClose = true,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 14, 10),
        child: Row(children: [
          Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 21, height: 1.3, fontWeight: FontWeight.w700))),
          ...actions,
          const SizedBox(width: 4),
          IconButton.filledTonal(
            tooltip: '关闭',
            style: IconButton.styleFrom(
              backgroundColor:
                  Theme.of(context).colorScheme.surfaceContainerHigh,
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: canClose ? () => Navigator.maybePop(context) : null,
            icon: const Icon(Icons.close_rounded, size: 21),
          ),
        ]),
      );
}

/// Decorative picture for a route or a plan. A missing file falls back to an
/// icon, so the row itself always stays usable.
class TripArt extends StatelessWidget {
  final String? name;
  final IconData icon;
  final double size;
  const TripArt(this.name,
      {super.key, this.icon = Icons.public_rounded, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(icon,
        size: size * .62, color: Theme.of(context).colorScheme.primary);
    return SizedBox.square(
      dimension: size,
      child: name == null
          ? Center(child: fallback)
          : Image.asset('assets/images/trip/$name.webp',
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) => Center(child: fallback)),
    );
  }
}
