import 'dart:math' as math;

import 'package:flutter/material.dart' hide Badge;
import 'package:go_router/go_router.dart';

import 'state.dart';
import 'ui.dart';
import 'live_workspace.dart';
import 'rider_scene.dart';

class ManagerPage extends StatefulWidget {
  const ManagerPage({super.key, required this.state, required this.screen});
  final AppState state;
  final String screen;
  @override
  State<ManagerPage> createState() => _ManagerPageState();
}

class _ManagerPageState extends State<ManagerPage> {
  void go(String route) {
    final s = widget.state;
    final query = <String, String>{};
    if (!s.previewMode) {
      if (route == 'rider-trips' && s.selectedEntity?['id'] != null) {
        query['rider'] = s.selectedEntity!['id'].toString();
      }
      if (route == 'trip-review' && s.selectedTrip != null) {
        query['trip'] = s.selectedTrip!.id;
      }
      if (route == 'pattern-details' && s.selectedEntity?['id'] != null) {
        query['pattern'] = s.selectedEntity!['id'].toString();
      }
    }
    context.go(
      Uri(
        path: '/manager/$route',
        queryParameters: query.isEmpty ? null : query,
      ).toString(),
    );
  }

  (String, String, String, String)? _contextKey;
  int _contextGeneration = 0;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restoreContext();
  }

  @override
  void didUpdateWidget(covariant ManagerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _restoreContext();
  }

  void _restoreContext() {
    final s = widget.state;
    if (s.previewMode) return;
    final uri = GoRouterState.of(context).uri;
    final key = (s.userId, s.token, widget.screen, uri.toString());
    if (_contextKey == key) return;
    _contextKey = key;
    final generation = ++_contextGeneration, owner = s.userId, token = s.token;
    bool current() =>
        mounted &&
        generation == _contextGeneration &&
        owner == widget.state.userId &&
        token == widget.state.token &&
        identical(s, widget.state);
    void fallback(String route) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !current()) return;
        s.selectedEntity = null;
        s.selectedTrip = null;
        s.tripDetail = {};
        go(route);
      });
    }

    switch (widget.screen) {
      case 'rider-trips':
        final id = uri.queryParameters['rider'];
        final rider = s.riders.where((r) => r['id'] == id).firstOrNull;
        if (id == null || rider == null) {
          fallback('riders');
          return;
        }
        s.selectedEntity = Map<String, dynamic>.from(rider);
        break;
      case 'trip-review':
        final id = uri.queryParameters['trip'];
        final trip = s.trips.where((t) => t.id == id).firstOrNull;
        if (id == null || trip == null) {
          fallback('riders');
          return;
        }
        if (s.selectedTrip?.id == id && s.tripDetail['id'] == id) return;
        // loadTrip owns its request/session guard. Start after the lifecycle
        // frame, and never let a late prior-account result redirect this page.
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted || !current()) return;
          try {
            await s.loadTrip(trip);
          } catch (_) {
            if (mounted && current()) fallback('riders');
          }
        });
        break;
      case 'pattern-details':
        final id = uri.queryParameters['pattern'];
        final pattern = (s.analytics['patterns'] as List? ?? [])
            .whereType<Map>()
            .where((p) => p['id'] == id)
            .firstOrNull;
        if (id == null || pattern == null) {
          fallback('risk-patterns');
          return;
        }
        s.selectedEntity = Map<String, dynamic>.from(pattern);
        break;
      case 'hotspot-details':
        // The metrics contract currently has coordinate cells, not durable
        // hotspot IDs. Normal in-memory navigation works; a contextless reload
        // returns to its existing source list instead of inventing an identity.
        if (s.selectedEntity == null) fallback('risk-hotspots');
        break;
    }
  }

  bool get dashboard => widget.screen == 'dashboard';
  String? overlay;
  String get sidebarScene => overlay ?? widget.screen;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.state,
    builder: (context, _) => LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 950;
        final eventBackdrop = dashboard && overlay == 'event-drawer';
        final width = dashboard && overlay != 'event-drawer'
            ? 225.0
            : (c.maxWidth / 6).clamp(225.0, 280.0);
        final gutter = wide
            ? dashboard
                  ? 24.0
                  : c.maxWidth / 40
            : 16.0;
        return Scaffold(
          backgroundColor: dashboard ? const Color(0xFFF4F3FB) : C.bg,
          drawer: wide ? null : Drawer(child: sidebar()),
          body: SafeArea(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (wide) SizedBox(width: width, child: sidebar()),
                Expanded(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        eventBackdrop
                            ? 0
                            : dashboard
                            ? 25
                            : gutter,
                        eventBackdrop
                            ? 0
                            : dashboard
                            ? 14
                            : widget.screen == 'riders'
                            ? 42
                            : widget.screen == 'risk-patterns'
                            ? 46
                            : widget.screen == 'risk-hotspots'
                            ? 35
                            : widget.screen == 'hotspot-details'
                            ? 34
                            : 32,
                        eventBackdrop ? 0 : gutter,
                        eventBackdrop ? 0 : 24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!wide)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Builder(
                                builder: (context) => IconButton(
                                  tooltip: 'Open navigation',
                                  onPressed: () =>
                                      Scaffold.of(context).openDrawer(),
                                  icon: const Icon(Icons.menu),
                                ),
                              ),
                            ),
                          LiveWorkspace(
                            state: widget.state,
                            screen: widget.screen,
                            navigate: go,
                            onOverlayChanged: (value) {
                              if (mounted) setState(() => overlay = value);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  Widget sidebar() => _SourceManagerSidebar(
    scene: sidebarScene,
    state: widget.state,
    onAction: (route) {
      if (MediaQuery.sizeOf(context).width < 950) Navigator.pop(context);
      if (route == 'logout') {
        logout();
      } else {
        go(route);
      }
    },
  );

  Future<void> logout() async {
    setState(() => overlay = 'logout-confirm');
    await showDialog<void>(
      context: context,
      barrierColor: const Color(0x731B1236),
      builder: (d) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Container(
          width: 426,
          padding: const EdgeInsets.fromLTRB(30, 32, 30, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: C.red.withValues(alpha: .12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.logout, color: C.red, size: 24),
              ),
              const SizedBox(height: 12),
              Text(
                'Log out of MERSAD?',
                style: tx(20, weight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                "You will need to sign in again to access\nyour company's data.",
                textAlign: TextAlign.center,
                style: tx(13, color: C.muted).copyWith(height: 1.5),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 49,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(d),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: C.purple),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 49,
                      child: FilledButton(
                        onPressed: () async {
                          Navigator.pop(d);
                          await widget.state.logout();
                          if (mounted) go('login');
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: C.red,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text('Log out'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted) setState(() => overlay = null);
  }
}

/// The original exported sidebar shapes and text are kept per Figma frame.
/// Native action regions exactly follow its visible navigation rows. Profile
/// values may change with the account; the fixture changes no control inventory.
class _SourceManagerSidebar extends StatelessWidget {
  const _SourceManagerSidebar({
    required this.scene,
    required this.state,
    required this.onAction,
  });
  final String scene;
  final AppState state;
  final ValueChanged<String> onAction;
  @override
  Widget build(BuildContext context) {
    final meta = _sourceSidebarGeometry[scene]!;
    final sw = (meta['width'] as num).toDouble(),
        sh = (meta['height'] as num).toDouble();
    final top = (meta['top_height'] as num).toDouble(),
        footer = (meta['footer_top'] as num).toDouble();
    final allActions = (meta['actions'] as List).map((raw) {
      final a = raw as Map<String, dynamic>,
          r = (a['rect'] as List).cast<num>();
      return SceneAction(
        a['label'] as String,
        Rect.fromLTWH(
          r[0].toDouble(),
          r[1].toDouble(),
          r[2].toDouble(),
          r[3].toDouble(),
        ),
        () => onAction(a['route'] as String),
      );
    }).toList();
    final values = <String, String?>{
      if (!state.previewMode) ...{
        'Delivery company': state.companyName,
        'Delivery Company': state.companyName,
      },
    };
    return Material(
      color: Colors.white,
      child: LayoutBuilder(
        builder: (context, c) {
          final scale = c.maxWidth / sw;
          final vertical = math.max(
            1.0,
            MediaQuery.textScalerOf(context).scale(1),
          );
          Widget slice(double y, double height, String layer) => RiderScene(
            scene: 'sidebar-$scene',
            assetDirectory: 'assets/artwork/manager',
            maxWidth: c.maxWidth,
            viewport: Rect.fromLTWH(0, y, sw, height),
            visibleLayers: {'chrome', layer},
            values: values,
            actions: allActions
                .where((a) => a.rect.top >= y && a.rect.top < y + height)
                .toList(),
          );
          return DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(right: BorderSide(color: Color(0xFFE7E1F5))),
            ),
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: SizedBox(
                      height: top * scale * vertical,
                      child: slice(0, top, 'top'),
                    ),
                  ),
                ),
                SizedBox(
                  height: math.min(
                    c.maxHeight * .5,
                    (sh - footer) * scale * vertical,
                  ),
                  child: slice(footer, sh - footer, 'bottom'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// BEGIN GENERATED SIDEBAR GEOMETRY
// Kept synchronous so SVG children and navigation mount on the first frame.
const _sourceSidebarGeometry = <String, Map<String, dynamic>>{
  "dashboard": {
    "width": 225.0,
    "height": 1082.0,
    "top_height": 334.516,
    "footer_top": 1000.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [14.0, 75.0, 196.0, 44.0],
      },
      {
        "label": "Riders & Trips",
        "route": "riders",
        "rect": [14.0, 124.99999999999999, 196.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [14.0, 175.0, 196.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [14.0, 225.0, 196.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [14.0, 275.0, 196.0, 44.0],
      },
    ],
  },
  "event-drawer": {
    "width": 256.0,
    "height": 1082.0,
    "top_height": 386.297,
    "footer_top": 971.938,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [19.2, 74.5039, 216.53300000000002, 37.2521],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [19.2, 116.83590000000001, 216.53300000000002, 37.2521],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [19.2, 159.1669, 216.53300000000002, 37.2521],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [19.2, 201.4989, 216.53300000000002, 37.2521],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [19.2, 243.8309, 216.53300000000002, 37.2521],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [19.2, 286.16290000000004, 216.53300000000002, 37.2521],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [19.2, 328.49390000000005, 216.53300000000002, 37.2521],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [19.2, 1027.82, 216.53300000000002, 33.86000000000013],
      },
    ],
  },
  "hotspot-details": {
    "width": 240.0,
    "height": 808.0,
    "top_height": 447.812,
    "footer_top": 678.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 87.99999999999999, 203.0, 44.0],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 138.0, 203.0, 44.0],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [18.0, 188.0, 203.0, 44.0],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 238.0, 203.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 288.0, 203.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 338.0, 203.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 388.0, 203.0, 44.0],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 744.0, 203.0, 40.0],
      },
    ],
  },
  "hotspot-rider-drawer": {
    "width": 240.0,
    "height": 808.0,
    "top_height": 447.812,
    "footer_top": 678.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 87.99999999999999, 203.0, 44.0],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 138.0, 203.0, 44.0],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [18.0, 188.0, 203.0, 44.0],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 238.0, 203.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 288.0, 203.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 338.0, 203.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 388.0, 203.0, 44.0],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 744.0, 203.0, 40.0],
      },
    ],
  },
  "logout-confirm": {
    "width": 256.0,
    "height": 1012.0,
    "top_height": 470.421,
    "footer_top": 874.672,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [
          19.2,
          92.96099999999998,
          216.53300000000002,
          46.47999999999999,
        ],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [19.2, 145.779, 216.53300000000002, 46.47999999999999],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [
          19.2,
          198.59799999999998,
          216.53300000000002,
          46.47999999999999,
        ],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [19.2, 251.416, 216.53300000000002, 46.47999999999999],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [19.2, 304.234, 216.53300000000002, 46.47999999999999],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [19.2, 357.053, 216.53300000000002, 46.47999999999999],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [19.2, 409.871, 216.53300000000002, 46.47999999999999],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [19.2, 944.393, 216.53300000000002, 42.25400000000002],
      },
    ],
  },
  "pattern-details": {
    "width": 240.0,
    "height": 1020.0,
    "top_height": 567.224,
    "footer_top": 851.298,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 114.19800000000001, 203.0, 57.09899999999999],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 179.084, 203.0, 57.09899999999999],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 308.855, 203.0, 57.09899999999999],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 373.74, 203.0, 57.09899999999999],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 438.62600000000003, 203.0, 57.09899999999999],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 503.51200000000006, 203.0, 57.09899999999999],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 936.947, 203.0, 51.908000000000015],
      },
    ],
  },
  "reports": {
    "width": 240.0,
    "height": 1020.0,
    "top_height": 347.812,
    "footer_top": 930.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 87.99999999999999, 203.0, 44.0],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 138.0, 203.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 188.0, 203.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 238.0, 203.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 288.0, 203.0, 44.0],
      },
    ],
  },
  "rider-trips": {
    "width": 240.0,
    "height": 1100.0,
    "top_height": 447.812,
    "footer_top": 970.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 87.99999999999999, 203.0, 44.0],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 138.0, 203.0, 44.0],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [18.0, 188.0, 203.0, 44.0],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 238.0, 203.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 288.0, 203.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 338.0, 203.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 388.0, 203.0, 44.0],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 1036.0, 203.0, 40.0],
      },
    ],
  },
  "riders": {
    "width": 271.0,
    "height": 1247.0,
    "top_height": 568.812,
    "footer_top": 1077.78,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [20.325, 114.54599999999999, 229.221, 57.274],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [20.325, 179.63, 229.221, 57.274],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [20.325, 244.713, 229.221, 57.274],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [20.325, 309.797, 229.221, 57.274],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [20.325, 374.88, 229.221, 57.274],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [20.325, 439.96399999999994, 229.221, 57.274],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [20.325, 505.047, 229.221, 57.274],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [20.325, 1163.69, 229.221, 52.069999999999936],
      },
    ],
  },
  "risk-events": {
    "width": 271.0,
    "height": 1247.0,
    "top_height": 568.812,
    "footer_top": 1077.78,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [20.325, 114.54599999999999, 229.221, 57.274],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [20.325, 179.63, 229.221, 57.274],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [20.325, 244.713, 229.221, 57.274],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [20.325, 309.797, 229.221, 57.274],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [20.325, 374.88, 229.221, 57.274],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [20.325, 439.96399999999994, 229.221, 57.274],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [20.325, 505.047, 229.221, 57.274],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [20.325, 1163.69, 229.221, 52.069999999999936],
      },
    ],
  },
  "risk-hotspots": {
    "width": 240.0,
    "height": 808.0,
    "top_height": 472.025,
    "footer_top": 670.152,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 93.31200000000005, 203.0, 46.65599999999995],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 146.33100000000005, 203.0, 46.65599999999995],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [18.0, 199.34900000000005, 203.0, 46.65599999999995],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 252.36700000000008, 203.0, 46.65599999999995],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 305.386, 203.0, 46.65599999999995],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 358.40400000000005, 203.0, 46.65599999999995],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 411.422, 203.0, 46.65599999999995],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 740.137, 203.0, 42.4140000000001],
      },
    ],
  },
  "risk-patterns": {
    "width": 240.0,
    "height": 1020.0,
    "top_height": 605.622,
    "footer_top": 838.853,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 122.62200000000001, 203.0, 61.31200000000001],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 192.294, 203.0, 61.31200000000001],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 331.639, 203.0, 61.31200000000001],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 401.31, 203.0, 61.31200000000001],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 470.983, 203.0, 61.31200000000001],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 540.655, 203.0, 61.31200000000001],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 930.82, 203.0, 55.73799999999994],
      },
    ],
  },
  "settings-data": {
    "width": 240.0,
    "height": 832.0,
    "top_height": 447.812,
    "footer_top": 702.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 87.99999999999999, 203.0, 44.0],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 138.0, 203.0, 44.0],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [18.0, 188.0, 203.0, 44.0],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 238.0, 203.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 288.0, 203.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 338.0, 203.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 388.0, 203.0, 44.0],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 768.0, 203.0, 40.0],
      },
    ],
  },
  "settings": {
    "width": 240.0,
    "height": 1292.0,
    "top_height": 447.812,
    "footer_top": 1162.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 87.99999999999999, 203.0, 44.0],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 138.0, 203.0, 44.0],
      },
      {
        "label": "Risky Events",
        "route": "risk-events",
        "rect": [18.0, 188.0, 203.0, 44.0],
      },
      {
        "label": "Risk Patterns",
        "route": "risk-patterns",
        "rect": [18.0, 238.0, 203.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 288.0, 203.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 338.0, 203.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 388.0, 203.0, 44.0],
      },
      {
        "label": "Log out",
        "route": "logout",
        "rect": [18.0, 1228.0, 203.0, 40.0],
      },
    ],
  },
  "trip-review": {
    "width": 240.0,
    "height": 1020.0,
    "top_height": 347.812,
    "footer_top": 930.0,
    "actions": [
      {
        "label": "Dashboard",
        "route": "dashboard",
        "rect": [18.0, 87.99999999999999, 203.0, 44.0],
      },
      {
        "label": "Riders",
        "route": "riders",
        "rect": [18.0, 138.0, 203.0, 44.0],
      },
      {
        "label": "Risk Hotspots",
        "route": "risk-hotspots",
        "rect": [18.0, 188.0, 203.0, 44.0],
      },
      {
        "label": "Reports",
        "route": "reports",
        "rect": [18.0, 238.0, 203.0, 44.0],
      },
      {
        "label": "Settings",
        "route": "settings",
        "rect": [18.0, 288.0, 203.0, 44.0],
      },
    ],
  },
};
// END GENERATED SIDEBAR GEOMETRY
