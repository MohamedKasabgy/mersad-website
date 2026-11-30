import 'package:flutter/material.dart';

abstract final class C {
  static const purple = Color(0xFF6D2BD9),
      ink = Color(0xFF1B1236),
      muted = Color(0xFF6B6485);
  static const bg = Color(0xFFF7F4FD),
      pale = Color(0xFFEFE8FC),
      border = Color(0xFFE5DCF9);
  static const green = Color(0xFF0CA277),
      red = Color(0xFFF13961),
      orange = Color(0xFFFF9C13),
      blue = Color(0xFF3B82F6);
}

const logoAsset = 'assets/images/a356b75a279e69.png';
const mapAsset = 'assets/images/ff5e8a649571ad.png';
const districtMapAsset = 'assets/images/b9e3cecd663f9e.png';
const roadMapAsset = 'assets/images/5cb8bd3f2f5897.png';
TextStyle tx(
  double size, {
  FontWeight weight = FontWeight.w400,
  Color color = C.ink,
}) => TextStyle(
  fontFamily: 'Plus Jakarta Sans',
  fontSize: size,
  letterSpacing: 0,
  wordSpacing: 0,
  fontWeight: weight,
  color: color,
);

// Tokens measured from the exported rider SVG text and input layers.
abstract final class RiderC {
  static const ink = Color(0xFF1F1A33),
      muted = Color(0xFF7D7799),
      bg = Color(0xFFF6F4FB),
      border = Color(0xFFE3DCF5),
      pale = Color(0xFFEEE8FA);
}

TextStyle txRider(
  double size, {
  FontWeight weight = FontWeight.w400,
  Color color = RiderC.ink,
  double? height,
}) => TextStyle(
  fontFamily: 'Inter',
  fontSize: size,
  letterSpacing: 0,
  wordSpacing: 0,
  fontWeight: weight,
  color: color,
  height: height,
);

class Brand extends StatelessWidget {
  const Brand({
    super.key,
    this.size = 24,
    this.light = false,
    this.stacked = false,
    this.rider = false,
    this.markWidth,
    this.markHeight,
  });
  final double size;
  final bool light, stacked, rider;
  final double? markWidth, markHeight;
  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[
      Image.asset(
        light ? 'assets/images/1b94ce48ec71ba.png' : logoAsset,
        width: markWidth ?? size * 1.8,
        height: markHeight ?? size * 1.15,
        fit: BoxFit.contain,
        semanticLabel: 'MERSAD logo',
      ),
      SizedBox(width: stacked ? 0 : 10, height: stacked ? 14 : 0),
      Text(
        'MERSAD',
        style: (rider ? txRider : tx)(
          size,
          weight: FontWeight.w800,
          color: light ? Colors.white : C.ink,
        ),
      ),
    ];
    return stacked
        ? Column(mainAxisSize: MainAxisSize.min, children: parts)
        : Row(mainAxisSize: MainAxisSize.min, children: parts);
  }
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = 20,
    this.color = Colors.white,
    this.border = false,
  });
  final Widget child;
  final double padding;
  final Color color;
  final bool border;
  @override
  Widget build(BuildContext context) => Material(
    color: color,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: border ? const BorderSide(color: C.border) : BorderSide.none,
    ),
    child: Padding(padding: EdgeInsets.all(padding), child: child),
  );
}

class Badge extends StatelessWidget {
  const Badge(this.label, {super.key, this.color = C.purple});
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: tx(11, weight: FontWeight.w700, color: color),
    ),
  );
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.outlined = false,
    this.rider = false,
    this.height,
    this.radius,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool outlined, rider;
  final double? height, radius;
  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ],
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius ?? (rider ? 18 : 14)),
    );
    final text = (rider ? txRider : tx)(
      rider ? 16.5 : 15.5,
      weight: FontWeight.w700,
      color: outlined ? C.purple : Colors.white,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height ?? (rider ? 56 : 52)),
      child: outlined
          ? OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                shape: shape,
                side: BorderSide(color: C.purple, width: rider ? 1.8 : 1),
                textStyle: text,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
              child: DefaultTextStyle(style: text, child: child),
            )
          : FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                shape: shape,
                textStyle: text,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
              child: DefaultTextStyle(style: text, child: child),
            ),
    );
  }
}

