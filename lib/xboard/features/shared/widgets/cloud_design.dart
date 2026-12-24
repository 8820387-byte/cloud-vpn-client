import 'package:flutter/material.dart';
import 'cloud_glass.dart';
import 'cloud_sheet.dart';

/// The customer-facing screens share a palette. Leave other routes and the
/// user's brightness, fonts, accessibility overrides and locale intact.
ThemeData cloudTheme(ThemeData base) {
  final night = base.brightness == Brightness.dark;
  final background = Color(night ? 0xff080b15 : 0xfff3f6fc);
  final panel = Color(night ? 0xff151927 : 0xffffffff);
  final layer = Color(night ? 0xff22273b : 0xffe9edf7);
  final accent = Color(night ? 0xffbac5ff : 0xff3e48c4);
  final accentInk = Color(night ? 0xff101634 : 0xffffffff);
  final soft = Color(night ? 0xff292e51 : 0xffe6eaff);
  final line = Color(night ? 0xff292f42 : 0xffdfe4f1);
  final ink = Color(night ? 0xfff3f5ff : 0xff121933);
  final muted = Color(night ? 0xffabb5d0 : 0xff566380);
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xff5659cc),
    brightness: base.brightness,
  ).copyWith(
    primary: accent,
    onPrimary: accentInk,
    primaryContainer: soft,
    onPrimaryContainer: accent,
    surface: background,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainer: background,
    surfaceContainerLow: panel,
    surfaceContainerHigh: layer,
    surfaceContainerHighest: layer,
    outlineVariant: line,
    surfaceTint: Colors.transparent,
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    cardColor: panel,
    dividerColor: line,
    canvasColor: background,
    textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
    iconTheme: base.iconTheme.copyWith(color: ink),
    cardTheme: CardThemeData(
      color: panel,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: line, width: .7),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: accent,
      textColor: ink,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      titleTextStyle: base.textTheme.bodyLarge?.copyWith(
        color: ink,
        fontWeight: FontWeight.w500,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: const StadiumBorder(),
        textStyle: base.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    dividerTheme: DividerThemeData(color: line, thickness: .7, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: panel,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: line),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: background,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      height: 68,
      indicatorColor: soft,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          size: 23,
          color: s.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => base.textTheme.labelMedium!.copyWith(
          fontSize: 12,
          color: s.contains(WidgetState.selected) ? accent : muted,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
    ),
  );
}

class CloudBrand extends StatelessWidget {
  const CloudBrand({super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 20),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Image.asset(
                  'assets/images/icon.png',
                  width: 26,
                  height: 26,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                '跃连 VPN',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.4,
                ),
              ),
            ],
          ),
        ),
      );
}

class CloudSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  const CloudSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Material(
      color: c.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: c.outlineVariant, width: .7),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Labeled segments keep a visible selected state even without color.
