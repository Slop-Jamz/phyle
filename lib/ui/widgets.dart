import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'theme.dart';

/// One screen: a title, one line about it, and content that uses the width.
class ScreenPage extends StatelessWidget {
  const ScreenPage({
    super.key,
    required this.title,
    this.subtitle,
    this.maxWidth = 1280,
    this.scroll,
    required this.children,
  });

  final String title;
  final String? subtitle;
  final double maxWidth;
  final ScrollController? scroll;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideLayout;
    return ListView(
      controller: scroll,
      padding: wide
          ? const EdgeInsets.fromLTRB(32, 28, 32, 28)
          : const EdgeInsets.fromLTRB(18, 14, 18, 28),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!, style: softText(context, 14)),
                ],
                const SizedBox(height: 22),
                ...children,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

TextStyle softText(BuildContext context, [double size = 13]) => TextStyle(
  fontSize: size,
  height: 1.45,
  color: Theme.of(context).colorScheme.onSurfaceVariant,
);

/// Two halves side by side where they fit, else one after the other.
class TwoColumns extends StatelessWidget {
  const TwoColumns({
    super.key,
    required this.left,
    required this.right,
    this.leftFlex = 1,
    this.rightFlex = 1,
  });

  final Widget left;
  final Widget right;
  final int leftFlex;
  final int rightFlex;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => size.maxWidth >= 640
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: leftFlex, child: left),
              const SizedBox(width: 26),
              Expanded(flex: rightFlex, child: right),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 24), right],
          ),
  );
}

/// "1 · WHAT", above a column.
class StepLabel extends StatelessWidget {
  const StepLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text.toUpperCase(),
      semanticsLabel: text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.9,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// A bordered card.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(cardRadius),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08101828),
            blurRadius: 3,
            offset: Offset(0, 1),
          ),
        ],
      ),
      // Rows draw their hover and tap colours on this.
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(cardRadius),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// Anything that is pressed but does not look like a button. Shows hover,
/// and an outline when it has the keyboard focus.
class Tappable extends StatefulWidget {
  const Tappable({
    super.key,
    required this.onTap,
    required this.child,
    this.color = Colors.transparent,
    this.hoverColor,
    this.border = BorderSide.none,
    this.radius = cardRadius,
    this.selected,
  });

  final VoidCallback? onTap;
  final Widget child;
  final Color color;
  final Color? hoverColor;
  final BorderSide border;
  final double radius;

  /// For screen readers, when it is one of several choices.
  final bool? selected;

  @override
  State<Tappable> createState() => _TappableState();
}

class _TappableState extends State<Tappable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: widget.selected,
      child: Material(
        color: widget.color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(widget.radius),
          side: _focused
              ? BorderSide(color: scheme.primary, width: 2)
              : widget.border,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          hoverColor: widget.hoverColor,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: widget.child,
        ),
      ),
    );
  }
}

final _touch = Platform.isAndroid || Platform.isIOS;

/// Shows one of a few choices at a time.
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<(T, String, IconData?)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: PhyleColors.of(context).track,
        borderRadius: BorderRadius.circular(controlRadius),
      ),
      child: Row(
        children: [
          for (final (option, label, icon) in options)
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(controlRadius - 3),
                  boxShadow: option == value
                      ? const [
                          BoxShadow(
                            color: Color(0x24101828),
                            blurRadius: 3,
                            offset: Offset(0, 1),
                          ),
                        ]
                      : null,
                ),
                child: Tappable(
                  radius: controlRadius - 3,
                  color: option == value
                      ? PhyleColors.of(context).raised
                      : Colors.transparent,
                  selected: option == value,
                  onTap: () => onChanged(option),
                  child: Padding(
                    // Fingers need more room than a mouse.
                    padding: EdgeInsets.symmetric(vertical: _touch ? 14 : 9),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (icon != null) ...[
                          Icon(
                            icon,
                            size: 16,
                            color: option == value
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: option == value
                                  ? scheme.onSurface
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The dashed outline of a place to drop things.
class DashedBorder extends CustomPainter {
  const DashedBorder(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(cardRadius),
        ),
      );
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 10) {
        canvas.drawPath(
          metric.extractPath(at, min(at + 6, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder old) => old.color != color;
}

/// What is still missing, where a disabled button would have been.
class HintBar extends StatelessWidget {
  const HintBar(this.text, {super.key, this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = error ? scheme.error : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: PhyleColors.of(context).sunken,
        borderRadius: BorderRadius.circular(controlRadius),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(
            error ? Icons.error_outline : Icons.info_outline,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13.5, color: color)),
          ),
        ],
      ),
    );
  }
}

/// The one thing to do next, across the whole column.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: onPressed,
    style: const ButtonStyle(
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      ),
    ),
    icon: Icon(icon, size: 20),
    label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}