class Field extends StatefulWidget {
  const Field({
    super.key,
    required this.label,
    this.hint,
    this.icon,
    this.password = false,
    this.controller,
    this.validator,
    this.keyboardType,
    this.rider = false,
    this.externalLabel = false,
    this.insetLabel = false,
    this.showLabel = true,
    this.bottomGap = 14,
  });
  final String label;
  final String? hint;
  final IconData? icon;
  final bool password;
  final TextEditingController? controller;
  final String? Function(String?)? validator;
  final TextInputType? keyboardType;
  final bool rider, externalLabel, insetLabel, showLabel;
  final double bottomGap;
  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  bool visible = false;
  @override
  Widget build(BuildContext context) {
    final type = widget.rider ? txRider : tx;
    final color = widget.rider ? RiderC.ink : C.ink;
    final field = Semantics(
      label: widget.label,
      child: Stack(
        children: [
          TextFormField(
            controller: widget.controller,
            validator: widget.validator,
            keyboardType: widget.keyboardType,
            obscureText: widget.password && !visible,
            autocorrect: !widget.password,
            enableSuggestions: !widget.password,
            style: type(
              widget.rider ? 15 : 14,
              weight: widget.insetLabel ? FontWeight.w700 : FontWeight.w400,
              color: color,
            ).copyWith(height: 1.2),
            autofillHints: widget.password
                ? const [AutofillHints.password]
                : null,
            decoration: InputDecoration(
              isDense: true,
              labelText:
                  widget.showLabel &&
                      !widget.externalLabel &&
                      !widget.insetLabel
                  ? widget.label
                  : null,
              hintText: widget.hint,
              hintStyle: type(
                widget.rider ? 15 : 14,
                color: const Color(0xFFA19BB8),
              ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: EdgeInsets.fromLTRB(
                16,
                widget.insetLabel ? 21 : (widget.rider ? 18 : 16),
                16,
                widget.insetLabel ? 8 : (widget.rider ? 18 : 16),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(widget.rider ? 14 : 13),
                borderSide: BorderSide(
                  color: widget.rider ? RiderC.border : const Color(0xFFE7E1F5),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(widget.rider ? 14 : 13),
                borderSide: BorderSide(
                  color: widget.rider ? RiderC.border : const Color(0xFFE7E1F5),
                  width: 1.2,
                ),
              ),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 48,
                minHeight: 44,
              ),
              prefixIcon: widget.icon == null
                  ? null
                  : Icon(widget.icon, size: 19, color: const Color(0xFF8A84A3)),
              suffixIcon: widget.password
                  ? IconButton(
                      tooltip: visible ? 'Hide password' : 'Show password',
                      onPressed: () => setState(() => visible = !visible),
                      icon: Icon(
                        visible
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 20,
                        color: const Color(0xFF8A84A3),
                      ),
                    )
                  : null,
            ),
          ),
          if (widget.insetLabel)
            Positioned(
              left: widget.icon == null ? 16 : 48,
              top: 7,
              child: IgnorePointer(
                child: Text(
                  widget.label,
                  style: type(
                    10.5,
                    weight: FontWeight.w700,
                    color: const Color(0xFF8A84A3),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: widget.bottomGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.externalLabel) ...[
            Text(
              widget.label,
              style: type(13, weight: FontWeight.w700, color: color),
            ),
            const SizedBox(height: 6),
          ],
          field,
        ],
      ),
    );
  }
}

String? requiredField(String? value) =>
    value == null || value.trim().isEmpty ? 'This field is required' : null;
String? emailField(String? value) =>
    value == null ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value.trim())
    ? 'Enter a valid email address'
    : null;
String? passwordField(String? value) =>
    value == null || value.length < 8 ? 'Use at least 8 characters' : null;
void toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
    .showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );

class CompanyAvatar extends StatelessWidget {
  const CompanyAvatar(this.name, {super.key, this.size = 38});
  final String name;
  final double size;
  Color get color => name == 'Jahez'
      ? C.red
      : name == 'Keeta'
      ? const Color(0xFFFFB900)
      : const Color(0xFFFFCB3D);
  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: size / 2,
    backgroundColor: color,
    child: Text(
      name.substring(0, 1),
      style: tx(
        size * .43,
        weight: FontWeight.w700,
        color: name == 'Jahez' ? Colors.white : C.ink,
      ),
    ),
  );
}

class DemoNote extends StatelessWidget {
  const DemoNote({super.key});
  @override
  Widget build(BuildContext context) => const Tooltip(
    message: 'Figma design preview with example content. Sign in to use the live database workspace.',
    child: Badge('Demo workspace'),
  );
}

class StatCard extends StatelessWidget {
  const StatCard({
    super.key,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    this.color = C.purple,
    this.trend,
  });
  final String label, value, subtitle;
  final IconData icon;
  final Color color;
  final String? trend;
  @override
  Widget build(BuildContext context) => Panel(
    padding: 18,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, color: color, size: 25),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: tx(13, weight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(value, style: tx(34, weight: FontWeight.w800)),
              Text(subtitle, style: tx(11, color: C.muted)),
            ],
          ),
        ),
        if (trend != null)
          Text(
            trend!,
            style: tx(12, color: C.green, weight: FontWeight.w700),
          ),
      ],
    ),
  );
}