class CloudSegments extends StatelessWidget {
  final List<String> labels;
  final List<IconData>? icons;
  final int active;
  final ValueChanged<int> onChange;
  const CloudSegments({
    super.key,
    required this.labels,
    this.icons,
    required this.active,
    required this.onChange,
  });
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final night = c.brightness == Brightness.dark;
    final glass = icons != null;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(19),
        color: c.surfaceContainerHigh,
        gradient: glass
            ? LinearGradient(
                colors: night
                    ? const [Color(0xff1d2b4b), Color(0xff1e213b)]
                    : const [Color(0xffdce9ff), Color(0xffe6e7fc)])
            : null,
        border: glass
            ? Border.all(
                color: Colors.white.withValues(alpha: night ? .12 : .78))
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (int i = 0; i < labels.length; i++)
              Expanded(
                child: Semantics(
                  selected: active == i,
                  button: true,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    decoration: BoxDecoration(
                      color: active == i
                          ? c.surfaceContainerLow
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(15),
                      gradient: glass && active == i
                          ? LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: night
                                  ? const [Color(0xff435794), Color(0xff343571)]
                                  : const [Colors.white, Color(0xfff3faff)])
                          : null,
                      border: glass && active == i
                          ? Border.all(
                              color: Colors.white
                                  .withValues(alpha: night ? .29 : 1))
                          : null,
                      boxShadow: active != i
                          ? null
                          : [
                              const BoxShadow(
                                color: Color(0x0e162446),
                                blurRadius: 5,
                                offset: Offset(0, 2),
                              ),
                            ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(15),
                        onTap: () => onChange(i),
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 8,
                          ),
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (icons != null) ...[
                                Icon(
                                  icons![i],
                                  size: 18,
                                  color: active == i
                                      ? (glass && night
                                          ? Colors.white
                                          : c.primary)
                                      : c.onSurfaceVariant,
                                ),
                                const SizedBox(width: 5),
                              ],
                              Flexible(
                                child: Text(
                                  labels[i],
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    height: 1.3,
                                    fontSize: 14,
                                    fontWeight: active == i
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active == i
                                        ? (glass && night
                                            ? Colors.white
                                            : c.primary)
                                        : c.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class CloudHorizon extends StatelessWidget {
  final String title, subtitle;
  final IconData icon;
  const CloudHorizon({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon = Icons.person_outline_rounded,
  });
  @override
  Widget build(BuildContext context) => Container(
        clipBehavior: Clip.antiAlias,
        constraints: const BoxConstraints(minHeight: 135),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(23),
          color: const Color(0xff101632),
          image: const DecorationImage(
            image: AssetImage('assets/images/cloud_horizon.webp'),
            fit: BoxFit.cover,
            alignment: Alignment.centerRight,
          ),
        ),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Color(0x9c060928),
                Color(0x55060928),
                Colors.transparent
              ],
              stops: [0, .55, 1],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 18, 21),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: const Color(0xffc6d2ff), size: 24),
                const SizedBox(height: 14),
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.35,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xffe2e8ff),
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class CloudPlanTile extends StatelessWidget {
  final String name, price, period, traffic, speed;
  final String? unit, art;
  final bool recommended;
  final VoidCallback onOpen;
  const CloudPlanTile({
    super.key,
    required this.name,
    required this.price,
    required this.period,
    required this.traffic,
    required this.speed,
    required this.unit,
    required this.recommended,
    required this.onOpen,
    this.art,
  });
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final small = TextStyle(
      fontSize: 14,
      height: 1.5,
      color: c.onSurfaceVariant,
    );
    return Semantics(
      button: true,
      child: Material(
        color: recommended ? c.primaryContainer : c.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: recommended ? c.primary : c.outlineVariant,
            width: recommended ? 1.6 : .7,
          ),
        ),
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TripArt(art, icon: Icons.shopping_bag_outlined, size: 58),
                    const Spacer(),
                    if (recommended)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: c.primary,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '推荐',
                          style: TextStyle(
                            color: c.onPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 17,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(traffic, style: small),
                Text('$period · $speed', style: small),
                const SizedBox(height: 8),
                Text(
                  price,
                  style: const TextStyle(
                    fontSize: 28,
                    height: 1.2,
                    letterSpacing: -.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (unit != null)
                  Text(unit!, style: small.copyWith(fontSize: 13)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Two cards per row on a phone, more on wide windows, one with large text.
/// Cards in the same row share a height.
class CloudPlanGrid extends StatelessWidget {
  final List<Widget> children;
  const CloudPlanGrid({super.key, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns =
              ((box.maxWidth + 12) / (140 * scale + 12)).floor().clamp(1, 4);
          return Column(
            children: [
              for (var i = 0; i < children.length; i += columns)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var j = i; j < i + columns; j++) ...[
                          if (j > i) const SizedBox(width: 12),
                          Expanded(
                            child: j < children.length
                                ? children[j]
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );
}

class CloudUsage extends StatelessWidget {
  final String used, total, title, percentLabel;
  final String? validity;
  final double progress;
  final Widget refresh;
  const CloudUsage(
      {super.key,
      required this.title,
      required this.used,
      required this.total,
      required this.validity,
      required this.progress,
      required this.percentLabel,
      required this.refresh});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return CloudSurface(
        padding: const EdgeInsets.fromLTRB(18, 7, 14, 17),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(title,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600))),
            refresh
          ]),
          Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(used,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w600)),
                Text('/ $total', style: TextStyle(color: c.onSurfaceVariant)),
              ]),
          const SizedBox(height: 13),
          LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              borderRadius: BorderRadius.circular(5),
              backgroundColor: c.surfaceContainerHigh,
              color: progress >= .9
                  ? c.error
                  : progress >= .7
                      ? Colors.orange.shade400
                      : c.primary),
          const SizedBox(height: 12),
          Wrap(
              spacing: 14,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(percentLabel,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: c.onSurfaceVariant)),
                if (validity != null)
                  Text(validity!,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: c.onSurfaceVariant)),
              ])
        ]));
  }
}

class CloudExitSummary extends StatelessWidget {
  final String status, description;
  final bool matched, alert;
  const CloudExitSummary(
      {super.key,
      required this.status,
      required this.description,
      required this.matched,
      required this.alert});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final color = alert
        ? c.error
        : matched
            ? Color(c.brightness == Brightness.dark ? 0xff65e7c8 : 0xff006e54)
            : c.primary;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const CloudGlassIcon(identity: true, size: 28),
        const SizedBox(width: 7),
        const Expanded(
            child: Text('独享住宅 IP',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
        Flexible(
            child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                    color: color.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(20)),
                child: Text(status,
                    style: TextStyle(
                        fontSize: 12,
                        color: color,
                        fontWeight: FontWeight.w600)))),
        Icon(Icons.chevron_right_rounded, color: c.onSurfaceVariant),
      ]),
      if (description.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 7, right: 8),
            child: Text(description,
                style: TextStyle(fontSize: 13, color: c.onSurfaceVariant))),
      const SizedBox(height: 12),
      const Divider(endIndent: 8),
    ]);
  }
}
