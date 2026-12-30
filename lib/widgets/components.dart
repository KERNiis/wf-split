import 'package:flutter/material.dart';

import '../models/models.dart';
import '../models/settings.dart';

class AppColors {
  // Warm obsidian + customizable accent palette (defaults to Orokin champagne-gold).
  static const bg = Color(0xFF0C0B09);
  static const sidebar = Color(0xFF110F0C);
  static const surface = Color(0xFF161410);
  static const surfaceHover = Color(0xFF1F1C16);
  static const border = Color(0xFF2D281F);
  static Color borderAccent = const Color(0xFF4A402D);
  static Color accent = const Color(0xFFD8C69A);
  static Color accentHover = const Color(0xFFE6D6AE);
  static Color accentMuted = const Color(0xFF968666);
  static const text = Color(0xFFF0EADD);
  static const textSub = Color(0xFFA69D89);
  static const textMuted = Color(0xFF7F7560);
  static const ok = Color(0xFF52C478);
  static const warn = Color(0xFFD8A944);
  static const bad = Color(0xFFDF5A52);

  static void applyPreset(AccentPreset preset) {
    accent = Color(preset.accent);
    accentHover = Color(preset.hover);
    accentMuted = Color(preset.muted);
    borderAccent = Color(preset.border);
  }

  static Color tone(StatusTone t) {
    switch (t) {
      case StatusTone.ok:
        return ok;
      case StatusTone.warn:
        return warn;
      case StatusTone.bad:
        return bad;
      case StatusTone.idle:
        return textMuted;
    }
  }
}

class AppFonts {
  static const heading = 'Unbounded';
  static const body = 'Onest';
  static const mono = 'Consolas';

  /// Unbounded Variable helper so heading weights render accurately.
  static TextStyle title({
    double size = 15,
    double weight = 600,
    Color color = AppColors.text,
    double? letterSpacing,
    double? height,
  }) {
    final fw = switch (weight.round()) {
      <= 400 => FontWeight.w400,
      <= 500 => FontWeight.w500,
      <= 600 => FontWeight.w600,
      _ => FontWeight.w700,
    };
    return TextStyle(
      fontFamily: heading,
      fontSize: size,
      fontWeight: fw,
      fontVariations: [FontVariation('wght', weight)],
      color: color,
      letterSpacing: letterSpacing,
      height: height,
    );
  }
}

class FramedEmblem extends StatelessWidget {
  const FramedEmblem({
    super.key,
    this.size = 52,
  });

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.24;
    final stroke = (size * 0.03).clamp(1.2, 2.2);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Image.asset(
              'assets/images/app_emblem.png',
              fit: BoxFit.cover,
              filterQuality: FilterQuality.high,
            ),
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: const Color(0xFF736346),
                  width: stroke,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          text.toUpperCase(),
          style: AppFonts.title(
            size: 10,
            weight: 600,
            letterSpacing: 0.9,
            color: AppColors.accentMuted,
          ),
        ),
        const Spacer(),
        ?trailing,
      ],
    );
  }
}

class FlatPanel extends StatelessWidget {
  const FlatPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 16,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: borderColor ?? AppColors.border, width: 1),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }
}

class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    required this.tone,
    this.sub,
  });

  final String label;
  final String value;
  final StatusTone tone;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.tone(tone);
    return FlatPanel(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.text,
            ),
          ),
          if (sub != null && sub!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              sub!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSub,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class FlatButton extends StatelessWidget {
  const FlatButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.danger = false,
    this.icon,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool danger;
  final IconData? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final bg = primary
        ? (enabled ? AppColors.accent : AppColors.surfaceHover)
        : (danger ? const Color(0xFF211412) : AppColors.surface);
    final fg = primary
        ? (enabled ? AppColors.bg : AppColors.textMuted)
        : (danger ? AppColors.bad : AppColors.text);
    final border = primary
        ? AppColors.accent
        : (danger ? const Color(0xFF4A2622) : AppColors.border);

    return SizedBox(
      height: 38,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: primary
              ? AppColors.accentHover
              : (danger ? const Color(0xFF2D1A17) : AppColors.surfaceHover),
          onTap: enabled ? onPressed : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: enabled ? border : AppColors.border,
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy) ...[
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: fg,
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else if (icon != null) ...[
                  Icon(icon, size: 15, color: enabled ? fg : AppColors.textMuted),
                  const SizedBox(width: 7),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                    color: enabled ? fg : AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class StatusDotText extends StatelessWidget {
  const StatusDotText({
    super.key,
    required this.text,
    required this.tone,
  });

  final String text;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.tone(tone);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: TextStyle(
            fontFamily: 'Consolas',
            fontSize: 11.5,
            color: tone == StatusTone.idle ? AppColors.textSub : c,
          ),
        ),
      ],
    );
  }
}

class LogLine extends StatelessWidget {
  const LogLine(this.entry, {super.key});

  final LogEntry entry;

  @override
  Widget build(BuildContext context) {
    final color = switch (entry.level) {
      'OK' => AppColors.ok,
      'WARN' => AppColors.warn,
      'ERR' => AppColors.bad,
      _ => AppColors.textSub,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5, height: 1.35),
          children: [
            TextSpan(
              text: '${entry.formattedTime}  ',
              style: const TextStyle(color: AppColors.textMuted),
            ),
            TextSpan(
              text: '${entry.level.padRight(4)}  ',
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
            TextSpan(
              text: entry.message,
              style: const TextStyle(color: AppColors.text),
            ),
          ],
        ),
      ),
    );
  }
}