class MapPreview extends StatefulWidget {
  const MapPreview({
    super.key,
    this.height = 230,
    this.asset = mapAsset,
    this.onEvent,
    this.route = false,
  });
  final double height;
  final String asset;
  final VoidCallback? onEvent;
  final bool route;
  @override
  State<MapPreview> createState() => _MapPreviewState();
}

class _MapPreviewState extends State<MapPreview> {
  final TransformationController controller = TransformationController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void zoom(double amount) {
    setState(
      () =>
          controller.value = controller.value.clone()
            ..scaleByDouble(amount, amount, 1, 1),
    );
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: SizedBox(
      height: widget.height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            transformationController: controller,
            minScale: 1,
            maxScale: 4,
            child: Image.asset(
              widget.asset,
              fit: BoxFit.cover,
              semanticLabel: 'Jeddah demonstration map from the Figma design',
            ),
          ),
          if (widget.route)
            IgnorePointer(child: CustomPaint(painter: RoutePainter())),
          Positioned(
            left: 12,
            bottom: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .95),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text('Demo map', style: tx(10, color: C.muted)),
            ),
          ),
          Positioned(
            right: 10,
            top: 10,
            child: Panel(
              padding: 0,
              child: Column(
                children: [
                  IconButton(
                    tooltip: 'Zoom in',
                    onPressed: () => zoom(1.25),
                    icon: const Icon(Icons.add),
                  ),
                  IconButton(
                    tooltip: 'Zoom out',
                    onPressed: () => zoom(.8),
                    icon: const Icon(Icons.remove),
                  ),
                  IconButton(
                    tooltip: 'Reset map view',
                    onPressed: () =>
                        setState(() => controller.value = Matrix4.identity()),
                    icon: const Icon(Icons.my_location_outlined),
                  ),
                ],
              ),
            ),
          ),
          if (widget.onEvent != null)
            Positioned(
              left: widget.asset == mapAsset ? 250 : 100,
              top: 70,
              child: IconButton.filled(
                tooltip: 'View demo event',
                onPressed: widget.onEvent,
                style: IconButton.styleFrom(backgroundColor: C.red),
                icon: const Icon(
                  Icons.priority_high,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class RoutePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(size.width * .18, size.height * .72)
      ..lineTo(size.width * .32, size.height * .56)
      ..lineTo(size.width * .53, size.height * .65)
      ..lineTo(size.width * .68, size.height * .34)
      ..lineTo(size.width * .85, size.height * .23);
    canvas.drawPath(
      p,
      Paint()
        ..color = C.purple
        ..strokeWidth = 5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    for (final o in [
      Offset(size.width * .18, size.height * .72),
      Offset(size.width * .85, size.height * .23),
    ]) {
      canvas.drawCircle(o, 9, Paint()..color = Colors.white);
      canvas.drawCircle(o, 5, Paint()..color = C.purple);
    }
  }

  @override
  bool shouldRepaint(covariant RoutePainter oldDelegate) => false;
}

class MiniChart extends StatelessWidget {
  const MiniChart({super.key, this.line = false, this.height = 190});
  final bool line;
  final double height;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: CustomPaint(painter: ChartPainter(line)),
  );
}

class ChartPainter extends CustomPainter {
  ChartPainter(this.line);
  final bool line;
  void label(
    Canvas c,
    String s,
    Offset o, {
    Color color = C.muted,
    double size = 11,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: s,
        style: tx(size, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 120);
    p.paint(c, o);
  }

  @override
  void paint(Canvas c, Size s) {
    final left = 32.0,
        bottom = s.height - 35,
        w = s.width - left - 10,
        h = bottom - 20;
    final grid = Paint()
      ..color = C.pale
      ..strokeWidth = 1;
    for (int i = 0; i < 5; i++) {
      double y = bottom - h * i / 4;
      c.drawLine(Offset(left, y), Offset(s.width, y), grid);
      label(c, '${i * (line ? 10 : 20)}', Offset(2, y - 7));
    }
    if (line) {
      for (final data in [
        [13.0, 21, 26, 19, 27, 36, 27],
        [6.0, 10, 13, 9, 12, 19, 12],
      ]) {
        final color = data.first == 13 ? C.purple : C.orange;
        final p = Path();
        for (int i = 0; i < data.length; i++) {
          final x = left + w * i / 6, y = bottom - h * data[i] / 40;
          if (i == 0) {
            p.moveTo(x, y);
          } else {
            p.lineTo(x, y);
          }
        }
        final area = Path.from(p)
          ..lineTo(left + w, bottom)
          ..lineTo(left, bottom)
          ..close();
        c.drawPath(area, Paint()..color = color.withValues(alpha: .06));
        c.drawPath(
          p,
          Paint()
            ..color = color
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke,
        );
        for (int i = 0; i < data.length; i++) {
          c.drawCircle(
            Offset(left + w * i / 6, bottom - h * data[i] / 40),
            4,
            Paint()..color = color,
          );
        }
      }
      for (int i = 0; i < 7; i++) {
        label(c, 'Oct ${i + 1}', Offset(left + w * i / 6 - 10, bottom + 10));
      }
    } else {
      const values = [65.0, 48, 42, 32];
      const names = ['Harsh braking', 'Acceleration', 'Speeding', 'Deviation'];
      const colors = [C.red, C.orange, C.purple, C.blue];
      for (int i = 0; i < 4; i++) {
        final x = left + w * (i + .15) / 4, bw = w * .17;
        final rh = h * values[i] / 80;
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, bottom - rh, bw, rh),
            const Radius.circular(4),
          ),
          Paint()..color = colors[i],
        );
        label(
          c,
          '${values[i].toInt()}',
          Offset(x + bw / 2 - 8, bottom - rh - 18),
          color: C.ink,
        );
        label(c, names[i], Offset(x - 5, bottom + 10), size: 10);
      }
    }
  }

  @override
  bool shouldRepaint(covariant ChartPainter old) => old.line != line;
}
