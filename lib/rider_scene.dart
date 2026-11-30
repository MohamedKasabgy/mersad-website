import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Figma's vector decoration with native text, controls and live values.
/// No raster screen is used as the product interface.
class RiderScene extends StatelessWidget {
  const RiderScene({
    super.key,
    required this.scene,
    this.values = const {},
    this.hiddenLayers = const {},
    this.hiddenElements = const {},
    this.overlays = const [],
    this.actions = const [],
    this.textColors = const {},
    this.maxWidth = 460,
    this.assetDirectory = 'assets/artwork/rider',
    this.viewport,
    this.visibleLayers,
    this.textWidths = const {},
    this.paintOverrides = const {},
  });
  final String scene, assetDirectory;
  final double maxWidth;
  final Rect? viewport;
  final Set<String>? visibleLayers;
  final Map<String, double> textWidths;
  final Map<String, Color> paintOverrides;
  final Map<String, String?> values;
  final Set<String> hiddenLayers, hiddenElements;
  final List<Widget> overlays;
  final List<SceneAction> actions;
  final Map<String, Color> textColors;
  static final Map<String, Future<Map<String, dynamic>>> _cache = {};
  static final Map<String, Map<String, dynamic>> _resolved = {};
  Future<Map<String, dynamic>> get data {
    final key = '$assetDirectory/$scene';
    final ready = _resolved[key];
    if (ready != null) return SynchronousFuture(ready);
    return _cache.putIfAbsent(key, () async {
      final parsed = jsonDecode(
        await rootBundle.loadString('$assetDirectory/$scene.json'),
      ) as Map<String, dynamic>;
      _resolved[key] = parsed;
      return parsed;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: data,
    builder: (context, snapshot) {
      if (!snapshot.hasData) return const ColoredBox(color: Color(0xFFF6F4FB));
      final d = snapshot.data!;
      final hasNavigation =
          viewport == null &&
          !hiddenLayers.contains('Bottom nav') &&
          (visibleLayers == null || visibleLayers!.contains('Bottom nav')) &&
          (d['layers'] as List).any((l) => l['id'] == 'Bottom nav');
      if (hasNavigation) {
        return LayoutBuilder(
          builder: (context, c) {
            if (!c.hasBoundedHeight) return const SizedBox();
            final width = math.min(c.maxWidth, maxWidth),
                scale = width / (d['width'] as num);
            final vertical = math.max(
              1.0,
              MediaQuery.textScalerOf(context).scale(1),
            );
            final navHeight = math.min(c.maxHeight * .4, 84 * scale * vertical);
            return Center(
              child: SizedBox(
                width: width,
                child: Column(
                  children: [
                    Expanded(
                      child: ColoredBox(
                        color: scene == 'home'
                            ? Colors.white
                            : const Color(0xFFF6F4FB),
                        child: RiderScene(
                          scene: scene,
                          values: values,
                          hiddenLayers: {...hiddenLayers, 'Bottom nav'},
                          hiddenElements: hiddenElements,
                          overlays: overlays,
                          actions: actions
                              .where((a) => a.rect.top < 760)
                              .toList(),
                          textColors: textColors,
                          maxWidth: maxWidth,
                          assetDirectory: assetDirectory,
                          viewport: Rect.fromLTWH(
                            0,
                            0,
                            (d['width'] as num).toDouble(),
                            760,
                          ),
                          visibleLayers: visibleLayers,
                          textWidths: textWidths,
                          paintOverrides: paintOverrides,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: navHeight,
                      child: RiderScene(
                        scene: scene,
                        values: values,
                        hiddenLayers: hiddenLayers,
                        hiddenElements: hiddenElements,
                        actions: actions
                            .where((a) => a.rect.top >= 760)
                            .toList(),
                        textColors: textColors,
                        maxWidth: maxWidth,
                        assetDirectory: assetDirectory,
                        viewport: Rect.fromLTWH(
                          0,
                          760,
                          (d['width'] as num).toDouble(),
                          84,
                        ),
                        visibleLayers: const {'Bottom nav'},
                        textWidths: textWidths,
                        paintOverrides: paintOverrides,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      }
      final sourceArea =
          viewport ??
          Rect.fromLTWH(
            0,
            0,
            (d['width'] as num).toDouble(),
            (d['height'] as num).toDouble(),
          );
      final dw = sourceArea.width, dh = sourceArea.height;
      var svg =
          '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="$dw" height="$dh" fill="none" viewBox="${sourceArea.left} ${sourceArea.top} $dw $dh">${d['defs']}';
      for (final layer in d['layers'] as List) {
        if (!hiddenLayers.contains(layer['id']) &&
            (visibleLayers == null || visibleLayers!.contains(layer['id']))) {
          svg += layer['svg'] as String;
        }
      }
      svg += '</svg>';
      for (final id in hiddenElements) {
        svg = svg.replaceAll(
          RegExp(
            '<(?:[a-zA-Z0-9]+:)?(?:path|rect|circle|ellipse)\\b[^>]*\\bid="${RegExp.escape(id)}"[^>]*/>',
          ),
          '',
        );
      }
      for (final entry in paintOverrides.entries) {
        final hex = entry.value
            .toARGB32()
            .toRadixString(16)
            .padLeft(8, '0')
            .substring(2);
        svg = svg.replaceAllMapped(
          RegExp(
            '<(?:[a-zA-Z0-9]+:)?(?:path|rect|circle|ellipse)\\b[^>]*\\bid="${RegExp.escape(entry.key)}"[^>]*/>',
          ),
          (match) =>
              match[0]!.replaceFirst(RegExp(r'fill="[^"]*"'), 'fill="#$hex"'),
        );
      }
      final vertical = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
      final texts = <Widget>[];
      final buttonLabels = actions.map((a) => a.label).toSet();
      for (final raw in d['texts'] as List) {
        final t = raw as Map<String, dynamic>;
        if (hiddenLayers.contains(t['layer']) ||
            (visibleLayers != null && !visibleLayers!.contains(t['layer']))) {
          continue;
        }
        final key = t['id'] as String, original = t['text'] as String;
        final text = values.containsKey(key)
            ? values[key]
            : values.containsKey(original)
            ? values[original]
            : original;
        if (text == null || text.isEmpty) continue;
        final size = (t['size'] as num).toDouble(),
            x = (t['x'] as num).toDouble() - sourceArea.left,
            y = (t['y'] as num).toDouble() - sourceArea.top;
        final sourceFill = t['fill'] as String;
        final fill =
            ({'white': 'FFFFFF', 'black': '000000'}[sourceFill] ?? sourceFill)
                .replaceFirst('#', '');
        final color =
            textColors[key] ??
            Color(
              int.parse(
                'FF${fill.length == 3 ? fill.split('').map((c) => '$c$c').join() : fill}',
                radix: 16,
              ),
            ).withValues(alpha: (t['opacity'] as num).toDouble());
        final weight = t['weight'] == 'bold'
            ? FontWeight.w700
            : FontWeight.values[((int.tryParse(t['weight'].toString()) ??
                              400) ~/
                          100 -
                      1)
                  .clamp(0, 8)];
        final child = Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: t['family'],
            letterSpacing: 0,
            wordSpacing: 0,
            fontSize: size,
            fontWeight: weight,
            color: color,
            height: 1.0,
          ),
        );
        texts.add(
          Positioned(
            left: x,
            top: y * (vertical - 1),
            width:
                textWidths[key] ??
                textWidths[original] ??
                math.max(1, dw - x - 12),
            child: ExcludeSemantics(
              excluding: buttonLabels.contains(original),
              child: Baseline(
                baseline: y,
                baselineType: TextBaseline.alphabetic,
                child: child,
              ),
            ),
          ),
        );
      }
      return LayoutBuilder(
        builder: (context, c) {
          final width = math.min(c.maxWidth, maxWidth), scale = width / dw;
          final targetHeight = dh * scale * vertical;
          return Center(
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: SizedBox(
                  height: targetHeight,
                  child: FittedBox(
                    fit: BoxFit.fill,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: dw,
                      height: dh * vertical,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: SvgPicture.string(
                              svg,
                              fit: BoxFit.fill,
                              excludeFromSemantics: true,
                            ),
                          ),
                          ...texts,
                          ...overlays.map(
                            (w) => vertical == 1
                                ? w
                                : _verticalPosition(w, vertical),
                          ),
                          for (final action in actions)
                            Positioned(
                              left: action.rect.left - sourceArea.left,
                              top:
                                  (action.rect.top - sourceArea.top) * vertical,
                              width: action.rect.width,
                              height: action.rect.height * vertical,
                              child: Semantics(
                                button: true,
                                label: action.label,
                                enabled: action.onTap != null,
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: action.onTap,
                                    excludeFromSemantics: true,
                                    borderRadius: BorderRadius.circular(
                                      action.radius,
                                    ),
                                    child: const SizedBox.expand(),
                                  ),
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
          );
        },
      );
    },
  );
  Widget _verticalPosition(Widget widget, double factor) {
    if (widget is! Positioned) return widget;
    // Preserve horizontal text sizes while providing more vertical room for large type.
    return Positioned(
      left: widget.left,
      right: widget.right,
      top: widget.top == null ? null : widget.top! * factor,
      bottom: widget.bottom == null ? null : widget.bottom! * factor,
      width: widget.width,
      height: widget.height == null ? null : widget.height! * factor,
      child: widget.child,
    );
  }
}

class SceneAction {
  const SceneAction(this.label, this.rect, this.onTap, {this.radius = 14});
  final String label;
  final Rect rect;
  final VoidCallback? onTap;
  final double radius;
}