/// A slow pulse: looking for something right now.
class PulseDot extends StatefulWidget {
  const PulseDot({super.key});

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.primaryContainer.withValues(alpha: _pulse.value),
          ),
          child: StatusDot(color: scheme.primary),
        ),
      ),
    );
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 9,
    height: 9,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}

/// An icon on a soft square, at the start of a row.
class IconPlate extends StatelessWidget {
  const IconPlate(this.icon, {super.key, this.size = 38, this.color, this.on});

  final IconData icon;
  final double size;
  final Color? color;
  final Color? on;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: on ?? scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: size / 2, color: color ?? scheme.primary),
    );
  }
}

/// An icon, a title and a line under it, in one bordered row.
class RowCard extends StatelessWidget {
  const RowCard({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: GroupCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: _TitleAndNote(title: title, note: subtitle),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

class _TitleAndNote extends StatelessWidget {
  const _TitleAndNote({required this.title, required this.note});

  final String title;
  final String note;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 1),
      Text(note, style: softText(context, 12.5)),
    ],
  );
}

IconData platformIcon(String platform) => switch (platform) {
  'windows' => Icons.laptop_windows_outlined,
  'macos' => Icons.laptop_mac_outlined,
  'android' => Icons.phone_android_outlined,
  'ios' => Icons.phone_iphone_outlined,
  _ => Icons.devices_outlined,
};

String platformLabel(String platform) => switch (platform) {
  'windows' => 'Windows',
  'macos' => 'Mac',
  'android' => 'Android',
  'ios' => 'iPhone',
  'linux' => 'Linux',
  _ => 'Device',
};

class DeviceTile extends StatelessWidget {
  const DeviceTile({
    super.key,
    required this.device,
    required this.selected,
    required this.onTap,
  });

  final NearbyDevice device;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Tappable(
        onTap: onTap,
        selected: selected,
        color: selected ? scheme.primaryContainer : scheme.surface,
        border: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: 1.5,
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              IconPlate(
                platformIcon(device.platform),
                size: 42,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                on: selected ? scheme.surface : PhyleColors.of(context).sunken,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: _TitleAndNote(
                  title: device.name,
                  note: '${platformLabel(device.platform)} · Ready to receive',
                ),
              ),
              if (selected) Icon(Icons.check_circle, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}

/// Circular progress with something in the middle.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.fraction,
    this.size = 56,
    this.child,
  });

  /// Null while there is nothing to measure yet.
  final double? fraction;
  final double size;
  final Widget? child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        SizedBox.square(
          dimension: size,
          child: CircularProgressIndicator(
            value: fraction,
            strokeWidth: size / 13,
            strokeCap: StrokeCap.round,
            backgroundColor: PhyleColors.of(context).track,
          ),
        ),
        child ??
            Text(
              '${((fraction ?? 0) * 100).round()}%',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
      ],
    ),
  );
}

class EncryptedNote extends StatelessWidget {
  const EncryptedNote({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.lock_outline,
          size: 14,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            'End-to-end encrypted, peer-to-peer',
            style: softText(context, 12),
          ),
        ),
      ],
    ),
  );
}
