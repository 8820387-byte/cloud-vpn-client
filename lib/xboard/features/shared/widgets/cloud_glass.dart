import 'package:fl_clash/widgets/text.dart';
import 'package:flutter/material.dart';

/// Optical edges and reflected light painted locally on the otherwise flat
/// home background. No backdrop readback or continuously running animation.
class CloudGlassCard extends StatelessWidget {
  final Widget child;
  final bool identity;

  const CloudGlassCard({super.key, required this.child, this.identity = false});

  @override
  Widget build(BuildContext context) {
    final night = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(24);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            offset: const Offset(0, 6),
            blurRadius: 14,
            spreadRadius: -5,
            color: Color(night ? 0x55000000 : 0x335162ba),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: CustomPaint(
          painter: _GlassLight(night, identity),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

class _GlassLight extends CustomPainter {
  final bool night, identity;
  const _GlassLight(this.night, this.identity);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final area = Offset.zero & size;
    final w = size.width;
    final h = size.height;
    final light = Paint();
    void fill(Gradient gradient) {
      light.shader = gradient.createShader(area);
      canvas.drawRect(area, light);
    }

    fill(
      LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: night
            ? const [Color(0xf532426d), Color(0xf018203b), Color(0xf02d3160)]
            : const [Color(0xebe6f3ff), Color(0xecffffff), Color(0xcddce2ff)],
        stops: const [0, .42, 1],
      ),
    );

    // Keep the text column clear. Pool colour under the glass objects and
    // towards the right rim, even if a long route name increases card height.
    void glow(Offset center, double radius, Color tint) {
      light.shader = RadialGradient(
        colors: [tint, tint.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawRect(area, light);
    }

    glow(
      Offset(37, h * .85),
      62,
      identity ? const Color(0x668265ff) : const Color(0x66577cff),
    );
    glow(
      Offset(w - 12, 0),
      108,
      identity ? const Color(0x4f8c65fa) : const Color(0x554be5ff),
    );
    glow(Offset(w - 80, h), 91, Color(night ? 0x535d54f6 : 0x54a593ff));

    // A narrow, folded highlight echoes the ribbon in the home artwork.
    // Expanded IP details need a calmer, more uniform reading surface.
    if (h >= 50 && h < 92 && w >= 290) {
      final band = Rect.fromLTWH(w - 157, 0, 160, h);
      final arc = Path()
        ..moveTo(w - 157, h + 2)
        ..cubicTo(w - 64, h * .92, w - 98, -8, w + 3, 2);
      final ribbon = Path.from(arc)
        ..cubicTo(w - 76, h * .12, w - 49, h * 1.16, w - 157, h + 2);
      light.shader = LinearGradient(
        colors: [
          const Color(0x00e9edff),
          Color(night ? 0x8b7474ff : 0x854965ff),
          const Color(0x8af9ddff),
          const Color(0x7694f6ff),
          const Color(0x00ffffff),
        ],
        stops: const [0, .35, .49, .72, 1],
      ).createShader(band);
      canvas.drawPath(ribbon, light);
      final edge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..shader = LinearGradient(
          colors: [
            const Color(0x00ffffff),
            const Color(0x98c8edff),
            Color(night ? 0xb3e1edff : 0xfaffffff),
            const Color(0x11ffffff),
          ],
        ).createShader(band);
      canvas.drawPath(ribbon, edge);
      final filament = Path()
        ..moveTo(w - 146, h + 2)
        ..cubicTo(w - 70, h * .8, w - 64, h * .37, w - 20, -5);
      edge.strokeWidth = .7;
      canvas.drawPath(filament, edge);
      final glint = Offset(w - 75, h * .36);
      glow(glint, 13, const Color(0x80defdff));
      canvas.drawCircle(glint, 1.5, Paint()..color = Colors.white);
    }

    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: night
            ? const [Color(0xabbfdfff), Color(0x304e68b7), Color(0x80878aff)]
            : const [Colors.white, Color(0xb2ffffff), Color(0x98b3c5ff)],
      ).createShader(area);
    canvas.drawRRect(
      RRect.fromRectAndRadius(area.deflate(.7), const Radius.circular(23.3)),
      rim,
    );
  }

  @override
  bool shouldRepaint(_GlassLight oldDelegate) =>
      oldDelegate.night != night || oldDelegate.identity != identity;
}

class CloudGlassIcon extends StatelessWidget {
  final bool identity;
  final double size;
  const CloudGlassIcon({super.key, this.identity = false, this.size = 54});

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: Image.asset(
          identity
              ? 'assets/images/cloud_pass.webp'
              : 'assets/images/cloud_orbit.webp',
          fit: BoxFit.contain,
          excludeFromSemantics: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => Icon(
            identity ? Icons.fingerprint_rounded : Icons.language_rounded,
            size: size * .7,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      );
}

class CloudGlassRow extends StatelessWidget {
  final String title;
  final Widget subtitle;
  final VoidCallback onTap;
  final bool identity, empty;
  const CloudGlassRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.identity = false,
    this.empty = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final night = colors.brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 16, 0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 78),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 54,
                child: empty
                    ? Icon(
                        Icons.wifi_off_rounded,
                        color: colors.error,
                        size: 30,
                      )
                    : Center(
                        child: CloudGlassIcon(
                          identity: identity,
                          size: identity ? 46 : 54,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    top: 12,
                    bottom: identity || empty ? 12 : 0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      EmojiText(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: DefaultTextStyle.of(context).style.copyWith(
                          fontSize: 16,
                          height: 1.35,
                          fontWeight: FontWeight.w700,
                          color: colors.onSurface,
                        ),
                      ),
                      if (identity || empty) const SizedBox(height: 3),
                      subtitle,
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: night
                        ? const [Color(0x71465491), Color(0x9926315a)]
                        : const [Colors.white, Color(0x99f9fcff)],
                  ),
                  border: Border.all(
                    color: Color(night ? 0x66e6efff : 0xfaffffff),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x224342b2),
                      offset: Offset(0, 3),
                      blurRadius: 7,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 21,
                  color: night ? Colors.white : const Color(0xff374798),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CloudPassLink extends StatelessWidget {
  final VoidCallback onTap;
  const CloudPassLink({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) => CloudGlassRow(
        identity: true,
        title: '独享住宅 IP',
        onTap: onTap,
        subtitle: Text(
          '了解固定出口与可选地区',
          style: TextStyle(
            fontSize: 12,
            height: 1.4,
            color:
                Theme.of(context).colorScheme.onSurface.withValues(alpha: .78),
          ),
        ),
      );
}
