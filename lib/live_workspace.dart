import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Badge;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import 'state.dart';
import 'ui.dart';
import 'live_map.dart';
import 'file_export.dart';
import 'rider_scene.dart';

const _eventColors = [
  Color(0xFFEF4056),
  Color(0xFFFF9528),
  Color(0xFF8B3FF0),
  Color(0xFF3B82F6),
];
const _referenceNames = [
  'Ahmed Al-Harbi',
  'Khalid Nasser',
  'Saad Alghamdi',
  'Yousef Qahtani',
  'Majed Alzahrani',
  'Omar Saleh',
  'Fahad Alotaibi',
  'Nasser Alshehri',
];
const _referenceIds = [
  'RD-20418',
  'RD-20377',
  'RD-20512',
  'RD-20290',
  'RD-20463',
  'RD-20331',
  'RD-20125',
  'RD-20588',
];

/// Public rider labels are separate from UUIDs used for authorization and joins.
String publicIdDisplay(Map<String, dynamic>? raw) {
  if (raw == null) return '—';
  bool internalUuid(String value) => RegExp(
    r'^[0-9a-f]{32}$',
    caseSensitive: false,
  ).hasMatch(value.replaceAll('-', ''));
  final public = raw['public_rider_id']?.toString().trim() ?? '';
  if (public.isNotEmpty && !internalUuid(public)) return public;
  final legacy = raw['id']?.toString().trim() ?? '';
  if (RegExp(
        r'^(?:RD[-–][A-Z0-9]+|MR[A-Z0-9]+)$',
        caseSensitive: false,
      ).hasMatch(legacy) &&
      !internalUuid(legacy)) {
    return legacy;
  }
  return '—';
}

bool tripHasActivityOnLocalDay(DeliveryTrip trip, DateTime day) {
  final localDay = day.toLocal(), record = trip.toJson();
  return ['started_at', 'completed_at'].any((key) {
    final at = DateTime.tryParse(record[key]?.toString() ?? '')?.toLocal();
    return at != null &&
        at.year == localDay.year &&
        at.month == localDay.month &&
        at.day == localDay.day;
  });
}

/// Recorded elapsed intervals in the local Monday-start calendar week.
/// Unknown/undated planned trips contribute no invented duration. Overlapping
/// intervals are merged so one rider's simultaneous trip records cannot double
/// count riding time; known active trips end at now.
Duration? recordedRidingTimeThisWeek(
  Iterable<DeliveryTrip> trips,
  DateTime now,
) {
  final local = now.toLocal();
  final weekStart = DateTime(
    local.year,
    local.month,
    local.day - local.weekday + 1,
  );
  final intervals = <(DateTime, DateTime)>[];
  var known = false;
  for (final trip in trips) {
    final record = trip.toJson();
    final start = DateTime.tryParse(record['started_at']?.toString() ?? '')
        ?.toLocal();
    final end =
        DateTime.tryParse(record['completed_at']?.toString() ?? '')
            ?.toLocal() ??
        (trip.status == 'active' ? local : null);
    if (start == null ||
        end == null ||
        start.isAfter(end) ||
        start.isAfter(local)) {
      continue;
    }
    known = true;
    final a = start.isBefore(weekStart) ? weekStart : start,
        b = end.isAfter(local) ? local : end;
    if (b.isAfter(a)) intervals.add((a, b));
  }
  if (!known) return null;
  intervals.sort((a, b) => a.$1.compareTo(b.$1));
  var total = Duration.zero;
  DateTime? start, end;
  for (final interval in intervals) {
    if (end == null || interval.$1.isAfter(end)) {
      if (start != null && end != null) total += end.difference(start);
      start = interval.$1;
      end = interval.$2;
    } else if (interval.$2.isAfter(end)) {
      end = interval.$2;
    }
  }
  if (start != null && end != null) total += end.difference(start);
  return total;
}

class LiveWorkspace extends StatefulWidget {
  const LiveWorkspace({
    super.key,
    required this.state,
    required this.screen,
    required this.navigate,
    this.onOverlayChanged,
  });
  final AppState state;
  final String screen;
  final void Function(String) navigate;
  final ValueChanged<String?>? onOverlayChanged;
  @override
  State<LiveWorkspace> createState() => _LiveWorkspaceState();
}

class _LiveWorkspaceState extends State<LiveWorkspace> {
  AppState get s => widget.state;
  bool get preview => s.previewMode;
  String search = '',
      filter = 'All event types',
      period = 'Last 7 days',
      riderFilter = 'All riders',
      reportType = 'Risky events',
      format = 'PDF';
  int riderTab = 0, tripTab = 0, page = 0;
  String riderSort = 'Risky events', tripSort = 'Newest';
  bool sortTouched = false;
  String? _fleetOwner, _fleetSession;
  bool busy = false, fleetLoading = false;
  bool _eventBackdrop = false;
  int _preferencesGeneration = 0,
      _reportGeneration = 0,
      _operationGeneration = 0,
      _fieldGeneration = 0;
  Map<String, dynamic>? _reportSummary;
  String? _reportSummaryKey, _reportPendingKey;
  int? _preferencesLoading;
  String? _draftName,
      _draftPhone,
      _draftEmail,
      _draftCompany,
      _draftRegistration;
  bool _preferencesWriting = false;
  Timer? fleetTimer;
  List<Map<String, dynamic>> fleet = [];
  @override
  void initState() {
    super.initState();
    _fleetOwner = s.userId;
    _fleetSession = s.token;
    if (!preview) {
      dailySummary = false;
      loadFleet();
      _loadPreferences();
      _loadReportSummary();
    }
    fleetTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) {
        setState(() {});
        if (!preview) {
          loadFleet();
          _loadPreferences();
          _loadReportSummary();
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant LiveWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_fleetOwner != s.userId || _fleetSession != s.token) {
      fleet = [];
      _operationGeneration++;
      _fieldGeneration++;
      busy = false;
      search = '';
      filter = 'All event types';
      period = 'Last 7 days';
      riderFilter = 'All riders';
      reportType = 'Risky events';
      format = 'PDF';
      riderTab = tripTab = page = 0;
      _fleetOwner = s.userId;
      _fleetSession = s.token;
      _preferencesGeneration++;
      _reportGeneration++;
      _reportSummary = null;
      _reportSummaryKey = null;
      _reportPendingKey = null;
      _preferencesLoading = null;
      _draftName = _draftPhone = _draftEmail = _draftCompany =
          _draftRegistration = null;
      dailySummary = false;
      language = 'English';
      if (!preview) {
        loadFleet();
        _loadPreferences();
        _loadReportSummary();
      }
    }
    if (oldWidget.screen != widget.screen) {
      search = '';
      page = 0;
      _loadReportSummary();
    }
  }

  @override
  void dispose() {
    fleetTimer?.cancel();
    super.dispose();
  }

  Future<void> loadFleet() async {
    if (fleetLoading || preview) return;
    fleetLoading = true;
    final owner = s.userId, session = s.token;
    try {
      final data = await s.api('/fleet/positions');
      if (mounted && owner == s.userId && session == s.token) {
        setState(
          () => fleet = (data as List)
              .map((v) => Map<String, dynamic>.from(v))
              .toList(),
        );
      }
    } catch (_) {
    } finally {
      fleetLoading = false;
    }
  }

  bool recentPosition(Map<String, dynamic> p) {
    final at = DateTime.tryParse(p['captured_at']?.toString() ?? '');
    if (at == null || p['trip_state'] != 'active') return false;
    final age = DateTime.now().toUtc().difference(at).inMilliseconds;
    return age >= -1000 && age <= 10000;
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    final owner = s.userId,
        token = s.token,
        generation = ++_operationGeneration;
    setState(() => busy = true);
    bool current() =>
        mounted &&
        owner == s.userId &&
        token == s.token &&
        generation == _operationGeneration;
    try {
      await action();
    } catch (e) {
      if (mounted && current()) toast(context, readableError(e));
    } finally {
      if (current()) setState(() => busy = false);
    }
  }

  List<Map<String, dynamic>> get patterns => preview
      ? [
          {
            'rider': 'Khalid Nasser',
            'kind': 'Harsh Braking + Speeding',
            'events': 6,
            'locations': 4,
            'id': 'P–R–031',
          },
          {
            'rider': 'Ahmed Al-Harbi',
            'kind': 'Sudden Acceleration + Harsh Braking',
            'events': 5,
            'locations': 3,
            'id': 'P–R–030',
          },
          {
            'rider': 'Yousef Qahtani',
            'kind': 'Route Deviation + Speeding',
            'events': 3,
            'locations': 3,
            'id': 'P–R–029',
          },
        ]
      : (s.analytics['patterns'] as List? ?? [])
            .map((v) => Map<String, dynamic>.from(v))
            .toList();
  List<Map<String, dynamic>> get hotspots => preview
      ? [
          {
            'name': 'Al-Balad roundabout',
            'events': 8,
            'riders': 4,
            'kind': 'Harsh Braking',
          },
          {
            'name': 'King Road · Al-Hamra',
            'events': 7,
            'riders': 5,
            'kind': 'Sudden Acceleration',
          },
          {
            'name': 'Palestine Street junction',
            'events': 6,
            'riders': 3,
            'kind': 'Harsh Braking',
          },
          {
            'name': 'Al-Rawdah exit',
            'events': 5,
            'riders': 3,
            'kind': 'Sudden Acceleration',
          },
        ]
      : (s.analytics['hotspots'] as List? ?? [])
            .map((v) => Map<String, dynamic>.from(v))
            .toList();
  List<Map<String, dynamic>> get events => preview
      ? List.generate(
          5,
          (i) => {
            'time': [
              '10:24 AM',
              '09:58 AM',
              '09:41 AM',
              '09:12 AM',
              '08:56 AM',
            ][i],
            'rider': [
              'Ahmed Al-Harbi',
              'Khalid Nasser',
              'Yousef Qahtani',
              'Omar Saleh',
              'Faisal Ahmed',
            ][i],
            'kind': eventTypes[i % 4],
            'location': eventLocations[i],
            'trip_id': [
              'TRP-1045',
              'TRP-1043',
              'TRP-1041',
              'TRP-1038',
              'TRP-1036',
            ][i],
          },
        )
      : s.events;
  String get riderName => preview
      ? 'Ahmed Al-Harbi'
      : s.selectedEntity?['name']?.toString() ??
            s.selectedTrip?.riderName ??
            'Rider';
  String _publicRider(String? id, [Map<String, dynamic>? record]) {
    final directory = s.riders.where((r) => r['id'] == id).firstOrNull;
    return publicIdDisplay({
      'id': id,
      'public_rider_id':
          record?['public_rider_id'] ?? directory?['public_rider_id'],
    });
  }

  String get riderId => preview
      ? 'RD-20418'
      : widget.screen == 'trip-review'
      ? _publicRider(s.selectedTrip?.riderId, s.selectedTrip?.toJson())
      : _publicRider(
          s.selectedEntity?['id']?.toString() ?? s.selectedTrip?.riderId,
          s.selectedEntity ?? s.selectedTrip?.toJson(),
        );
  String get title => switch (widget.screen) {
    'riders' => 'Riders',
    'rider-trips' => riderName,
    'trip-review' => '$riderName · Trip review',
    'risk-events' => 'Risky Events',
    'risk-patterns' => 'Potential Rider Patterns',
    'pattern-details' =>
      preview
          ? 'Repeated harsh braking'
          : s.selectedEntity?['kind']?.toString() ?? 'Pattern Details',
    'risk-hotspots' => 'Risk Hotspots',
    'hotspot-details' =>
      preview ? 'King Road · Al-Hamra' : hotspotName(s.selectedEntity ?? {}),
    'reports' => 'Reports',
    'settings' || 'settings-data' => 'Settings',
    _ => 'Dashboard',
  };
  String get subtitle => switch (widget.screen) {
    'dashboard' => 'Rider safety and route monitoring overview',
    'riders' => "All registered riders with their status, today's trips, risky events and linked motorcycle and device.",
    'rider-trips' =>
      preview
          ? 'Rider ID RD-20418 · 14 trips this week · Medium risk'
          : 'Rider ID $riderId · Recorded trips',
    'trip-review' =>
      preview
          ? 'Al-Balad → Al-Hamra · today, 09:05 · Rider ID RD-20418'
          : '${s.selectedTrip?.pickup ?? '—'} → ${s.selectedTrip?.destination ?? '—'} · Rider ID $riderId',
    'risk-patterns' =>
      'Risky events recorded for the same rider across different locations.',
    'pattern-details' =>
      preview
          ? 'Khalid Nasser · RD-20377'
          : s.selectedEntity?['rider']?.toString() ??
                'Recorded rider observations',
    'risk-hotspots' => 'Road segments where similar events repeat across multiple different riders.',
    'hotspot-details' =>
      preview ? 'Potential hotspot · Road segment · Sudden Acceleration' : 'Repeated observations at the same road segment across different riders.',
    'reports' => 'Set the filters, then export the report.',
    'settings' => 'Manage your account and company preferences.',
    'settings-data' =>
      'Review the proposed data connections and assumptions for MERSAD.',
    _ => 'Review recorded events and their trip context.',
  };
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (widget.screen == 'dashboard' && _eventBackdrop) {
        return _legacyEventBackdrop(constraints.maxWidth);
      }
      if (widget.screen == 'settings-data' && constraints.maxWidth >= 850) {
        return ClipRect(
          child: RiderScene(
            scene: 'settings-data',
            assetDirectory: 'assets/artwork/manager/scenes',
            viewport: const Rect.fromLTWH(276, 32, 1128, 776),
            maxWidth: constraints.maxWidth,
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          SizedBox(
            height: widget.screen == 'dashboard'
                ? 13
                : widget.screen == 'risk-patterns'
                ? 54
                : widget.screen == 'riders'
                ? 39
                : widget.screen == 'risk-hotspots'
                ? 28
                : widget.screen == 'settings' ||
                      widget.screen == 'settings-data'
                ? 25
                : 22,
          ),
          switch (widget.screen) {
            'riders' => _riders(),
            'rider-trips' => _riderTrips(),
            'trip-review' => _tripReview(),
            'risk-events' => _events(),
            'risk-patterns' => _patterns(),
            'pattern-details' => _patternDetails(),
            'risk-hotspots' => _hotspots(),
            'hotspot-details' => _hotspotDetails(),
            'reports' => _reports(),
            'settings' => _settings(),
            'settings-data' => _settingsData(),
            _ => _dashboard(),
          },
        ],
      );
    },
  );
  Widget _header() => LayoutBuilder(
    builder: (context, c) {
      if (widget.screen == 'reports') {
        return SizedBox(
          height: 55,
          child: Stack(
            children: [
              Baseline(
                baseline: 28.1242,
                baselineType: TextBaseline.alphabetic,
                child: Text(title, style: tx(28, weight: FontWeight.w700)),
              ),
              Baseline(
                baseline: 52.3121,
                baselineType: TextBaseline.alphabetic,
                child: Text(subtitle, style: tx(14, color: C.muted)),
              ),
            ],
          ),
        );
      }
      if (widget.screen == 'hotspot-details') return _hotspotHeader(c.maxWidth);
      final details = {
        'rider-trips',
        'trip-review',
        'pattern-details',
        'hotspot-details',
      }.contains(widget.screen);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (details) ...[
            SizedBox(
              width: 42,
              height: 44,
              child: OutlinedButton(
                onPressed: () => widget.navigate(
                  widget.screen == 'rider-trips' ||
                          widget.screen == 'trip-review'
                      ? 'riders'
                      : widget.screen == 'pattern-details'
                      ? 'risk-patterns'
                      : 'risk-hotspots',
                ),
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Icon(Icons.chevron_left, size: 24),
              ),
            ),
            const SizedBox(width: 16),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.screen == 'pattern-details')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      preview ? 'RIDER PATTERN · P–R–031' : 'RIDER PATTERN',
                      style: tx(10, color: C.muted, weight: FontWeight.w700),
                    ),
                  ),
                Text(
                  title,
                  style:
                      tx(
                        widget.screen == 'dashboard'
                            ? 31
                            : c.maxWidth < 500
                            ? 25
                            : {
                                'pattern-details',
                                'rider-trips',
                              }.contains(widget.screen)
                            ? 26
                            : 28,
                        weight: FontWeight.w700,
                      ).copyWith(
                        height: widget.screen == 'dashboard' ? 38 / 31 : 1.25,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: tx(
                    widget.screen == 'dashboard'
                        ? 15
                        : {
                            'pattern-details',
                            'rider-trips',
                          }.contains(widget.screen)
                        ? 13.5
                        : 14,
                    color: widget.screen == 'dashboard'
                        ? const Color(0xFF555555)
                        : C.muted,
                  ).copyWith(height: 1.4),
                ),
              ],
            ),
          ),
          if (c.maxWidth > 700 &&
              {'risk-patterns', 'risk-hotspots'}.contains(widget.screen)) ...[
            const SizedBox(width: 20),
            _select(
              filter,
              ['All event types', ...eventTypes],
              (v) => setState(() => filter = v),
              width: 190,
              fontSize: 13.5,
            ),
          ],
          if (c.maxWidth > 700 && widget.screen == 'rider-trips') _ridingTime(),
        ],
      );
    },
  );

  /// Original older Dashboard revision belongs only to its open event sheet.
  /// The modal barrier supplies the scrim, so the source scrim/foreground are
  /// excluded. Original source artwork remains vectors with native text.
  Widget _legacyEventBackdrop(double width) {
    final hidden = <String>{'Vector_138', 'Event details drawer'};
    final values = <String, String?>{};
    final textWidths = <String, double>{};
    const rowKeys = [
      ['10:24 AM', 'AA', 'Ahmed Al-Harbi', 'Harsh Braking', 'King Road'],
      ['09:58 AM', 'KN', 'Khalid Nasser', 'Sudden Acceleration', 'Al-Balad'],
      ['09:41 AM', 'YQ', 'Yousef Qahtani', 'Speeding_2', 'Palestine Street'],
      ['09:12 AM', 'OS', 'Omar Saleh', 'Route Deviation', 'Al-Hamra'],
      [
        '08:56 AM',
        'FA',
        'Faisal Ahmed',
        'Harsh Braking_2',
        'King Abdulaziz Rd',
      ],
    ];
    if (!preview) {
      values.addAll({
        '42': '${s.analytics['active_trips'] ?? 0}',
        'of 58 registered': 'of ${s.riders.length} registered',
        '187': '${s.events.length}',
        '31': '${patterns.length}',
        '9': '${hotspots.length}',
        '+8%': null,
        '−12%': null,
        '+6%': null,
        '+3%': null,
      });
      hidden.addAll({
        'Clip path group',
        'Vector_30',
        'Vector_34',
        'Vector_38',
        'Vector_43',
      });
      for (var i = 87; i <= 95; i++) {
        hidden.add('Vector_$i');
      }
      for (var i = 99; i <= 121; i++) {
        hidden.add('Vector_$i');
      }
      hidden.addAll({
        '0',
        '20',
        '40',
        '60',
        '80',
        '64',
        '41',
        '52',
        '30',
        'Harsh',
        'Braking',
        'Sudden',
        'Acceleration',
        'Speeding',
        'Route',
        'Deviation',
        '0_2',
        '10',
        '20_2',
        '30_2',
        '40_2',
        'Thu',
        'Fri',
        'Sat',
        'Sun',
        'Mon',
        'Tue',
        'Wed',
      });
      for (var i = 0; i < rowKeys.length; i++) {
        final row = i < s.events.length ? s.events[i] : null, keys = rowKeys[i];
        final fields = row == null
            ? <String?>[null, null, null, null, null]
            : <String?>[
                _time(row['captured_at']),
                _initials('${row['rider'] ?? 'Rider'}'),
                '${row['rider'] ?? 'Rider'}',
                '${row['kind'] ?? 'Recorded event'}',
                _coordinates(row),
              ];
        for (var j = 0; j < keys.length; j++) {
          values[keys[j]] = fields[j];
        }
        textWidths[keys[0]] = 116;
        textWidths[keys[2]] = 172;
        textWidths[keys[3]] = 229;
        textWidths[keys[4]] = 260;
        if (row == null) {
          hidden.add('Vector_${124 + i * 3}');
          hidden.add('Vector_${125 + i * 3}');
        }
      }
    }
    final scale = width / 1280;
    Widget at(double x, double y, double w, double h, Widget child) =>
        Positioned(left: x - 256, top: y, width: w, height: h, child: child);
    return ClipRect(
      child: SizedBox(
        height: 1082 * scale,
        child: FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 1280,
            height: 1082,
            child: Stack(
              children: [
                RiderScene(
                  scene: 'event-drawer',
                  assetDirectory: 'assets/artwork/manager/scenes',
                  maxWidth: 1280,
                  viewport: const Rect.fromLTWH(256, 0, 1280, 1082),
                  hiddenLayers: hidden,
                  values: values,
                  textWidths: textWidths,
                ),
                if (!preview) ...[
                  at(
                    311.467,
                    262.457,
                    1169.066,
                    152.394,
                    LiveMap(
                      height: 152.394,
                      locations: fleet
                          .map((p) => {...p, 'fresh': recentPosition(p)})
                          .toList(),
                    ),
                  ),
                  at(
                    320,
                    510,
                    543.2,
                    181,
                    ColoredBox(
                      color: Colors.white,
                      child: CustomPaint(
                        painter: _DashboardChart(
                          line: false,
                          values: eventTypes
                              .map(
                                (kind) => s.events
                                    .where((e) => e['kind'] == kind)
                                    .length
                                    .toDouble(),
                              )
                              .toList(),
                          preview: false,
                        ),
                      ),
                    ),
                  ),
                  at(
                    934.4,
                    510,
                    543.2,
                    181,
                    ColoredBox(
                      color: Colors.white,
                      child: CustomPaint(
                        painter: _DashboardChart(
                          line: true,
                          values: _trend('patterns'),
                          secondary: _trend('hotspots'),
                          preview: false,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dashboard() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _grid(
        [
          _Kpi(
            'Active Riders',
            preview ? '42' : '${s.analytics['active_trips'] ?? 0}',
            preview ? 'of 58 registered' : 'of ${s.riders.length} registered',
            Icons.people_outline,
            C.purple,
            trend: preview ? '↑ +8%' : null,
            sourceIcon: 0,
          ),
          _Kpi(
            'Risky Events',
            preview ? '187' : '${s.events.length}',
            'across all riders',
            Icons.warning_amber_rounded,
            _eventColors[0],
            trend: preview ? '↑ 12%' : null,
            sourceIcon: 1,
          ),
          _Kpi(
            'Potential Rider Patterns',
            preview ? '31' : '${patterns.length}',
            'riders with repeated events',
            Icons.people_outline,
            C.purple,
            trend: preview ? '↑ 6%' : null,
            sourceIcon: 2,
          ),
          _Kpi(
            'Potential Risk Hotspots',
            preview ? '9' : '${hotspots.length}',
            'locations with repeated events',
            Icons.location_on_outlined,
            const Color(0xFFF59E0B),
            trend: preview ? '↑ 3%' : null,
            sourceIcon: 3,
          ),
        ],
        min: 270,
        max: 4,
        gap: 14,
      ),
      const SizedBox(height: 16),
      _Card(
        padding: const EdgeInsets.fromLTRB(16, 16, 14, 14),
        radius: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, c) => Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Live Fleet Map',
                    style: tx(
                      19,
                      weight: FontWeight.w700,
                    ).copyWith(height: 25 / 19),
                  ),
                  Wrap(
                    spacing: 28,
                    runSpacing: 8,
                    children: [
                      _legend('Active rider', C.green),
                      _legend('High risk event', _eventColors[0]),
                      _legend('Medium risk event', const Color(0xFFF59E0B)),
                      _legend('Risk hotspot', C.purple),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            preview
                ? _ReferenceMap(
                    asset: mapAsset,
                    height: 200,
                    onTap: () => _showEvent(events.first),
                  )
                : LiveMap(
                    height: 200,
                    showControls: true,
                    locations: fleet
                        .map((p) => {...p, 'fresh': recentPosition(p)})
                        .toList(),
                  ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _grid(
        [
          _Card(
            radius: 18,
            padding: const EdgeInsets.all(20),
            child: SizedBox(
              height: 251,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 43,
                    child: Stack(
                      children: [
                        const Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          child: SizedBox(),
                        ),
                        Baseline(
                          baseline: 17.152,
                          baselineType: TextBaseline.alphabetic,
                          child: Text(
                            'Risky Events by Type',
                            style: tx(19, weight: FontWeight.w700),
                          ),
                        ),
                        Baseline(
                          baseline: 39.104,
                          baselineType: TextBaseline.alphabetic,
                          child: Text(
                            'Distribution of detected risky events during the selected period',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tx(13, color: const Color(0xFF555555)),
                          ),
                        ),
                        if (!_eventBackdrop)
                          Positioned(
                            right: 0,
                            top: -2,
                            child: _select(
                              filter,
                              ['All event types', ...eventTypes],
                              (v) => setState(() => filter = v),
                              width: 122,
                              height: 34,
                              label: filter == 'All event types'
                                  ? 'Event type'
                                  : filter,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: CustomPaint(
                      painter: _DashboardChart(
                        line: false,
                        values: preview
                            ? const [65, 48, 42, 32]
                            : eventTypes
                                  .map(
                                    (k) => s.events
                                        .where((e) => e['kind'] == k)
                                        .length
                                        .toDouble(),
                                  )
                                  .toList(),
                      ),
                      size: Size.infinite,
                    ),
                  ),
                ],
              ),
            ),
          ),
          _Card(
            radius: 18,
            padding: const EdgeInsets.all(20),
            child: SizedBox(
              height: 251,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 43,
                    child: Stack(
                      children: [
                        Baseline(
                          baseline: 17.152,
                          baselineType: TextBaseline.alphabetic,
                          child: Text(
                            'Risk Analysis Trend',
                            style: tx(19, weight: FontWeight.w700),
                          ),
                        ),
                        Baseline(
                          baseline: 39.104,
                          baselineType: TextBaseline.alphabetic,
                          child: Text(
                            'Trend of potential rider patterns and risk hotspots over time',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tx(13, color: const Color(0xFF555555)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: CustomPaint(
                      painter: _DashboardChart(
                        line: true,
                        values: preview
                            ? const [13, 21, 26, 19, 27, 36, 27]
                            : _trend('patterns'),
                        secondary: preview
                            ? const [6, 10, 13, 9, 12, 19, 13]
                            : _trend('hotspots'),
                        preview: preview,
                      ),
                      size: Size.infinite,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        min: 430,
        max: 2,
        gap: 14,
      ),
      const SizedBox(height: 16),
      _Card(
        radius: 18,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Rider', style: tx(19, weight: FontWeight.w700)),
                ),
                _textButton(
                  'View all',
                  () => widget.navigate('risk-events'),
                  fontSize: 13.5,
                  weight: FontWeight.w400,
                ),
              ],
            ),
            _eventTable(events, compact: true),
          ],
        ),
      ),
    ],
  );
  // The API supplies current pattern/hotspot totals, not a historical series.
  // Keep unavailable live trend values off the chart rather than relabel events.
  List<double> _trend(String kind) => const [];
  Widget _events() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _filterBar(searchHint: 'Search rider or event…'),
      const SizedBox(height: 20),
      _Card(
        child: _eventTable(
          events
              .where(
                (e) =>
                    '${e['rider']} ${e['kind']}'.toLowerCase().contains(
                      search.toLowerCase(),
                    ) &&
                    (filter == 'All event types' || e['kind'] == filter),
              )
              .toList(),
        ),
      ),
    ],
  );
  Widget _eventTable(
    List<Map<String, dynamic>> rows, {
    bool compact = false,
  }) => _Table(
    headings: const ['TIME', 'RIDER', 'EVENT TYPE', 'LOCATION', 'TRIP', ''],
    widths: const [.11, .16, .23, .29, .17, .04],
    rowHeight: compact ? 34 : 54,
    headingHeight: compact ? 24 : 40,
    headingFontSize: compact ? 12 : 11,
    headingWeight: compact ? FontWeight.w400 : FontWeight.w700,
    headingColor: compact ? const Color(0xFF555555) : const Color(0xFF8B84A5),
    rows: rows.map((e) {
      final index = eventTypes.indexOf(e['kind']?.toString() ?? '').clamp(0, 3);
      return <Widget>[
        Text(e['time']?.toString() ?? _time(e['captured_at']), style: tx(14)),
        Text(e['rider'] ?? 'Rider', style: tx(14, weight: FontWeight.w700)),
        _legend(e['kind'] ?? 'Event', _eventColors[index], fontSize: 14),
        Text(e['location']?.toString() ?? _coordinates(e), style: tx(14)),
        Text(_shortId(e['trip_id']?.toString()), style: tx(14)),
        _textButton('View', () => _showEvent(e)),
      ];
    }).toList(),
    emptyMessage: 'No recorded events yet.',
  );
  Widget _riders() {
    final data = preview
        ? List.generate(
            8,
            (i) => {
              'id': _referenceIds[i],
              'name': _referenceNames[i],
              'status': i == 3 || i == 6 ? 'Offline' : 'On trip',
              'trips': [3, 4, 3, 2, 4, 5, 3, 6][i],
              'events': [2, 4, 3, 1, 1, 1, 0, 0][i],
              'motorcycle': [
                'MC-014',
                'MC-009',
                'MC-021',
                'MC-019',
                'MC-024',
                'MC-018',
                'MC-012',
                'MC-030',
              ][i],
              'device': [
                'DV-004',
                'DV-002',
                'DV-011',
                'DV-009',
                'DV-013',
                'DV-008',
                'DV-005',
                'DV-014',
              ][i],
              'patterns': i < 6 ? 1 : 0,
            },
          )
        : s.riders.map((r) {
            final trips = s.trips.where((t) => t.riderId == r['id']);
            return {
              ...r,
              'status': trips.any((t) => t.status == 'active')
                  ? 'On trip'
                  : 'Offline',
              'trips': trips
                  .where((t) => tripHasActivityOnLocalDay(t, DateTime.now()))
                  .length,
              'events': s.events.where((e) => e['rider_id'] == r['id']).length,
              'patterns': patterns
                  .where((p) => p['rider_id'] == r['id'])
                  .length,
            };
          }).toList();
    if (sortTouched || !preview) {
      data.sort(
        (a, b) => riderSort == 'Name'
            ? '${a['name']}'.compareTo('${b['name']}')
            : (b['events'] as num).compareTo(a['events'] as num),
      );
    }
    final filtered = data
        .where(
          (r) =>
              '${r['name']} ${publicIdDisplay(r)}'.toLowerCase().contains(
                search.toLowerCase(),
              ) &&
              (riderTab != 1 || r['status'] == 'On trip') &&
              (riderTab != 2 || (r['patterns'] as num) > 0),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _notice(
          Icons.info_outline,
          'Each rider is linked to one motorcycle and one device. The IDs are shown under ‘Device association’.',
          height: 56,
        ),
        const SizedBox(height: 24),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            _tab(
              'All riders',
              preview ? '58' : '${data.length}',
              riderTab == 0,
              () => setState(() => riderTab = 0),
            ),
            _tab(
              'On trip now',
              preview
                  ? '42'
                  : '${data.where((r) => r['status'] == 'On trip').length}',
              riderTab == 1,
              () => setState(() => riderTab = 1),
            ),
            _tab(
              'Pattern flagged',
              preview
                  ? '31'
                  : '${data.where((r) => (r['patterns'] as num) > 0).length}',
              riderTab == 2,
              () => setState(() => riderTab = 2),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: _search('Search rider name or ID…', width: 340),
              ),
            ),
            const SizedBox(width: 12),
            _select(
              riderSort,
              ['Risky events', 'Name'],
              (v) => setState(() {
                riderSort = v;
                sortTouched = true;
              }),
              width: 215,
              fontSize: 13.5,
              label: 'Sort: $riderSort',
            ),
          ],
        ),
        const SizedBox(height: 26),
        _Card(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Table(
                headings: const [
                  'RIDER',
                  'STATUS',
                  'TRIPS TODAY',
                  'RISKY EVENTS',
                  'DEVICE ASSOCIATION',
                  'PATTERN FLAG',
                  '',
                ],
                widths: const [.24, .12, .11, .12, .175, .145, .09],
                rowHeight: 80,
                headingHeight: 54,
                rows: filtered
                    .skip(page * 8)
                    .take(8)
                    .map(
                      (r) => <Widget>[
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 22,
                              backgroundColor: C.pale,
                              child: Text(
                                _initials('${r['name']}'),
                                style: tx(
                                  11.5,
                                  color: C.purple,
                                  weight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _twoLines(
                                '${r['name']}',
                                publicIdDisplay(r),
                                bold: true,
                              ),
                            ),
                          ],
                        ),
                        _pill(
                          '${r['status']}',
                          r['status'] == 'On trip'
                              ? const Color(0xFF009B54)
                              : C.muted,
                          fontSize: 12,
                        ),
                        Text(
                          '${r['trips']}',
                          style: tx(13.5, weight: FontWeight.w700),
                        ),
                        Text(
                          '${r['events']}',
                          style: tx(13.5, weight: FontWeight.w700),
                        ),
                        Row(
                          children: [
                            const Icon(
                              Icons.two_wheeler,
                              size: 18,
                              color: C.purple,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _twoLines(
                                '${r['motorcycle'] ?? '—'}',
                                '${r['device'] ?? '—'}',
                                bold: true,
                              ),
                            ),
                          ],
                        ),
                        _pill(
                          (r['patterns'] as num) > 0
                              ? '${r['patterns']} potential'
                              : 'None flagged',
                          (r['patterns'] as num) > 0 ? C.purple : C.muted,
                          fontSize: 12,
                        ),
                        _textButton('Review trips', () {
                          s.selectedEntity = r;
                          widget.navigate('rider-trips');
                        }),
                      ],
                    )
                    .toList(),
                emptyMessage: 'No riders match this view.',
              ),
              const SizedBox(height: 26),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Showing ${math.min(filtered.length, 8)} of ${preview ? 58 : filtered.length} riders',
                      style: tx(13, color: C.muted),
                    ),
                  ),
                  _smallButton(
                    'Previous',
                    page > 0 ? () => setState(() => page--) : null,
                    outlined: true,
                    fontSize: 13.5,
                  ),
                  const SizedBox(width: 10),
                  _smallButton(
                    'Next',
                    (page + 1) * 8 < filtered.length
                        ? () => setState(() => page++)
                        : null,
                    fontSize: 13.5,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _riderTrips() {
    final actual = s.selectedEntity?['id'] == null
        ? s.trips
        : s.trips.where((t) => t.riderId == s.selectedEntity!['id']).toList();
    const ids = [
      '1045',
      '1039',
      '1034',
      '0996',
      '0981',
      '0960',
      '0955',
      '0921',
      '0915',
      '0890',
      '0861',
      '0850',
      '0828',
      '0817',
    ];
    const dates = [
      'Today · 09:05',
      'Today · 07:40',
      'Today · 06:55',
      'Tue 13 · 17:20',
      'Tue 13 · 14:05',
      'Mon 12 · 10:30',
      'Mon 12 · 08:15',
      'Sun 11 · 16:10',
      'Sun 11 · 11:20',
      'Sat 10 · 13:30',
      'Fri 9 · 15:40',
      'Fri 9 · 09:50',
      'Thu 8 · 16:30',
      'Thu 8 · 10:05',
    ];
    const routes = [
      'Al-Balad → Al-Hamra',
      'Al-Rawdah → Al-Balad',
      'Al-Hamra → Al-Rawdah',
      'Al-Balad → Palestine St.',
      'Al-Hamra → Al-Balad',
      'Al-Rawdah → Al-Hamra',
      'Al-Balad → Al-Rawdah',
      'Al-Balad → Al-Rawdah',
      'Al-Hamra → Al-Balad',
      'Al-Rawdah → Al-Hamra',
      'Al-Balad → Al-Hamra',
      'Al-Hamra → Al-Rawdah',
      'Al-Rawdah → Al-Balad',
      'Al-Balad → Al-Hamra',
    ];
    const durations = [31, 22, 18, 26, 24, 35, 19, 41, 20, 28, 23, 27, 30, 28];
    const counts = [2, 0, 1, 1, 1, 1, 0, 3, 0, 0, 0, 0, 0, 0];
    final visibleRows =
        List.generate(preview ? 14 : actual.length, (ordinal) {
              final i = tripSort == 'Oldest'
                  ? (preview ? 14 : actual.length) - 1 - ordinal
                  : ordinal;
              final t = preview ? null : actual[i];
              final n = preview
                  ? counts[i]
                  : s.events.where((e) => e['trip_id'] == t!.id).length;
              return {'index': i, 'trip': t, 'events': n};
            })
            .where(
              (r) =>
                  (tripTab == 0 || (r['events'] as int) > 0) &&
                  (filter == 'All event types' ||
                      events.any(
                        (e) =>
                            e['trip_id'] ==
                                (preview
                                    ? 'TRP-${ids[r['index'] as int]}'
                                    : (r['trip'] as DeliveryTrip).id) &&
                            e['kind'] == filter,
                      )) &&
                  (preview ||
                      _withinPeriod(
                        (r['trip'] as DeliveryTrip).toJson()['started_at'],
                      )) &&
                  (preview
                          ? 'TRP-${ids[r['index'] as int]} ${routes[r['index'] as int]}'
                          : '${(r['trip'] as DeliveryTrip).id} ${(r['trip'] as DeliveryTrip).pickup} ${(r['trip'] as DeliveryTrip).destination}')
                      .toLowerCase()
                      .contains(search.toLowerCase()),
            )
            .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          children: [
            _tab(
              'All trips',
              preview ? '14' : '${actual.length}',
              tripTab == 0,
              () => setState(() => tripTab = 0),
            ),
            _tab(
              'Risky events',
              preview
                  ? '9'
                  : '${s.events.where((e) => actual.any((t) => t.id == e['trip_id'])).length}',
              tripTab == 1,
              () => setState(() => tripTab = 1),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _filterBar(searchHint: 'Search by trip ID or route…', sort: true),
        const SizedBox(height: 18),
        _Card(
          padding: const EdgeInsets.fromLTRB(24, 12, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Table(
                headings: const [
                  'TRIP',
                  'ROUTE',
                  'DURATION',
                  'RISKY EVENTS',
                  'RISK LEVEL',
                  '',
                ],
                widths: const [.205, .25, .10, .12, .24, .085],
                headingHeight: 44,
                rowHeight: 50,
                rows: visibleRows.map((r) {
                  final i = r['index'] as int,
                      t = r['trip'] as DeliveryTrip?,
                      n = r['events'] as int;
                  return <Widget>[
                    _twoLines(
                      preview ? dates[i] : _tripDate(t!.id),
                      preview ? 'TRP-${ids[i]}' : _shortId(t!.id),
                      bold: true,
                      subtitleSize: 11,
                    ),
                    Text(
                      preview ? routes[i] : '${t!.pickup} → ${t.destination}',
                      style: tx(13.5, weight: FontWeight.w700),
                    ),
                    Row(
                      children: [
                        const Icon(Icons.access_time, size: 15, color: C.muted),
                        const SizedBox(width: 6),
                        Text(
                          preview
                              ? '${durations[i]} min'
                              : _duration(t!.toJson()),
                          style: tx(13.5, weight: FontWeight.w700),
                        ),
                      ],
                    ),
                    Text(
                      '$n',
                      style: tx(
                        13.5,
                        weight: n > 0 ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                    _pill(
                      preview
                          ? (n >= 3
                                ? 'High'
                                : n > 0
                                ? 'Medium'
                                : 'Clean')
                          : '—',
                      preview
                          ? (n >= 3
                                ? _eventColors[0]
                                : n > 0
                                ? const Color(0xFFF59E0B)
                                : C.green)
                          : C.muted,
                      fontSize: 12,
                    ),
                    _textButton('Review trip', () => _openTrip(t)),
                  ];
                }).toList(),
                emptyMessage: 'No recorded trips yet.',
              ),
              const SizedBox(height: 24),
              Text(
                preview
                    ? 'Showing all 14 trips from the last 7 days · Total 6h12m'
                    : 'Showing ${visibleRows.length} recorded trips',
                style: tx(12, color: C.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tripReview() {
    final detail = s.tripDetail, t = s.selectedTrip;
    final points = <LatLng>[];
    for (final p in detail['samples'] as List? ?? []) {
      if (p['fix_ok'] == 1 && p['latitude'] != null && p['longitude'] != null) {
        points.add(
          LatLng(
            (p['latitude'] as num).toDouble(),
            (p['longitude'] as num).toDouble(),
          ),
        );
      }
    }
    final tripEvents = preview
        ? [
            {
              'kind': 'Trip started',
              'time': '09:05 · Al-Balad',
              'color': C.purple,
            },
            {
              'kind': 'Harsh braking',
              'time': '09:11 · King Road · deceleration 0.52 g',
              'color': const Color(0xFFDA8B00),
              'severity': 'Medium',
            },
            {
              'kind': 'Over speed limit',
              'time': '09:16 · Al-Hamra · 74 km/h in a 60 km/h zone',
              'color': const Color(0xFFD6403F),
              'severity': 'High',
            },
            {
              'kind': 'Trip ended',
              'time': '09:23 · Al-Hamra',
              'color': C.purple,
            },
          ]
        : (detail['events'] as List? ?? [])
              .map(
                (v) => {
                  ...Map<String, dynamic>.from(v),
                  'time': _time(v['captured_at']),
                  'color': _eventColors[0],
                },
              )
              .toList();
    if (!preview) {
      if (detail['started_at'] != null) {
        tripEvents.insert(0, {
          'kind': 'Trip started',
          'time': _time(detail['started_at']),
          'color': C.purple,
        });
      }
      if (detail['completed_at'] != null) {
        tripEvents.add({
          'kind': 'Trip ended',
          'time': _time(detail['completed_at']),
          'color': C.purple,
        });
      }
    }
    final detailDistanceM = (detail['distance_m'] as num?)?.toDouble() ?? 0;
    final recordedDistanceKm = detailDistanceM > 0
        ? detailDistanceM / 1000
        : t?.distance ?? 0;
    final speeds = (detail['samples'] as List? ?? [])
        .where((p) => p['speed_mps'] is num)
        .map((p) => (p['speed_mps'] as num).toDouble() * 3.6)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grid(
          [
            _simpleStat(
              'DISTANCE',
              preview
                  ? '4.9 km'
                  : points.isEmpty && recordedDistanceKm <= 0
                  ? '—'
                  : '${recordedDistanceKm.toStringAsFixed(2)} km',
            ),
            _simpleStat('DURATION', preview ? '18 min' : _duration(detail)),
            _simpleStat(
              'MAX SPEED',
              preview
                  ? '74 km/h'
                  : speeds.isEmpty
                  ? '—'
                  : '${speeds.reduce(math.max).round()} km/h',
              subtitle: preview
                  ? 'Limit 60 km/h in Al-Hamra'
                  : t?.speedLimitKph != null
                  ? 'Limit ${t!.speedLimitKph!.round()} km/h'
                  : null,
            ),
            _simpleStat(
              'ROUTE COMPLIANCE',
              preview ? '96%' : '—',
              subtitle: preview ? '0 deviations' : null,
            ),
            _simpleStat(
              'TRIP SCORE',
              preview ? '78' : '—',
              subtitle: preview ? 'Good ride, with 2 events' : null,
            ),
          ],
          min: 175,
          max: 5,
          gap: 14,
        ),
        const SizedBox(height: 22),
        _split(
          _Card(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(
                  'Route and events',
                  titleSize: 18,
                  subtitleSize: 13,
                  subtitle: 'Light line: assigned route. Dark line: route actually ridden.',
                  trailing: _legend(
                    'Event',
                    _eventColors[0],
                    fontSize: 12,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                preview
                    ? _ReferenceMap(
                        asset: roadMapAsset,
                        height: 430,
                        route: true,
                      )
                    : LiveMap(
                        key: s.demoMode
                            ? ValueKey((detail['id'], points.isEmpty))
                            : null,
                        points: points,
                        height: 430,
                      ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 16,
                  runSpacing: 10,
                  children: [
                    _lineLegend('Assigned route', const Color(0xFFCDB5F9)),
                    _lineLegend('Actual route', C.purple),
                    _legend(
                      'Medium event',
                      const Color(0xFFDA8B00),
                      fontSize: 12,
                      weight: FontWeight.w700,
                    ),
                    _legend(
                      'High event',
                      const Color(0xFFD6403F),
                      fontSize: 12,
                      weight: FontWeight.w700,
                    ),
                  ],
                ),
              ],
            ),
          ),
          _Card(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 513),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _section(
                    'Event timeline',
                    titleSize: 18,
                    subtitleSize: 13,
                    subtitle: 'What happened during this trip, in order',
                  ),
                  const SizedBox(height: 16),
                  for (final e in tripEvents)
                    _timeline(
                      e['kind'].toString(),
                      e['time'].toString(),
                      e['color'] as Color,
                      severity: e['severity']?.toString(),
                    ),
                  if (tripEvents.isEmpty) _empty('No events in this trip.'),
                  const SizedBox(height: 56),
                  _notice(
                    Icons.info_outline,
                    preview
                        ? 'Pattern note: over-speed events were also recorded near Al-Hamra by 3 other riders this week.'
                        : 'Review recorded observations before interpreting a rider pattern.',
                    height: 68,
                    icon: false,
                  ),
                  const SizedBox(height: 14),
                  _smallButton(
                    'Open in Risk Hotspots',
                    () => widget.navigate('risk-hotspots'),
                    outlined: true,
                    fontSize: 14,
                  ),
                ],
              ),
            ),
          ),
          ratio: .62,
          gap: 20,
        ),
      ],
    );
  }

  Widget _patterns() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _notice(
        Icons.trending_up,
        'A potential rider-related pattern is a set of risky events by the same rider across different locations. It does not prove unsafe driving or establish the cause.',
        height: 64,
      ),
      const SizedBox(height: 32),
      _split(
        _Card(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 604),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(
                  'Detected pattern examples',
                  subtitleSize: 13,
                  subtitle: 'Select a pattern to inspect its locations and contributing observations.',
                ),
                const SizedBox(height: 38),
                for (final p in patterns.where(
                  (p) =>
                      filter == 'All event types' ||
                      '${p['kind']}'.contains(filter),
                ))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: _tinted(
                      child: Row(
                        children: [
                          _iconBox(Icons.trending_up),
                          const SizedBox(width: 16),
                          Expanded(
                            child: _twoLines(
                              '${p['rider']} · ${p['kind']}',
                              '${p['events']} events across ${p['locations'] ?? p['trips'] ?? '—'} ${preview ? 'locations' : 'trips'} · ${p['id'] ?? ''}',
                              bold: true,
                              titleSize: 14.5,
                            ),
                          ),
                          const SizedBox(width: 12),
                          _pill('Potential', C.purple, fontSize: 12),
                          const SizedBox(width: 16),
                          _textButton('Review', () {
                            s.selectedEntity = p;
                            widget.navigate('pattern-details');
                          }),
                        ],
                      ),
                      padding: 20,
                      height: 118,
                    ),
                  ),
                if (patterns.isEmpty)
                  _empty('No repeated patterns recorded yet.'),
                const SizedBox(height: 58),
                Text(
                  'Showing ${patterns.length} example patterns of ${preview ? 31 : patterns.length}',
                  style: tx(12.5, color: C.muted),
                ),
              ],
            ),
          ),
        ),
        _Card(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 604),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(
                  'How to interpret this analysis',
                  subtitleSize: 13,
                  subtitle: 'The evidence matters more than the raw count.',
                ),
                const SizedBox(height: 32),
                for (final p in [
                  (
                    '1. Same rider',
                    'The observations share a rider ID across different trip IDs.',
                  ),
                  (
                    '2. Different type of event',
                    'For example, harsh braking, then sudden acceleration, then speeding by the same rider.',
                  ),
                  (
                    '3. Different locations',
                    'Patterns are observed on more than one road segment.',
                  ),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _tinted(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.$1, style: tx(14, weight: FontWeight.w700)),
                          const SizedBox(height: 12),
                          Text(
                            p.$2,
                            style: tx(
                              12.5,
                              color: C.muted,
                            ).copyWith(height: 1.8),
                          ),
                        ],
                      ),
                      padding: 18,
                    ),
                  ),
                _notice(
                  Icons.info_outline,
                  'No numeric risk score or severity level is assumed without an agreed analysis approach.',
                  height: 90,
                  icon: false,
                ),
              ],
            ),
          ),
        ),
        ratio: .634,
        gap: 24,
      ),
    ],
  );
  Widget _patternDetails() {
    final p = s.selectedEntity;
    final locations = preview
        ? ['King Road', 'Al-Hamra', 'Al-Balad', 'Al-Rawdah']
        : <String>[];
    final evidence = preview
        ? [
            ('TRP-1043', 'King Road', null),
            ('TRP-1021', 'Al-Hamra', null),
            ('TRP-0990', 'Al-Balad', null),
          ]
        : s.events
              .where(
                (e) =>
                    (p?['rider_id'] != null
                        ? e['rider_id'] == p!['rider_id']
                        : e['rider'] == p?['rider']) &&
                    e['kind'] == p?['kind'],
              )
              .map(
                (e) => (
                  _shortId(e['trip_id']?.toString()),
                  _coordinates(e),
                  e['trip_id']?.toString(),
                ),
              )
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grid(
          [
            _Kpi(
              'RECORDED EVENTS',
              '${preview ? 6 : p?['events'] ?? 0}',
              '',
              Icons.warning_amber_rounded,
              _eventColors[0],
              large: true,
            ),
            _Kpi(
              'DISTINCT LOCATIONS',
              preview ? '4' : '—',
              '',
              Icons.location_on_outlined,
              _eventColors[3],
              large: true,
            ),
          ],
          min: 300,
          max: 2,
          gap: 16,
        ),
        const SizedBox(height: 30),
        _split(
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(
                  'Observed locations',
                  subtitleSize: 13,
                  subtitle: 'Separate locations support a rider-related pattern hypothesis.',
                ),
                const SizedBox(height: 28),
                for (var i = 0; i < locations.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _tinted(
                      child: Row(
                        children: [
                          _number(i + 1, fontSize: 14),
                          const SizedBox(width: 16),
                          Expanded(
                            child: _twoLines(
                              locations[i],
                              'Harsh braking · linked rider RD-20377',
                              bold: true,
                              titleSize: 14,
                              subtitleSize: 12,
                            ),
                          ),
                          _pill('Location ${i + 1}', C.purple, fontSize: 12),
                        ],
                      ),
                      height: 82,
                    ),
                  ),
                if (locations.isEmpty)
                  _empty(
                    'Review the recorded coordinates in the associated trips.',
                  ),
                const SizedBox(height: 20),
                _notice(
                  Icons.info_outline,
                  'This is a possible rider-associated pattern, not a conclusion that the rider caused the events.',
                  height: 68,
                  icon: false,
                  fontSize: 12.5,
                ),
              ],
            ),
          ),
          _Card(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 554),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _section(
                    'Evidence and associated trips',
                    subtitleSize: 13,
                    subtitle: 'Inspect the trip records used for review.',
                  ),
                  const SizedBox(height: 36),
                  for (var i = 0; i < evidence.length; i++)
                    _timeline(
                      evidence[i].$1,
                      '${evidence[i].$2} · harsh braking',
                      i == 1 ? _eventColors[1] : _eventColors[0],
                      action: () => _openTrip(
                        s.trips
                            .where((t) => t.id == evidence[i].$3)
                            .firstOrNull,
                      ),
                    ),
                  const SizedBox(height: 52),
                  const Divider(color: C.pale),
                  const SizedBox(height: 16),
                  _smallButton('Review rider profile', () {
                    final matches = s.riders
                        .where(
                          (r) => p?['rider_id'] != null
                              ? r['id'] == p!['rider_id']
                              : r['name'] == p?['rider'],
                        )
                        .toList();
                    if (!preview && matches.length != 1) {
                      toast(context, 'The related rider is unavailable.');
                      return;
                    }
                    s.selectedEntity =
                        matches.firstOrNull ??
                        {'id': p?['rider_id'], 'name': p?['rider']};
                    widget.navigate('rider-trips');
                  }, outlined: true),
                ],
              ),
            ),
          ),
          ratio: .62,
          gap: 24,
        ),
      ],
    );
  }

  Widget _hotspots() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _notice(
        Icons.location_on_outlined,
        'Potential hotspots are based on recurring same-type events across different riders in the same road segment. High traffic volume could also influence event counts.',
        height: 48,
        bold: true,
        fontSize: 12.5,
      ),
      const SizedBox(height: 26),
      _split(
        _Card(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _section(
                'Hotspot map',
                subtitleSize: 13,
                subtitle: 'Tap a marker to inspect its contributing riders and trip records.',
                trailing: _pill(
                  '${preview ? 9 : hotspots.length} total · ${math.min(4, hotspots.length)} shown',
                  C.purple,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 16),
              preview
                  ? _ReferenceMap(
                      asset: districtMapAsset,
                      height: 426,
                      markers: const [
                        Offset(.62, .43),
                        Offset(.2, .1),
                        Offset(.27, .83),
                        Offset(.63, .73),
                      ],
                      onMarker: (i) => _openHotspot(
                        hotspots[(i - 1).clamp(0, hotspots.length - 1)],
                      ),
                      caption: true,
                      captionFontSize: 10.5,
                    )
                  : LiveMap(
                      height: 426,
                      numberedMarkers: true,
                      onLocationTap: _openHotspot,
                      locations: hotspots
                          .where(
                            (p) =>
                                p['latitude'] is num && p['longitude'] is num,
                          )
                          .take(4)
                          .toList(),
                    ),
            ],
          ),
        ),
        _Card(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 489),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: _section(
                    'Ranked hotspot examples',
                    subtitleSize: 12.5,
                    subtitle: 'Ordered by number of events, not a risk score.',
                  ),
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < hotspots.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _tinted(
                      padding: 14,
                      child: Row(
                        children: [
                          _number(i + 1, fontSize: 14),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  hotspotName(hotspots[i]),
                                  style: tx(13.5, weight: FontWeight.w700),
                                ),
                                Text(
                                  '${hotspots[i]['events']} similar events · ${hotspots[i]['riders']} different riders',
                                  style: tx(11.5, color: C.muted),
                                ),
                                const SizedBox(height: 4),
                                _legend(
                                  '${hotspots[i]['kind'] ?? 'Recorded event'}',
                                  i.isEven ? _eventColors[0] : _eventColors[1],
                                  fontSize: 11.5,
                                  weight: FontWeight.w700,
                                ),
                              ],
                            ),
                          ),
                          _textButton(
                            'Review',
                            () => _openHotspot(hotspots[i]),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (hotspots.isEmpty)
                  _empty('No repeated locations recorded yet.'),
                const SizedBox(height: 28),
                Text(
                  'Frequency is descriptive; it is not normalized by traffic exposure.',
                  style: tx(11, color: C.muted),
                ),
              ],
            ),
          ),
        ),
        ratio: .6558,
        gap: 24,
      ),
    ],
  );
  Widget _hotspotDetails() {
    final h = s.selectedEntity;
    final contributors = preview
        ? [
            {'name': 'Ahmed Al-Harbi', 'id': 'RD-20418', 'events': 2},
            {'name': 'Khalid Nasser', 'id': 'RD-20377', 'events': 1},
            {'name': 'Yousef Qahtani', 'id': 'RD-20290', 'events': 1},
            {'name': 'Majed Alzahrani', 'id': 'RD-20463', 'events': 2},
            {'name': 'Saad Alghamdi', 'id': 'RD-20512', 'events': 1},
          ]
        : s.riders
              .where(
                (r) => s.events.any(
                  (e) => e['rider_id'] == r['id'] && _nearHotspot(e, h),
                ),
              )
              .map(
                (r) => {
                  ...r,
                  'events': s.events
                      .where(
                        (e) => e['rider_id'] == r['id'] && _nearHotspot(e, h),
                      )
                      .length,
                },
              )
              .toList();
    final eventCount = preview ? 7 : (h?['events'] as num?)?.toInt() ?? 0;
    final map = preview
        ? _ReferenceMap(
            asset: districtMapAsset,
            height: 324,
            imageAlignment: Alignment.bottomCenter,
            markerSize: 52,
            captionFontSize: 10.5,
            markers: const [
              Offset(.607288, .091883),
              Offset(.313765, .358975),
              Offset(.647773, .497864),
              Offset(.237854, .572648),
            ],
            onMarker: (i) => _showRider(
              contributors[(i - 1).clamp(0, contributors.length - 1)],
            ),
            caption: true,
          )
        : LiveMap(
            height: 324,
            latitude: (h?['latitude'] as num?)?.toDouble(),
            longitude: (h?['longitude'] as num?)?.toDouble(),
            numberedMarkers: true,
            locations: s.events
                .where((e) => _nearHotspot(e, h))
                .take(4)
                .map((e) => {...e, 'name': e['rider']})
                .toList(),
            onLocationTap: (location) {
              final rider = contributors
                  .where((r) => r['id'] == location['rider_id'])
                  .firstOrNull;
              if (rider != null) _showRider(rider);
            },
          );
    Widget panel(Widget child, EdgeInsets padding) => DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: C.border.withValues(alpha: .6)),
      ),
      child: Padding(padding: padding, child: child),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grid(
          [
            _hotspotStat('SIMILAR EVENTS', '$eventCount'),
            _hotspotStat(
              'DIFFERENT RIDERS',
              '${preview ? 5 : h?['riders'] ?? 0}',
            ),
            _hotspotStat(
              'EVENT TYPE',
              preview
                  ? 'Sudden Acceleration'
                  : '${h?['kind'] ?? 'Recorded events'}',
              event: true,
            ),
          ],
          min: 250,
          max: 3,
          gap: 16,
        ),
        const SizedBox(height: 24),
        _split(
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _hotspotSection(
                  'Location overview',
                  'Click a number to see the riders who had events at that point.',
                  height: 58,
                  baseline: 20.436,
                ),
                map,
                const SizedBox(height: 18),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7E0),
                    border: Border.all(color: const Color(0xFFF5E3A8)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SizedBox(
                    height: 44,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Repeated events at this location are a signal for review, not proof that the road itself caused the behavior.',
                          style: tx(12.5, color: const Color(0xFF8A6A10)),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const EdgeInsets.fromLTRB(20, 20, 20, 22),
          ),
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _hotspotSection(
                  'Contributing evidence',
                  'Riders with events at this hotspot.',
                  height: 68,
                  baseline: 24.436,
                ),
                SizedBox(
                  height: 322,
                  child: ListView.separated(
                    padding: EdgeInsets.zero,
                    itemCount: contributors.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => _hotspotContributor(contributors[i]),
                  ),
                ),
                const SizedBox(height: 10),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: C.pale,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: SizedBox(
                    height: 48,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          preview
                              ? '7 events in total from 5 different riders.\nAll examples are fictional.'
                              : '$eventCount recorded events from ${contributors.length} different riders.',
                          style: tx(
                            12,
                            color: C.purple,
                          ).copyWith(height: 16 / 12),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const EdgeInsets.fromLTRB(16, 16, 16, 22),
          ),
          ratio: 724 / 1104,
          gap: 24,
        ),
      ],
    );
  }

  Widget _hotspotHeader(double width) {
    final narrow = width < 600;
    return SizedBox(
      height: narrow ? 98 : 70,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: 40,
            height: 40,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                backgroundColor: Colors.white,
                side: const BorderSide(color: C.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => widget.navigate('risk-hotspots'),
              child: const Icon(Icons.chevron_left, size: 24),
            ),
          ),
          Positioned(
            left: 56,
            right: 80,
            top: 0,
            child: Baseline(
              baseline: 43.108,
              baselineType: TextBaseline.alphabetic,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tx(26, weight: FontWeight.w700),
              ),
            ),
          ),
          Positioned(
            left: 56,
            right: 0,
            top: 0,
            child: Baseline(
              baseline: 64.508,
              baselineType: TextBaseline.alphabetic,
              child: Text(
                subtitle,
                maxLines: narrow ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: tx(13.5, color: C.muted),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 11,
            width: 70,
            height: 24,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: C.purple.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Text(
                  preview
                      ? 'HS-08'
                      : _shortId(s.selectedEntity?['id']?.toString()),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tx(12, color: C.purple, weight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hotspotStat(String label, String value, {bool event = false}) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: C.border.withValues(alpha: .6)),
        ),
        child: SizedBox(
          height: 92,
          child: Stack(
            children: [
              Positioned(
                left: 24,
                right: 24,
                top: 0,
                child: Baseline(
                  baseline: 34.488,
                  baselineType: TextBaseline.alphabetic,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: tx(
                      11,
                      color: const Color(0xFF8A84A3),
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (event)
                Positioned(
                  left: 24,
                  top: 60,
                  width: 12,
                  height: 12,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Color(0xFFF59E0B),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              Positioned(
                left: event ? 44 : 24,
                right: 24,
                top: 0,
                child: Baseline(
                  baseline: event ? 72.66 : 73.24,
                  baselineType: TextBaseline.alphabetic,
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tx(event ? 20 : 30, weight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
  Widget _hotspotSection(
    String title,
    String subtitle, {
    required double height,
    required double baseline,
  }) => SizedBox(
    height: height,
    child: Stack(
      children: [
        Positioned(
          left: 8,
          right: 0,
          top: 0,
          child: Baseline(
            baseline: baseline,
            baselineType: TextBaseline.alphabetic,
            child: Text(title, style: tx(17, weight: FontWeight.w700)),
          ),
        ),
        Positioned(
          left: 8,
          right: 0,
          top: 0,
          child: Baseline(
            baseline: baseline + 19.868,
            baselineType: TextBaseline.alphabetic,
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tx(13, color: C.muted),
            ),
          ),
        ),
      ],
    ),
  );
  Widget _hotspotContributor(Map<String, dynamic> r) => DecoratedBox(
    decoration: BoxDecoration(
      color: C.bg,
      border: Border.all(color: C.border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: SizedBox(
      height: 58,
      child: Stack(
        children: [
          Positioned(
            left: 13,
            top: 12,
            width: 34,
            height: 34,
            child: CircleAvatar(
              backgroundColor: C.pale,
              child: Text(
                _initials('${r['name']}'),
                style: tx(11.5, color: C.purple, weight: FontWeight.w700),
              ),
            ),
          ),
          Positioned(
            left: 58,
            right: 70,
            top: 0,
            child: Baseline(
              baseline: 26.508,
              baselineType: TextBaseline.alphabetic,
              child: Text(
                '${r['name']}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tx(13.5, weight: FontWeight.w700),
              ),
            ),
          ),
          Positioned(
            left: 58,
            right: 70,
            top: 0,
            child: Baseline(
              baseline: 44.192,
              baselineType: TextBaseline.alphabetic,
              child: Text(
                '${_publicRider(r['id']?.toString(), r)} · ${r['events']} ${r['events'] == 1 ? 'event' : 'events'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tx(11.5, color: C.muted),
              ),
            ),
          ),
          Positioned(
            right: 12,
            top: 0,
            bottom: 0,
            child: InkWell(
              onTap: () => _showRider(r),
              child: Baseline(
                baseline: 34.304,
                baselineType: TextBaseline.alphabetic,
                child: Text(
                  'Review',
                  style: tx(13, color: C.purple, weight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _reports() => _split(
    _Card(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 84,
            child: Stack(
              children: [
                Baseline(
                  baseline: 16.844,
                  baselineType: TextBaseline.alphabetic,
                  child: Text(
                    'Report filters',
                    style: tx(18, weight: FontWeight.w700),
                  ),
                ),
                Baseline(
                  baseline: 36.304,
                  baselineType: TextBaseline.alphabetic,
                  child: Text(
                    'Choose what to include in the report.',
                    style: tx(13, color: C.muted),
                  ),
                ),
                Baseline(
                  baseline: 74.192,
                  baselineType: TextBaseline.alphabetic,
                  child: Text(
                    'REPORT TYPE',
                    style: tx(11.5, color: C.muted, weight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          _grid(
            [
              for (final item in const [
                ('Trips', 'trips', Icons.route_outlined),
                ('Riders', 'riders', Icons.people_outline),
                ('Risky events', 'risky-events', Icons.warning_amber_rounded),
                (
                  'Route compliance',
                  'route-compliance',
                  Icons.check_circle_outline,
                ),
                ('Rider patterns', 'rider-patterns', Icons.trending_up),
                ('Risk hotspots', 'risk-hotspots', Icons.location_on_outlined),
              ])
                _choice(
                  item.$1,
                  item.$3,
                  reportType == item.$1,
                  () => _changeReport(() => reportType = item.$1),
                  iconWidget: SvgPicture.asset(
                    'assets/artwork/manager/glyphs/reports-${item.$2}.svg',
                    width: 22,
                    height: 22,
                    colorFilter: ColorFilter.mode(
                      reportType == item.$1 ? Colors.white : C.purple,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
            ],
            min: 180,
            max: 3,
            gap: 12,
            runGap: 10,
          ),
          const SizedBox(height: 14),
          _grid(
            [
              _reportField(
                'PERIOD',
                _select(
                  period,
                  ['Last 7 days', 'Last 30 days', 'This month'],
                  (v) => _changeReport(() => period = v),
                  height: 46,
                  fontSize: 14,
                  icon: Icons.calendar_month_outlined,
                ),
              ),
              _reportField(
                'RIDER',
                _select(
                  riderFilter,
                  [
                    'All riders',
                    ...{
                      ...s.riders.map((r) => r['id'].toString()),
                      if (preview) ..._referenceNames,
                    },
                  ],
                  (v) => _changeReport(() => riderFilter = v),
                  height: 46,
                  fontSize: 14,
                  icon: Icons.people_outline,
                  displayValues: {
                    for (final r in s.riders)
                      r['id'].toString(): r['name'].toString(),
                  },
                ),
              ),
            ],
            min: 250,
            max: 2,
            gap: 12,
          ),
          const SizedBox(height: 12),
          _reportField(
            'EVENT TYPE',
            _select(
              filter,
              ['All event types', ...eventTypes],
              (v) => _changeReport(() => filter = v),
              height: 46,
              fontSize: 14,
              icon: Icons.warning_amber_rounded,
            ),
          ),
          const SizedBox(height: 28),
          _reportFieldLabel('FORMAT'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in ['PDF', 'CSV', 'Excel'])
                SizedBox(
                  width: 110,
                  height: 42,
                  child: OutlinedButton(
                    onPressed: () => setState(() => format = f),
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      backgroundColor: format == f ? C.purple : Colors.white,
                      foregroundColor: format == f ? Colors.white : C.ink,
                      side: BorderSide(
                        color: format == f ? C.purple : const Color(0xFFE3DCF5),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      f,
                      style: tx(
                        14,
                        weight: FontWeight.w700,
                        color: format == f ? Colors.white : C.ink,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          const Divider(height: 1, thickness: 1, color: Color(0xFFF0EBFA)),
          const SizedBox(height: 12),
          SizedBox(
            height: 27,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Icon(Icons.lock_outline, size: 14, color: C.muted),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Baseline(
                    baseline: 14.6,
                    baselineType: TextBaseline.alphabetic,
                    child: Text(
                      "Reports include only your company's trips and riders.",
                      style: tx(12.5, color: C.muted),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    _reportSummaryCard(),
    ratio: 720 / 1104,
    gap: 24,
  );
  Widget _reportFieldLabel(String label) => SizedBox(
    height: 22,
    child: Baseline(
      baseline: 12.192,
      baselineType: TextBaseline.alphabetic,
      child: Text(
        label,
        style: tx(11.5, color: C.muted, weight: FontWeight.w700),
      ),
    ),
  );
  Widget _reportField(String label, Widget control) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [_reportFieldLabel(label), control],
  );
  Widget _reportSummaryCard() => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-1, -1),
          end: Alignment(1.656615, .343393),
          colors: [Color(0xFF8B5CF6), Color(0xFF5B21B6), Color(0xFF2A0E6B)],
          stops: [0, .45, 1],
        ),
      ),
      child: SizedBox(
        height: 540,
        child: Stack(
          children: [
            Positioned(
              right: -80,
              top: -80,
              width: 220,
              height: 220,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .07),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              right: -40,
              top: -40,
              width: 140,
              height: 140,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .07),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            _reportSummaryText(
              'REPORT SUMMARY',
              40.192,
              11.5,
              color: Colors.white70,
              weight: FontWeight.w700,
            ),
            _reportSummaryText(reportType, 76.792, 24, weight: FontWeight.w700),
            _reportSummaryText(
              '$period · ${_reportRiderLabel()} · $format',
              100.304,
              13,
              color: Colors.white70,
            ),
            Positioned(
              left: 28,
              right: 28,
              top: 0,
              child: Baseline(
                baseline: 174.48,
                baselineType: TextBaseline.alphabetic,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      preview
                          ? '142'
                          : (_reportSummary?['record_count']?.toString() ??
                                '—'),
                      style: tx(
                        60,
                        color: Colors.white,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'records',
                      style: tx(
                        16,
                        color: Colors.white70,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 28,
              right: 28,
              top: 196,
              height: 1,
              child: ColoredBox(color: Colors.white.withValues(alpha: .2)),
            ),
            for (final row in const [
              ('Over speed limit', 57),
              ('Harsh braking', 39),
              ('Sharp swerve', 28),
              ('Route deviation', 18),
            ].indexed) ...[
              _reportSummaryText(
                row.$2.$1,
                240.508 + row.$1 * 56,
                13.5,
                weight: FontWeight.w700,
              ),
              Positioned(
                right: 28,
                top: 0,
                child: Baseline(
                  baseline: 240.508 + row.$1 * 56,
                  baselineType: TextBaseline.alphabetic,
                  child: Text(
                    preview
                        ? '${row.$2.$2}'
                        : (_reportSummary == null
                              ? '—'
                              : '${_summaryEventCount(row.$2.$1)}'),
                    style: tx(
                      13.5,
                      color: Colors.white,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 28,
                right: 28,
                top: 250 + row.$1 * 56,
                height: 6,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: preview
                        ? row.$2.$2 / 57
                        : _summaryBarValue(row.$2.$1),
                    backgroundColor: Colors.white.withValues(alpha: .18),
                    color: Colors.white,
                    minHeight: 6,
                  ),
                ),
              ),
            ],
            Positioned(
              left: 28,
              right: 28,
              top: 468,
              height: 48,
              child: FilledButton.icon(
                onPressed: busy ? null : () => run(_exportReport),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: C.purple,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: SvgPicture.asset(
                  'assets/artwork/manager/glyphs/reports-export.svg',
                  width: 22,
                  height: 22,
                  colorFilter: const ColorFilter.mode(
                    C.purple,
                    BlendMode.srcIn,
                  ),
                ),
                label: Text(
                  'Export report',
                  style: tx(15, color: C.purple, weight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _reportSummaryText(
    String value,
    double baseline,
    double size, {
    Color color = Colors.white,
    FontWeight weight = FontWeight.w400,
  }) => Positioned(
    left: 28,
    right: 28,
    top: 0,
    child: Baseline(
      baseline: baseline,
      baselineType: TextBaseline.alphabetic,
      child: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: tx(size, color: color, weight: weight),
      ),
    ),
  );
  String _reportRiderLabel() =>
      s.riders
          .where((r) => r['id'] == riderFilter)
          .firstOrNull?['name']
          ?.toString() ??
      riderFilter;
  String get _reportKind => const {
    'Trips': 'trips',
    'Riders': 'riders',
    'Risky events': 'events',
    'Route compliance': 'route_compliance',
    'Rider patterns': 'patterns',
    'Risk hotspots': 'hotspots',
  }[reportType]!;
  Map<String, String> get _reportQuery => {
    'type': _reportKind,
    'period': period == 'Last 30 days'
        ? 'last30'
        : period == 'This month'
        ? 'this_month'
        : 'last7',
    if (s.companyRecords.firstOrNull?['id'] != null)
      'company_id': s.companyRecords.first['id'].toString(),
    if (riderFilter != 'All riders') 'rider_id': riderFilter,
    if (filter != 'All event types') 'event_type': filter,
  };
  void _changeReport(VoidCallback change) {
    setState(() {
      change();
      _reportSummary = null;
      _reportSummaryKey = null;
    });
    _loadReportSummary();
  }

  Future<void> _loadReportSummary() async {
    if (preview || s.token.isEmpty || widget.screen != 'reports') return;
    final owner = s.userId, token = s.token;
    final query = Uri(queryParameters: _reportQuery).query;
    if (_reportPendingKey == query) return;
    _reportPendingKey = query;
    final generation = ++_reportGeneration;
    if (_reportSummaryKey != query) {
      _reportSummary = null;
      _reportSummaryKey = query;
    }
    try {
      final result = Map<String, dynamic>.from(
        await s.api('/reports/summary?$query'),
      );
      if (!mounted ||
          owner != s.userId ||
          token != s.token ||
          generation != _reportGeneration ||
          query != Uri(queryParameters: _reportQuery).query ||
          widget.screen != 'reports') {
        return;
      }
      setState(() => _reportSummary = result);
    } catch (_) {
      if (mounted &&
          owner == s.userId &&
          token == s.token &&
          generation == _reportGeneration) {
        setState(() => _reportSummary = null);
      }
    } finally {
      if (generation == _reportGeneration) _reportPendingKey = null;
    }
  }

  int _summaryEventCount(String label) {
    final kind =
        const {
          'Over speed limit': 'Speeding',
          'Harsh braking': 'Harsh Braking',
          'Sharp swerve': 'Sharp Swerve',
          'Route deviation': 'Route Deviation',
        }[label] ??
        label;
    final counts = _reportSummary?['event_counts'];
    if (counts is! Map) return 0;
    final entry = counts.entries
        .where((e) => e.key.toString().toLowerCase() == kind.toLowerCase())
        .firstOrNull;
    return entry?.value is num ? math.max(0, (entry!.value as num).toInt()) : 0;
  }

  double _summaryBarValue(String label) {
    final maximum = [
      'Over speed limit',
      'Harsh braking',
      'Sharp swerve',
      'Route deviation',
    ].map(_summaryEventCount).reduce(math.max);
    return maximum == 0 ? 0 : (_summaryEventCount(label) / maximum).clamp(0, 1);
  }

  Future<void> _exportReport() async {
    final owner = s.userId, token = s.token;
    final kind = _reportKind;
    final extension = format == 'Excel' ? 'xlsx' : format.toLowerCase();
    final rider = riderFilter == 'All riders'
        ? null
        : s.riders
              .where((r) => r['id'] == riderFilter || r['name'] == riderFilter)
              .firstOrNull;
    if (riderFilter != 'All riders' && rider == null) {
      throw StateError(
        'The selected rider is unavailable. Select a rider again.',
      );
    }
    final bytes = await s.exportReport(
      reportType: kind,
      format: extension,
      period: period == 'Last 30 days'
          ? 'last30'
          : period == 'This month'
          ? 'this_month'
          : 'last7',
      companyId: s.companyRecords.firstOrNull?['id']?.toString(),
      riderId: rider?['id']?.toString(),
      eventType: filter == 'All event types' ? null : filter,
    );
    if (!mounted || owner != s.userId || token != s.token) return;
    final mime = extension == 'pdf'
        ? 'application/pdf'
        : extension == 'xlsx'
        ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
        : 'text/csv;charset=utf-8';
    await downloadFile('mersad-$kind.$extension', bytes, mime);
  }

  Future<void> _loadPreferences() async {
    final owner = s.userId, token = s.token;
    if (preview ||
        token.isEmpty ||
        _preferencesWriting ||
        _preferencesLoading != null) {
      return;
    }
    final generation = ++_preferencesGeneration;
    _preferencesLoading = generation;
    try {
      final value = Map<String, dynamic>.from(await s.api('/me/preferences'));
      if (!mounted ||
          owner != s.userId ||
          token != s.token ||
          generation != _preferencesGeneration) {
        return;
      }
      setState(() {
        s.notifications = value['high_risk_alerts'] == true;
        dailySummary = value['daily_summary_email'] == true;
        language = value['language']?.toString() ?? 'English';
      });
    } catch (_) {
    } finally {
      if (_preferencesLoading == generation) _preferencesLoading = null;
    }
  }

  Future<void> _setPreference(String key, dynamic value) async {
    if (preview) {
      setState(() {
        if (key == 'high_risk_alerts') s.notifications = value as bool;
        if (key == 'daily_summary_email') dailySummary = value as bool;
        if (key == 'language') language = value as String;
      });
      return;
    }
    if (busy || _preferencesWriting) return;
    final owner = s.userId, token = s.token;
    final generation = ++_preferencesGeneration;
    _preferencesWriting = true;
    try {
      await run(() async {
        final result = Map<String, dynamic>.from(
          await s.api('/me/preferences', method: 'PATCH', body: {key: value}),
        );
        if (!mounted ||
            owner != s.userId ||
            token != s.token ||
            generation != _preferencesGeneration) {
          return;
        }
        setState(() {
          s.notifications = result['high_risk_alerts'] == true;
          dailySummary = result['daily_summary_email'] == true;
          language = result['language']?.toString() ?? 'English';
        });
        await s.save();
      });
    } finally {
      _preferencesWriting = false;
    }
  }

  Future<void> _saveSettings() async {
    if (preview) {
      await s.save();
      return;
    }
    final owner = s.userId,
        token = s.token,
        companyName = _draftCompany ?? s.companyName;
    final company = s.companyRecords.firstOrNull?['id'];
    await s.updateProfile(
      name: _draftName,
      phone: _draftPhone,
      email: _draftEmail,
      commercialRegistration: _draftRegistration,
    );
    if (owner != s.userId || token != s.token) {
      throw StateError('Account changed');
    }
    if (company != null) {
      await s.api(
        '/companies/$company',
        method: 'PATCH',
        body: {'name': companyName},
      );
    }
    if (owner != s.userId || token != s.token) {
      throw StateError('Account changed');
    }
    await s.refreshWorkspace();
    if (owner != s.userId || token != s.token) {
      throw StateError('Account changed');
    }
    await s.save();
    if (mounted && owner == s.userId && token == s.token) {
      setState(() {
        _fieldGeneration++;
        _draftName = _draftPhone = _draftEmail = _draftCompany =
            _draftRegistration = null;
      });
      toast(context, 'Changes saved');
    }
  }

  Widget _settings() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _settingsCard(
        Icons.people_outline,
        'Profile',
        'Your personal details.',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _grid(
              [
                _field(
                  'Full name',
                  preview ? 'Fleet Manager' : (_draftName ?? s.riderName),
                  onChanged: (v) => _draftName = v,
                ),
                _field(
                  'Phone number',
                  preview ? '+966 5X XXX XXXX' : (_draftPhone ?? s.phone),
                  onChanged: (v) => _draftPhone = v,
                ),
              ],
              min: 220,
              max: 2,
              gap: 20,
            ),
            const SizedBox(height: 8),
            _field(
              'Work email',
              preview ? 'manager@company.com' : (_draftEmail ?? s.email),
              onChanged: (v) => _draftEmail = v,
            ),
            const SizedBox(height: 38),
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 150,
                child: _smallButton(
                  'Save changes',
                  busy
                      ? null
                      : () => run(() async {
                          await _saveSettings();
                        }),
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
        height: 282,
      ),
      const SizedBox(height: 20),
      _settingsCard(
        Icons.grid_view_outlined,
        'Company',
        'Your company details and Company Code.',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _grid(
              [
                _field(
                  'Company name',
                  preview
                      ? 'Demo Delivery Co'
                      : (_draftCompany ?? s.companyName),
                  onChanged: (v) => _draftCompany = v,
                ),
                _field(
                  'Commercial registration no.',
                  preview
                      ? '10XXXXXXXX'
                      : (_draftRegistration ?? s.commercialRegistration ?? ''),
                  onChanged: (v) => _draftRegistration = v,
                ),
              ],
              min: 220,
              max: 2,
              gap: 20,
            ),
            const SizedBox(height: 8),
            _field(
              'Company Code',
              preview ? 'MRS-JED-4821' : s.companyCode,
              readOnly: true,
              suffix: SizedBox(
                width: 80,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: FilledButton.icon(
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(
                          text: preview ? 'MRS-JED-4821' : s.companyCode,
                        ),
                      );
                      toast(context, 'Company code copied');
                    },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.copy, size: 14),
                    label: Text(
                      'Copy',
                      style: tx(
                        12.5,
                        color: Colors.white,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Share this code with your riders so they can link to your company.',
              style: tx(12, color: C.muted),
            ),
          ],
        ),
        height: 250,
      ),
      const SizedBox(height: 20),
      _settingsCard(
        Icons.warning_amber_rounded,
        'Notifications',
        'Choose which alerts you receive.',
        Column(
          children: [
            _switchRow(
              'High-risk event alerts',
              'Get notified when a high-risk event is detected.',
              s.notifications,
              (v) => _setPreference('high_risk_alerts', v),
            ),
            const Divider(color: C.pale),
            _switchRow(
              'Daily summary email',
              'A short summary of the previous day.',
              dailySummary,
              (v) => _setPreference('daily_summary_email', v),
            ),
          ],
        ),
        height: 196,
      ),
      const SizedBox(height: 20),
      _settingsCard(
        Icons.settings_outlined,
        'Security',
        'Keep your account safe.',
        Row(
          children: [
            Expanded(
              child: _twoLines(
                'Password',
                preview ? 'Last changed 30 days ago' : 'Account password',
                bold: true,
                titleSize: 14.5,
                subtitleSize: 12.5,
              ),
            ),
            SizedBox(
              width: 172,
              child: _smallButton(
                'Change password',
                () => _changePassword(),
                outlined: true,
                fontSize: 13.5,
              ),
            ),
          ],
        ),
        height: 156,
      ),
      const SizedBox(height: 20),
      _settingsCard(
        Icons.description_outlined,
        'Language',
        'Choose the dashboard language.',
        Align(
          alignment: Alignment.centerLeft,
          child: _select(
            language,
            ['English', 'العربية'],
            (v) => _setPreference('language', v),
            width: 260,
            fontSize: 14,
          ),
        ),
        height: 156,
      ),
    ],
  );
  bool dailySummary = true;
  String language = 'English';
  Widget _settingsData() => _split(
    _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _section(
            'Proposed data sources',
            subtitle:
                'Conceptual integration status, not live device connectivity.',
          ),
          const SizedBox(height: 20),
          for (final row in [
            (
              'IMU sensor',
              'Acceleration and angular movement data',
              'Prototype source',
              C.purple,
            ),
            (
              'GPS device',
              'Speed, timestamps and geographic position',
              'Prototype source',
              C.purple,
            ),
            (
              'Rider application',
              'Authenticated rider and trip association',
              'Workflow under review',
              C.blue,
            ),
            (
              'Assigned route data',
              'Route information from delivery operator',
              'External dependency',
              _eventColors[1],
            ),
            (
              'Speed-limit data',
              'Verified applicable speed limit by road segment',
              'Not connected',
              C.muted,
            ),
          ])
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.layers_outlined, size: 20, color: C.muted),
                const SizedBox(height: 4),
                Text(row.$1, style: tx(14, weight: FontWeight.w700)),
                Text(row.$2, style: tx(12, color: C.muted)),
                const SizedBox(height: 6),
                _pill(row.$3, row.$4),
                const Divider(color: C.pale),
              ],
            ),
        ],
      ),
    ),
    _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _section(
            'Open questions for company interviews',
            subtitle: 'Answers required before confirming final functional requirements.',
          ),
          const SizedBox(height: 20),
          for (final q in [
            'How does the company associate a rider with\na motorcycle and a particular trip?',
            'Does the rider start and finish each\ndelivery trip manually or automatically?',
            'Can more than one rider use the same\nmotorcycle or monitoring device?',
            'Does the company provide the assigned route\nfor each delivery?',
            'Can the fleet manager access route history\nand event details?',
            'What approvals would be needed for a field\ntest on a real motorcycle?',
          ].indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _tinted(
                child: Row(
                  children: [
                    _number(q.$1 + 1),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(q.$2, style: tx(13, weight: FontWeight.w700)),
                    ),
                  ],
                ),
                padding: 14,
              ),
            ),
        ],
      ),
    ),
    ratio: .49,
    gap: 24,
  );
  Future<void> _openTrip(DeliveryTrip? trip) async {
    if (preview) {
      widget.navigate('trip-review');
      return;
    }
    if (trip == null) {
      toast(context, 'The related trip is unavailable.');
      return;
    }
    final owner = s.userId, token = s.token;
    await run(() async {
      await s.loadTrip(trip);
      if (mounted && owner == s.userId && token == s.token) {
        widget.navigate('trip-review');
      }
    });
  }

  void _openHotspot(Map<String, dynamic> h) {
    s.selectedEntity = h;
    widget.navigate('hotspot-details');
  }

  bool _nearHotspot(Map<String, dynamic> e, Map<String, dynamic>? h) {
    return h != null &&
        e['latitude'] is num &&
        h['latitude'] is num &&
        ((e['latitude'] as num) - (h['latitude'] as num)).abs() < .002 &&
        ((e['longitude'] as num) - (h['longitude'] as num)).abs() < .002;
  }

  String hotspotName(Map<String, dynamic> h) =>
      h['name']?.toString() ??
      (h['latitude'] is num
          ? '${(h['latitude'] as num).toStringAsFixed(3)}, ${(h['longitude'] as num).toStringAsFixed(3)}'
          : 'Hotspot Details');
  void _showEvent(Map<String, dynamic> e) => _drawer(
    473,
    (d) => [
      _drawerHeader(
        d,
        'MERSAD / INSPECTION',
        'Event details',
        'Review the sensor data and records linked to this event.',
      ),
      const SizedBox(height: 18),
      Align(
        alignment: Alignment.centerLeft,
        child: _pill(
          preview ? 'EV–3021' : _shortId(e['id']?.toString()),
          C.purple,
        ),
      ),
      const SizedBox(height: 14),
      _tinted(
        padding: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _pill(
                  e['kind']?.toString() ?? 'Event',
                  _eventColors[0],
                  fontSize: 12,
                ),
                const Spacer(),
                _pill(
                  preview ? 'Medium' : 'Review',
                  _eventColors[1],
                  fontSize: 12,
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              preview ? 'King Road' : _coordinates(e),
              style: tx(22, weight: FontWeight.w700).copyWith(height: 1.2),
            ),
            const SizedBox(height: 4),
            Text(
              preview
                  ? 'Today · 10:24 AM · Jeddah'
                  : e['captured_at']?.toString() ?? '—',
              style: tx(13, color: C.muted).copyWith(height: 1.25),
            ),
            const SizedBox(height: 10),
            const Divider(color: C.border),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Peak deceleration',
                    style: tx(13, color: C.muted),
                  ),
                ),
                Text(
                  preview ? '−3.7 m/s² (0.38 g)' : '—',
                  style: tx(14, weight: FontWeight.w700),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _grid(
        [
          _drawerMetric(preview ? '52 km/h' : '—', 'Speed before'),
          _drawerMetric(preview ? '18 km/h' : '—', 'Speed after'),
          _drawerMetric(preview ? '1.6 s' : '—', 'Duration'),
        ],
        min: 100,
        max: 3,
        gap: 12,
      ),
      const SizedBox(height: 28),
      _grid(
        [
          _detailValue(
            'RIDER ID',
            preview ? 'RD–20418' : _publicRider(e['rider_id']?.toString(), e),
          ),
          _detailValue('TRIP ID', _shortId(e['trip_id']?.toString())),
          _detailValue('RIDER', e['rider'] ?? 'Rider'),
          _detailValue('DEVICE ID', preview ? 'DEV–0418' : '—'),
          _detailValue('MOTORCYCLE', preview ? 'MC–3418 · Honda PCX' : '—'),
          _detailValue(
            'TIMESTAMP',
            preview ? '10:24:18 AM' : _time(e['captured_at']),
          ),
        ],
        min: 160,
        max: 2,
        gap: 21,
      ),
      const SizedBox(height: 28),
      const Divider(color: C.pale, height: 1),
      const SizedBox(height: 20),
      _notice(
        Icons.info_outline,
        'Readings come from the ESP32 + IMU sensor on the motorcycle. This is a detected event, not a verified violation.',
        height: 62,
        icon: false,
        fontSize: 12.5,
      ),
      const SizedBox(height: 22),
      _smallButton('Open related trip', () async {
        Navigator.pop(d);
        await _openTrip(s.trips.where((t) => t.id == e['trip_id']).firstOrNull);
      }, fontSize: 13.5),
      const SizedBox(height: 12),
      _smallButton(
        'View rider',
        () {
          Navigator.pop(d);
          s.selectedEntity =
              s.riders.where((r) => r['id'] == e['rider_id']).firstOrNull ??
              {
                'id': e['rider_id'],
                'name': e['rider'],
                'public_rider_id': e['public_rider_id'],
              };
          widget.navigate('rider-trips');
        },
        outlined: true,
        fontSize: 13.5,
      ),
    ],
    sourceBody: (d) => _sourceEventForeground(d, e),
  );
  Widget _sourceEventForeground(
    BuildContext dialog,
    Map<String, dynamic> event,
  ) {
    final values = <String, String?>{};
    if (!preview) {
      final at = DateTime.tryParse(event['captured_at']?.toString() ?? '')
          ?.toLocal();
      final clock = at == null
          ? '—'
          : '${at.hour % 12 == 0 ? 12 : at.hour % 12}:${at.minute.toString().padLeft(2, '0')}:${at.second.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
      final today = DateTime.now();
      final date = at == null
          ? '—'
          : at.year == today.year &&
                at.month == today.month &&
                at.day == today.day
          ? 'Today'
          : '${at.day}/${at.month}/${at.year}';
      final severity = event['severity']?.toString();
      values.addAll({
        'EV-3021': _shortId(event['id']?.toString()),
        'Harsh Braking_3': event['kind']?.toString() ?? '—',
        'Medium': severity == null || severity.isEmpty
            ? 'Review'
            : '${severity[0].toUpperCase()}${severity.substring(1)}',
        'King Road_2': _coordinates(event),
        'Today · 10:24 AM · Jeddah': at == null
            ? '—'
            : '$date · ${_time(event['captured_at'])}',
        '−3.7 m/s² (0.38 g)': '—',
        '52 km/h': '—',
        '18 km/h': '—',
        '1.6 s': '—',
        'RD-20418': _publicRider(event['rider_id']?.toString(), event),
        'TRP-1045_2': _shortId(event['trip_id']?.toString()),
        'Ahmed Al-Harbi_2': event['rider']?.toString() ?? '—',
        'DEV-0418': '—',
        'MC-3418 · Honda PCX': '—',
        '10:24:18 AM': clock,
      });
    }
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        height: math.min(
          MediaQuery.sizeOf(dialog).height,
          1082 * math.min(473, MediaQuery.sizeOf(dialog).width) / 473,
        ),
        child: ClipRect(
          child: RiderScene(
            scene: 'event-drawer',
            assetDirectory: 'assets/artwork/manager/scenes',
            maxWidth: 473,
            viewport: const Rect.fromLTWH(1063, 0, 473, 1082),
            visibleLayers: const {'Event details drawer'},
            values: values,
            // Original foreground has only cards/separators, no measurement waveform.
            // No unverified sample-derived speed/deceleration/duration is substituted.
            textWidths: const {
              'EV-3021': 52.27,
              'Harsh Braking_3': 88,
              'Medium': 60,
              'King Road_2': 388,
              'Today · 10:24 AM · Jeddah': 388,
              '−3.7 m/s² (0.38 g)': 124,
              'RD-20418': 190,
              'TRP-1045_2': 200,
              'Ahmed Al-Harbi_2': 190,
              'DEV-0418': 200,
              'MC-3418 · Honda PCX': 190,
              '10:24:18 AM': 200,
            },
            actions: [
              SceneAction(
                'Close details',
                const Rect.fromLTWH(1476.3, 27, 42.18, 40),
                () => Navigator.pop(dialog),
              ),
              SceneAction(
                'Open related trip',
                const Rect.fromLTWH(1092.52, 757, 425.96, 48),
                () async {
                  Navigator.pop(dialog);
                  await _openTrip(
                    s.trips.where((t) => t.id == event['trip_id']).firstOrNull,
                  );
                },
              ),
              SceneAction(
                'View rider',
                const Rect.fromLTWH(1092.52, 817, 425.96, 48),
                () {
                  Navigator.pop(dialog);
                  s.selectedEntity =
                      s.riders
                          .where((r) => r['id'] == event['rider_id'])
                          .firstOrNull ??
                      {
                        'id': event['rider_id'],
                        'name': event['rider'],
                        'public_rider_id': event['public_rider_id'],
                      };
                  widget.navigate('rider-trips');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showRider(Map<String, dynamic> r) => _drawer(
    460,
    (d) => [
      _drawerHeader(
        d,
        'MERSAD / HOTSPOT EVIDENCE',
        '${r['name']}',
        '${_publicRider(r['id']?.toString(), r)} · Events at ${preview ? 'King Road · Al-Hamra' : hotspotName(s.selectedEntity ?? {})}',
        titleSize: 24,
      ),
      const SizedBox(height: 16),
      _tinted(
        padding: 14,
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: C.pale,
              child: Text(
                _initials('${r['name']}'),
                style: tx(12, color: C.purple, weight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Linked equipment',
                    style: tx(12, color: C.muted, weight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    preview ? 'Motorcycle MC–014' : 'Motorcycle —',
                    style: tx(14, weight: FontWeight.w700),
                  ),
                  Text(
                    preview ? 'Device DV–004' : 'Device —',
                    style: tx(12.5, color: C.muted),
                  ),
                ],
              ),
            ),
            _pill(
              '${r['events'] ?? 0} events here',
              _eventColors[1],
              fontSize: 12,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _label('WHAT HAPPENED HERE', fontSize: 10.5),
      const SizedBox(height: 10),
      if (preview)
        for (var i = 0; i < 2; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                border: Border.all(color: C.border),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      _pill(
                        'Sudden Acceleration',
                        _eventColors[1],
                        fontSize: 12,
                      ),
                      const Spacer(),
                      Text(
                        'Location ${i == 0 ? 1 : 4}',
                        style: tx(12, color: C.purple, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          i == 0 ? 'Tue 13 · 17:41' : 'Mon 12 · 10:52',
                          style: tx(13, weight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        i == 0 ? 'TRP–0996' : 'TRP–0960',
                        style: tx(12, color: C.muted, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        'Peak acceleration',
                        style: tx(11.5, color: C.muted),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        i == 0 ? '0.42 g' : '0.40 g',
                        style: tx(12.5, weight: FontWeight.w700),
                      ),
                      const Spacer(),
                      Text(
                        i == 0 ? '+22 km/h in 2.8 s' : '+20 km/h in 2.6 s',
                        style: tx(12, color: C.muted, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      if (!preview)
        for (final e in s.events.where(
          (e) => e['rider_id'] == r['id'] && _nearHotspot(e, s.selectedEntity),
        ))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _tinted(
              child: _twoLines(
                '${e['kind']}',
                '${e['captured_at']}',
                bold: true,
              ),
            ),
          ),
      const SizedBox(height: 6),
      _notice(
        Icons.info_outline,
        'These readings show what the sensor recorded at this place. They do not prove the rider caused the problem.',
        height: 60,
        icon: false,
        fontSize: 12.5,
      ),
      const SizedBox(height: 22),
      _smallButton('Open related trip', () async {
        Navigator.pop(d);
        final relatedEvent = s.events
            .where(
              (e) =>
                  e['rider_id'] == r['id'] && _nearHotspot(e, s.selectedEntity),
            )
            .firstOrNull;
        await _openTrip(
          s.trips.where((t) => t.id == relatedEvent?['trip_id']).firstOrNull,
        );
      }, fontSize: 13.5),
      const SizedBox(height: 10),
      _smallButton(
        'View rider profile',
        () {
          Navigator.pop(d);
          s.selectedEntity = r;
          widget.navigate('rider-trips');
        },
        outlined: true,
        fontSize: 13.5,
      ),
    ],
  );
  Future<void> _drawer(
    double width,
    List<Widget> Function(BuildContext) children, {
    Widget Function(BuildContext)? sourceBody,
  }) async {
    setState(() => _eventBackdrop = width == 473);
    widget.onOverlayChanged?.call(
      width == 473 ? 'event-drawer' : 'hotspot-rider-drawer',
    );
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close details',
      barrierColor: const Color(0x6B1B1236),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (d, _, _) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.white,
          child: SafeArea(
            child: SizedBox(
              width: math.min(width, MediaQuery.sizeOf(d).width),
              height: MediaQuery.sizeOf(d).height,
              child:
                  sourceBody?.call(d) ??
                  SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      28,
                      width == 473 ? 32 : 40,
                      width == 473 ? 18 : 28,
                      28,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children(d),
                    ),
                  ),
            ),
          ),
        ),
      ),
    );
    if (mounted) {
      setState(() => _eventBackdrop = false);
      widget.onOverlayChanged?.call(null);
    }
  }

  Widget _drawerHeader(
    BuildContext d,
    String kicker,
    String title,
    String subtitle, {
    double titleSize = 26,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kicker,
                  style: tx(11, color: C.muted, weight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(title, style: tx(titleSize, weight: FontWeight.w700)),
              ],
            ),
          ),
          SizedBox(
            width: 42,
            height: 42,
            child: OutlinedButton(
              onPressed: () => Navigator.pop(d),
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Icon(Icons.close, size: 22),
            ),
          ),
        ],
      ),
      const SizedBox(height: 2),
      Text(subtitle, style: tx(13, color: C.muted).copyWith(height: 1.25)),
      const SizedBox(height: 15),
      const Divider(color: C.pale, height: 1),
    ],
  );
  Widget _drawerMetric(String value, String label) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      border: Border.all(color: C.border),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: tx(17, weight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(label, style: tx(12, color: C.muted)),
      ],
    ),
  );
  void _changePassword() => widget.navigate('forgot-password');
  Widget _ridingTime() {
    final id = s.selectedEntity?['id']?.toString();
    final elapsed = recordedRidingTimeThisWeek(
      s.trips.where((t) => id == null || t.riderId == id),
      DateTime.now(),
    );
    const goal = Duration(hours: 20);
    final remaining = elapsed == null
        ? null
        : Duration(
            milliseconds: math.max(
              0,
              goal.inMilliseconds - elapsed.inMilliseconds,
            ),
          );
    String label(Duration value) =>
        '${value.inHours}h ${value.inMinutes.remainder(60)}m';
    return Row(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _label('TOTAL RIDING TIME', fontSize: 10.5),
            const SizedBox(height: 4),
            Text(
              preview
                  ? 'This week · 13h 48m left'
                  : remaining == null
                  ? 'This week · —'
                  : 'This week · ${label(remaining)} left',
              style: tx(13, weight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 88,
          height: 88,
          child: CustomPaint(
            painter: _RidingRing(
              reference: preview,
              progress: elapsed == null
                  ? null
                  : (elapsed.inMilliseconds / goal.inMilliseconds).clamp(0, 1),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    preview
                        ? '6h 12m'
                        : elapsed == null
                        ? '—'
                        : label(elapsed),
                    style: tx(15, weight: FontWeight.w700),
                  ),
                  Text(
                    'of 20h',
                    style: tx(10.5, color: C.muted, weight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _filterBar({required String searchHint, bool sort = false}) =>
      LayoutBuilder(
        builder: (context, c) => Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 12,
          spacing: 16,
          children: [
            _search(searchHint, width: 300),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _select(
                  filter,
                  ['All event types', ...eventTypes],
                  (v) => setState(() => filter = v),
                  width: 130,
                  height: 42,
                  fontSize: 13.5,
                  label: filter == 'All event types' ? 'Events: All' : filter,
                ),
                _select(
                  period,
                  ['Last 7 days', 'Last 30 days', 'This month'],
                  (v) => setState(() => period = v),
                  width: 166,
                  height: 42,
                  fontSize: 13.5,
                  icon: Icons.calendar_month_outlined,
                ),
                if (sort)
                  _select(
                    tripSort,
                    ['Newest', 'Oldest'],
                    (v) => setState(() => tripSort = v),
                    width: 146,
                    height: 42,
                    fontSize: 13.5,
                    label: 'Sort: $tripSort',
                  ),
              ],
            ),
          ],
        ),
      );
  Widget _search(String hint, {double width = 300}) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: width),
    child: SizedBox(
      height: 52,
      child: TextField(
        onChanged: (v) => setState(() => search = v),
        style: tx(13.5),
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search, size: 22),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: C.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: C.border),
          ),
        ),
      ),
    ),
  );
  Widget _select(
    String value,
    List<String> items,
    ValueChanged<String> onChanged, {
    double? width,
    double height = 48,
    double fontSize = 12,
    String? label,
    IconData? icon,
    Map<String, String> displayValues = const {},
  }) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: width ?? double.infinity),
    child: Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: C.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: items.contains(value) ? value : items.first,
          icon: const Icon(Icons.keyboard_arrow_down, color: C.muted, size: 20),
          style: tx(fontSize, weight: FontWeight.w700),
          selectedItemBuilder: label == null
              ? null
              : (context) => items
                    .map(
                      (_) => Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: tx(fontSize, weight: FontWeight.w700),
                        ),
                      ),
                    )
                    .toList(),
          items: items
              .map(
                (v) => DropdownMenuItem(
                  value: v,
                  child: Row(
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 18, color: C.muted),
                        const SizedBox(width: 10),
                      ],
                      Flexible(
                        child: Text(
                          displayValues[v] ?? v,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    ),
  );
  Widget _tab(String label, String count, bool selected, VoidCallback action) =>
      SizedBox(
        height: 50,
        child: OutlinedButton(
          onPressed: action,
          style: OutlinedButton.styleFrom(
            backgroundColor: selected ? C.pale : Colors.white,
            foregroundColor: selected ? C.purple : C.ink,
            side: BorderSide(color: selected ? C.purple : C.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: tx(
                  13.5,
                  weight: FontWeight.w700,
                  color: selected ? C.purple : C.ink,
                ),
              ),
              const SizedBox(width: 28),
              Text(
                count,
                style: tx(
                  13.5,
                  weight: FontWeight.w700,
                  color: selected ? C.purple : C.muted,
                ),
              ),
            ],
          ),
        ),
      );
  Widget _choice(
    String label,
    IconData icon,
    bool selected,
    VoidCallback action, {
    Widget? iconWidget,
  }) => SizedBox(
    height: 48,
    child: OutlinedButton(
      onPressed: action,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        backgroundColor: selected ? C.purple : C.bg,
        foregroundColor: selected ? Colors.white : C.purple,
        side: BorderSide(color: selected ? C.purple : C.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: Row(
        children: [
          iconWidget ?? Icon(icon, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tx(
                14,
                weight: FontWeight.w700,
                color: selected ? Colors.white : C.ink,
              ),
            ),
          ),
        ],
      ),
    ),
  );
  Widget _smallButton(
    String label,
    VoidCallback? action, {
    bool outlined = false,
    double fontSize = 13,
  }) => SizedBox(
    height: 48,
    child: outlined
        ? OutlinedButton(
            onPressed: action,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              side: const BorderSide(color: C.purple),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              label,
              style: tx(fontSize, color: C.purple, weight: FontWeight.w700),
            ),
          )
        : FilledButton(
            onPressed: action,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              label,
              style: tx(fontSize, color: Colors.white, weight: FontWeight.w700),
            ),
          ),
  );
  Widget _textButton(
    String label,
    VoidCallback action, {
    double? fontSize,
    FontWeight weight = FontWeight.w700,
  }) => InkWell(
    onTap: action,
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
        style: tx(
          fontSize ?? (widget.screen == 'dashboard' ? 14 : 13),
          color: C.purple,
          weight: weight,
        ),
      ),
    ),
  );
  Widget _notice(
    IconData glyph,
    String text, {
    double? height,
    bool bold = false,
    bool icon = true,
    double fontSize = 12,
  }) => Container(
    constraints: BoxConstraints(minHeight: height ?? 0),
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    decoration: BoxDecoration(
      color: C.pale,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      children: [
        if (icon) ...[
          Icon(glyph, size: 21, color: C.purple),
          const SizedBox(width: 14),
        ],
        Expanded(
          child: Text(
            text,
            style: tx(
              fontSize,
              color: C.purple,
              weight: bold ? FontWeight.w700 : FontWeight.w400,
            ).copyWith(height: 1.5),
          ),
        ),
      ],
    ),
  );
  Widget _pill(String text, Color color, {double fontSize = 11}) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .11),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: tx(fontSize, color: color, weight: FontWeight.w700),
      ),
    ),
  );
  Widget _number(int n, {double fontSize = 13}) => Container(
    width: 38,
    height: 42,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: C.border),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      '$n',
      style: tx(fontSize, color: C.purple, weight: FontWeight.w700),
    ),
  );
  Widget _iconBox(IconData icon) => Container(
    width: 40,
    height: 56,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: C.border),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(icon, color: C.purple, size: 22),
  );
  Widget _twoLines(
    String title,
    String subtitle, {
    bool bold = false,
    double titleSize = 13.5,
    double subtitleSize = 11.5,
  }) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: tx(titleSize, weight: bold ? FontWeight.w700 : FontWeight.w400),
      ),
      const SizedBox(height: 6),
      Text(subtitle, style: tx(subtitleSize, color: C.muted)),
    ],
  );
  Widget _tinted({
    required Widget child,
    double padding = 16,
    double? height,
  }) => Container(
    constraints: BoxConstraints(minHeight: height ?? 0),
    padding: EdgeInsets.all(padding),
    decoration: BoxDecoration(
      color: C.bg,
      border: Border.all(color: C.border),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget _label(String s, {double fontSize = 10}) => Text(
    s,
    style: tx(fontSize, color: C.muted, weight: FontWeight.w700),
  );
  Widget _detailValue(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label(label, fontSize: 10.5),
      const SizedBox(height: 8),
      Text(value, style: tx(14, weight: FontWeight.w700)),
    ],
  );
  Widget _section(
    String title, {
    String? subtitle,
    Widget? trailing,
    double titleSize = 17,
    double subtitleSize = 12,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: tx(titleSize, weight: FontWeight.w700)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle, style: tx(subtitleSize, color: C.muted)),
            ],
          ],
        ),
      ),
      if (trailing != null) ...[const SizedBox(width: 8), trailing],
    ],
  );
  Widget _legend(
    String label,
    Color color, {
    double fontSize = 12.5,
    double gap = 8,
    FontWeight weight = FontWeight.w400,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (label == 'Risk hotspot')
        const SizedBox(width: 11, height: 11)
      else
        Container(
          width: 11,
          height: 11,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      SizedBox(width: gap),
      Flexible(
        fit: FlexFit.loose,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tx(fontSize, color: const Color(0xFF4B4467), weight: weight),
        ),
      ),
    ],
  );
  Widget _lineLegend(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 18,
        height: 4,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: tx(11, weight: FontWeight.w700, color: C.muted),
      ),
    ],
  );
  Widget _simpleStat(
    String label,
    String value, {
    String? subtitle,
    Color? dot,
  }) => _Card(
    padding: const EdgeInsets.all(16),
    radius: 18,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 66),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(label, fontSize: 12),
          const SizedBox(height: 4),
          Row(
            children: [
              if (dot != null) ...[
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  value,
                  style: tx(dot == null ? 24 : 20, weight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle, style: tx(12, color: C.muted)),
          ],
        ],
      ),
    ),
  );
  Widget _timeline(
    String title,
    String subtitle,
    Color color, {
    String? severity,
    VoidCallback? action,
  }) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 18,
          child: Column(
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              Expanded(child: Container(width: 2, color: C.pale)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: tx(14, weight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: tx(
                    widget.screen == 'pattern-details' ? 12.5 : 12,
                    color: C.muted,
                  ),
                ),
                if (severity != null) ...[
                  const SizedBox(height: 4),
                  _pill(severity, color, fontSize: 12),
                ],
                if (action != null) ...[
                  const SizedBox(height: 8),
                  _textButton('View trip context', action),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
  Widget _settingsCard(
    IconData icon,
    String title,
    String subtitle,
    Widget child, {
    required double height,
  }) => _Card(
    padding: const EdgeInsets.all(30),
    border: true,
    child: LayoutBuilder(
      builder: (context, c) {
        final info = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: C.pale,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: C.purple),
            ),
            const SizedBox(height: 10),
            Text(title, style: tx(17, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(subtitle, style: tx(12.5, color: C.muted)),
          ],
        );
        return ConstrainedBox(
          constraints: BoxConstraints(minHeight: height - 60),
          child: c.maxWidth >= 700
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: c.maxWidth * .29, child: info),
                    Expanded(
                      child: title == 'Security' || title == 'Language'
                          ? SizedBox(
                              height: height - 60,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: child,
                              ),
                            )
                          : child,
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [info, const SizedBox(height: 24), child],
                ),
        );
      },
    ),
  );
  Widget _field(
    String label,
    String value, {
    ValueChanged<String>? onChanged,
    bool readOnly = false,
    Widget? suffix,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        label,
        style: tx(12, color: C.muted, weight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      TextFormField(
        key: ValueKey('${s.userId}:$_fieldGeneration:$label'),
        initialValue: value,
        readOnly: readOnly,
        onChanged: onChanged,
        style: tx(14, weight: FontWeight.w700),
        decoration: InputDecoration(
          filled: true,
          fillColor: C.bg,
          suffixIcon: suffix,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: C.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: C.border),
          ),
        ),
      ),
    ],
  );
  Widget _switchRow(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> changed,
  ) => Row(
    children: [
      Expanded(
        child: _twoLines(
          title,
          subtitle,
          bold: true,
          titleSize: 14.5,
          subtitleSize: 12.5,
        ),
      ),
      Switch(value: value, onChanged: changed, activeTrackColor: C.purple),
    ],
  );
  Widget _grid(
    List<Widget> children, {
    double min = 250,
    int max = 4,
    double gap = 16,
    double? runGap,
  }) => LayoutBuilder(
    builder: (context, c) {
      final n = (c.maxWidth / (min + gap)).floor().clamp(1, max);
      return Wrap(
        spacing: gap,
        runSpacing: runGap ?? gap,
        children: children
            .map(
              (w) =>
                  SizedBox(width: (c.maxWidth - gap * (n - 1)) / n, child: w),
            )
            .toList(),
      );
    },
  );
  Widget _split(
    Widget first,
    Widget second, {
    double ratio = .62,
    double gap = 24,
  }) => LayoutBuilder(
    builder: (context, c) => c.maxWidth >= 850
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: (c.maxWidth - gap) * ratio, child: first),
              SizedBox(width: gap),
              Expanded(child: second),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              SizedBox(height: gap),
              second,
            ],
          ),
  );
  Widget _empty(String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: tx(13, color: C.muted),
    ),
  );
  String _initials(String name) => name
      .split(RegExp(r'[\s-]+'))
      .where((p) => p.isNotEmpty)
      .take(2)
      .map((p) => p[0])
      .join();
  String _time(dynamic value) {
    final d = DateTime.tryParse(value?.toString() ?? '');
    if (d == null) return '—';
    final l = d.toLocal();
    return '${(l.hour % 12 == 0 ? 12 : l.hour % 12).toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')} ${l.hour >= 12 ? 'PM' : 'AM'}';
  }

  String _coordinates(Map<String, dynamic> e) =>
      e['latitude'] is num && e['longitude'] is num
      ? '${(e['latitude'] as num).toStringAsFixed(3)}, ${(e['longitude'] as num).toStringAsFixed(3)}'
      : '—';
  String _shortId(String? id) => id == null
      ? '—'
      : id.length <= 12
      ? id
      : id.substring(0, 8).toUpperCase();
  String _tripDate(String id) {
    final trip = s.trips.where((t) => t.id == id).firstOrNull;
    final at = DateTime.tryParse(
      trip?.toJson()['started_at']?.toString() ?? '',
    );
    if (at == null) return '—';
    final local = at.toLocal(), now = DateTime.now();
    final day =
        local.year == now.year &&
            local.month == now.month &&
            local.day == now.day
        ? 'Today'
        : '${local.day}/${local.month}';
    return '$day · ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  bool _withinPeriod(dynamic value) {
    final at = DateTime.tryParse(value?.toString() ?? '');
    if (at == null) return false;
    final now = DateTime.now().toUtc(), utc = at.toUtc();
    if (utc.isAfter(now)) return false;
    if (period == 'This month') {
      final reportNow = now.add(const Duration(hours: 3));
      final reportAt = utc.add(const Duration(hours: 3));
      return reportAt.year == reportNow.year &&
          reportAt.month == reportNow.month;
    }
    return utc.isAfter(
          now.subtract(Duration(days: period == 'Last 30 days' ? 30 : 7)),
        ) ||
        utc.isAtSameMomentAs(
          now.subtract(Duration(days: period == 'Last 30 days' ? 30 : 7)),
        );
  }

  String _duration(Map<String, dynamic> d) {
    final a = DateTime.tryParse(d['started_at']?.toString() ?? ''),
        b = DateTime.tryParse(d['completed_at']?.toString() ?? '');
    return a != null && b != null ? '${b.difference(a).inMinutes} min' : '—';
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.child,
    this.padding = const EdgeInsets.all(28),
    this.radius = 24,
    this.border = false,
  });
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final bool border;
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(radius),
      border: border ? Border.all(color: C.border, width: 1.5) : null,
    ),
    child: child,
  );
}

class _Kpi extends StatelessWidget {
  const _Kpi(
    this.label,
    this.value,
    this.subtitle,
    this.icon,
    this.color, {
    this.trend,
    this.large = false,
    this.sourceIcon,
  });
  final int? sourceIcon;
  final String label, value, subtitle;
  final IconData icon;
  final Color color;
  final String? trend;
  final bool large;
  @override
  Widget build(BuildContext context) => _Card(
    radius: 18,
    padding: EdgeInsets.fromLTRB(18, large ? 26 : 16, 18, 16),
    child: SizedBox(
      height: large ? 78 : 82,
      child: Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sourceIcon != null)
                SizedBox(
                  width: 50,
                  height: 50,
                  child: RiderScene(
                    scene: 'dashboard-icons',
                    assetDirectory: 'assets/artwork/manager',
                    viewport: Rect.fromLTWH(
                      [268.0, 587.0, 906.0, 1225.0][sourceIcon!],
                      104,
                      50,
                      50,
                    ),
                    visibleLayers: {'icon-$sourceIcon'},
                    maxWidth: 50,
                  ),
                )
              else
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(icon, color: color, size: 27),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(right: trend != null ? 42 : 0),
                      child: Text(
                        label,
                        style: tx(
                          large ? 11 : 13.5,
                          color: large ? C.muted : C.ink,
                          weight: FontWeight.w700,
                        ).copyWith(height: large ? 1.4 : 18 / 13.5),
                        maxLines: 1,
                        overflow: TextOverflow.visible,
                      ),
                    ),
                    const SizedBox(height: 0),
                    Text(
                      value,
                      style: tx(
                        large ? 28 : 33,
                        weight: FontWeight.w700,
                      ).copyWith(height: large ? 1.2 : 37 / 33),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        style: tx(11.5, color: C.muted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (trend != null) ...[
            Positioned(
              right: 2,
              top: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    trend!,
                    style: tx(
                      13,
                      color:
                          color == _eventColors[0] ||
                              color == const Color(0xFFF59E0B)
                          ? const Color(0xFFEF4056)
                          : const Color(0xFF15904D),
                      weight: FontWeight.w700,
                    ),
                  ),
                  Text('vs last week', style: tx(11, color: C.muted)),
                ],
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: SizedBox(
                width: 62,
                height: 28,
                child: CustomPaint(painter: _Sparkline(color)),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _Sparkline extends CustomPainter {
  _Sparkline(this.color);
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final p = Path()
      ..moveTo(0, 24)
      ..lineTo(10, 19)
      ..lineTo(20, 21)
      ..lineTo(31, 14)
      ..lineTo(41, 17)
      ..lineTo(52, 11)
      ..lineTo(62, 6);
    final area = Path.from(p)
      ..lineTo(62, 28)
      ..lineTo(0, 28)
      ..close();
    c.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .18), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & s),
    );
    c.drawPath(
      p,
      Paint()
        ..color = color
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _Sparkline old) => old.color != color;
}

class _Table extends StatelessWidget {
  const _Table({
    required this.headings,
    required this.rows,
    required this.widths,
    this.rowHeight = 54,
    this.headingHeight = 40,
    this.headingFontSize = 11,
    this.headingWeight = FontWeight.w700,
    this.headingColor = const Color(0xFF8B84A5),
    this.emptyMessage = 'No records in this view.',
  });
  final List<String> headings;
  final List<List<Widget>> rows;
  final List<double> widths;
  final double rowHeight, headingHeight, headingFontSize;
  final FontWeight headingWeight;
  final Color headingColor;
  final String emptyMessage;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final min = headings.length > 6
          ? 1160.0
          : headings.length > 5
          ? 850.0
          : 650.0;
      final width = math.max(c.maxWidth, min);
      final sum = widths.reduce((a, b) => a + b);
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: headingHeight,
                child: Row(
                  children: List.generate(
                    headings.length,
                    (i) => SizedBox(
                      width: width * widths[i] / sum,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          headings[i],
                          style: tx(
                            headingFontSize,
                            color: headingColor,
                            weight: headingWeight,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1, color: C.pale),
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(emptyMessage, style: tx(13, color: C.muted)),
                ),
              for (final cells in rows)
                Container(
                  constraints: BoxConstraints(minHeight: rowHeight),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: C.pale)),
                  ),
                  child: Row(
                    children: List.generate(
                      cells.length,
                      (i) => SizedBox(
                        width: width * widths[i] / sum,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: cells[i],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _ReferenceMap extends StatefulWidget {
  const _ReferenceMap({
    required this.asset,
    required this.height,
    this.route = false,
    this.markers = const [],
    this.onMarker,
    this.onTap,
    this.caption = false,
    this.imageAlignment = Alignment.center,
    this.markerSize = 56,
    this.captionFontSize = 10,
  });
  final String asset;
  final Alignment imageAlignment;
  final double markerSize, captionFontSize;
  final double height;
  final bool route, caption;
  final List<Offset> markers;
  final ValueChanged<int>? onMarker;
  final VoidCallback? onTap;
  @override
  State<_ReferenceMap> createState() => _ReferenceMapState();
}

class _ReferenceMapState extends State<_ReferenceMap> {
  final controller = TransformationController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void zoom(double v) => setState(
    () =>
        controller.value = controller.value.clone()..scaleByDouble(v, v, 1, 1),
  );
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(widget.asset == mapAsset ? 8 : 16),
    child: SizedBox(
      height: widget.height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, c) => Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              transformationController: controller,
              minScale: 1,
              maxScale: 4,
              child: GestureDetector(
                onTap: widget.onTap,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset(
                      widget.asset,
                      fit: widget.asset == districtMapAsset
                          ? BoxFit.cover
                          : BoxFit.fill,
                      alignment: widget.imageAlignment,
                      semanticLabel: 'Reference map illustration',
                    ),
                    if (widget.route)
                      IgnorePointer(
                        child: CustomPaint(painter: _ReferenceRoute()),
                      ),
                  ],
                ),
              ),
            ),
            for (final item in widget.markers.indexed)
              Positioned(
                left: item.$2.dx * c.maxWidth - widget.markerSize / 2,
                top: item.$2.dy * widget.height - widget.markerSize / 2,
                child: Semantics(
                  button: true,
                  label: 'Location ${item.$1 + 1}',
                  child: InkWell(
                    onTap: () => widget.onMarker?.call(item.$1 + 1),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: widget.markerSize,
                      height: widget.markerSize,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: C.purple.withValues(
                          alpha: widget.markerSize == 52 ? .14 : .18,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Container(
                        width: widget.markerSize == 52 ? 30 : 32,
                        height: widget.markerSize == 52 ? 30 : 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: C.purple,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                        ),
                        child: Text(
                          '${item.$1 + 1}',
                          style: tx(
                            13,
                            color: Colors.white,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.caption)
              Positioned(
                left: 12,
                bottom: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .94),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Illustrative map · not real GPS',
                    style: tx(
                      widget.captionFontSize,
                      color: C.muted,
                    ).copyWith(height: 14 / widget.captionFontSize),
                  ),
                ),
              ),
            if (widget.asset == mapAsset)
              Positioned(
                right: c.maxWidth * .004,
                top: widget.height * .06,
                child: Column(
                  children: [
                    for (final item in [
                      ('Zoom in', 1.25),
                      ('Zoom out', .8),
                      ('Reset map', 0.0),
                    ])
                      Tooltip(
                        message: item.$1,
                        child: SizedBox(
                          width: c.maxWidth * .028,
                          height: widget.height * .145,
                          child: InkWell(
                            onTap: () {
                              if (item.$2 == 0) {
                                setState(
                                  () => controller.value = Matrix4.identity(),
                                );
                              } else {
                                zoom(item.$2);
                              }
                            },
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _ReferenceRoute extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.scale(s.width / 647, s.height / 430);
    c.translate(-296, -304);
    final assigned = Path()
      ..moveTo(364.635, 659)
      ..cubicTo(413.635, 612, 471.635, 594, 537.635, 556)
      ..cubicTo(603.635, 518, 677.635, 519, 751.635, 444)
      ..cubicTo(825.635, 369, 849.635, 388, 890.635, 369);
    final actual = Path()
      ..moveTo(364.635, 659)
      ..cubicTo(413.635, 617, 467.635, 599, 537.635, 561)
      ..cubicTo(607.635, 523, 668.635, 533, 718.635, 496)
      ..cubicTo(768.635, 459, 783.635, 481, 825.635, 435)
      ..cubicTo(867.635, 389, 866.635, 398, 890.635, 369);
    void stroke(Path p, Color color, double w) => c.drawPath(
      p,
      Paint()
        ..color = color
        ..strokeWidth = w
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    stroke(assigned, Colors.white, 15);
    stroke(assigned, const Color(0xFFB9A2EE), 9);
    stroke(actual, Colors.white, 12);
    stroke(actual, C.purple, 6);
    c.drawCircle(const Offset(364.635, 659), 10, Paint()..color = Colors.white);
    c.drawCircle(
      const Offset(364.635, 659),
      10,
      Paint()
        ..color = C.purple
        ..strokeWidth = 5
        ..style = PaintingStyle.stroke,
    );
    c.drawCircle(const Offset(890.635, 369), 10, Paint()..color = C.purple);
    c.drawCircle(
      const Offset(890.635, 369),
      10,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke,
    );
    for (final item in [
      (const Offset(598.635, 543), const Color(0xFFDA8B00)),
      (const Offset(771.635, 472), const Color(0xFFD6403F)),
    ]) {
      c.drawCircle(
        item.$1,
        24,
        Paint()..color = item.$2.withValues(alpha: .22),
      );
      c.drawCircle(item.$1, 11, Paint()..color = item.$2);
      c.drawCircle(
        item.$1,
        11,
        Paint()
          ..color = Colors.white
          ..strokeWidth = 4
          ..style = PaintingStyle.stroke,
      );
    }
    c.restore();
  }

  @override
  bool shouldRepaint(covariant _ReferenceRoute old) => false;
}

class _RidingRing extends CustomPainter {
  _RidingRing({this.reference = false, this.progress});
  final bool reference;
  final double? progress;
  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromLTWH(5, 5, s.width - 10, s.height - 10);
    c.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2,
      false,
      Paint()
        ..color = C.pale
        ..strokeWidth = 8
        ..style = PaintingStyle.stroke,
    );
    if (reference) {
      for (var i = 0; i < 4; i++) {
        c.drawArc(
          r,
          -math.pi / 2 + i * math.pi / 2,
          .36,
          false,
          Paint()
            ..color = C.purple
            ..strokeWidth = 8
            ..strokeCap = StrokeCap.round
            ..style = PaintingStyle.stroke,
        );
      }
    } else if (progress != null && progress! > 0) {
      c.drawArc(
        r,
        -math.pi / 2,
        2 * math.pi * progress!,
        false,
        Paint()
          ..color = C.purple
          ..strokeWidth = 8
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RidingRing old) =>
      old.reference != reference || old.progress != progress;
}

class _DashboardChart extends CustomPainter {
  _DashboardChart({
    required this.line,
    required this.values,
    this.secondary = const [],
    this.preview = true,
  });
  final bool line, preview;
  final List<double> values, secondary;
  void text(
    Canvas c,
    String value,
    Offset baseline, {
    double size = 12,
    Color color = const Color(0xFF444444),
    FontWeight weight = FontWeight.w400,
    double width = 150,
    TextAlign align = TextAlign.left,
  }) {
    final p = TextPainter(
      text: TextSpan(
        text: value,
        style: tx(
          size,
          color: color,
          weight: weight,
        ).copyWith(height: 16 / size, letterSpacing: 0),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout(maxWidth: width);
    p.paint(
      c,
      baseline.translate(
        0,
        -p.computeDistanceToActualBaseline(TextBaseline.alphabetic),
      ),
    );
  }

  @override
  void paint(Canvas c, Size s) {
    const left = 62.0;
    final right = s.width - 44,
        bottom = s.height - (line ? 44 : 63),
        top = line ? 34.0 : 17.0,
        w = right - left,
        h = bottom - top;
    if (w <= 0 || h <= 0) return;
    final maxValue = preview
        ? (line ? 40.0 : 80.0)
        : math.max(
            line ? 40.0 : 80.0,
            values.isEmpty ? 0 : values.reduce(math.max),
          );
    final grid = Paint()
      ..color = const Color(0xFFEEEBF6)
      ..strokeWidth = 1;
    for (var i = 0; i < 5; i++) {
      final y = bottom - h * i / 4;
      c.drawLine(Offset(left, y), Offset(right, y), grid);
      text(
        c,
        '${(maxValue * i / 4).round()}',
        Offset(left - 50, y + 4.396),
        width: 36.5,
        align: TextAlign.right,
      );
    }
    c.save();
    c.translate(17.5, top + h / 2 + (line ? 20 : 50));
    c.rotate(-math.pi / 2);
    text(c, line ? 'Count' : 'Number of events', Offset.zero, size: 11);
    c.restore();
    double pointX(int index) => left + w * (22 / 478 + index * (416 / 6) / 478);
    if (line) {
      text(
        c,
        'Potential Rider Patterns',
        Offset(s.width - 314.73, 15.6),
        size: 12.5,
        color: const Color(0xFF222222),
      );
      text(
        c,
        'Potential Risk Hotspots',
        Offset(s.width - 135.84, 15.6),
        size: 12.5,
        color: const Color(0xFF222222),
      );
      c.drawCircle(Offset(s.width - 328, 10.5), 5.5, Paint()..color = C.purple);
      c.drawCircle(
        Offset(s.width - 149, 10.5),
        5.5,
        Paint()..color = const Color(0xFFF59E0B),
      );
      for (var i = 0; i < 8; i++) {
        final x = pointX(0) + w * i * (416 / 6) / 478;
        if (x <= right) c.drawLine(Offset(x, top), Offset(x, bottom), grid);
      }
      if (!preview && values.isEmpty && secondary.isEmpty) {
        text(
          c,
          '—',
          Offset((left + right) / 2, top + h / 2),
          size: 20,
          color: C.muted,
        );
      }
      for (final series in [
        (values, C.purple),
        (secondary, const Color(0xFFF59E0B)),
      ]) {
        if (series.$1.isEmpty) continue;
        final p = Path();
        for (var i = 0; i < series.$1.length; i++) {
          final x = pointX(i), y = bottom - h * series.$1[i] / maxValue;
          if (i == 0) {
            p.moveTo(x, y);
          } else {
            p.lineTo(x, y);
          }
        }
        if (series.$2 == C.purple) {
          final area = Path.from(p)
            ..lineTo(pointX(series.$1.length - 1), bottom)
            ..lineTo(pointX(0), bottom)
            ..close();
          c.drawPath(area, Paint()..color = C.purple.withValues(alpha: .12));
        }
        c.drawPath(
          p,
          Paint()
            ..color = series.$2
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke,
        );
        for (var i = 0; i < series.$1.length; i++) {
          c.drawCircle(
            Offset(pointX(i), bottom - h * series.$1[i] / maxValue),
            4.5,
            Paint()..color = series.$2,
          );
        }
      }
      for (var i = 0; i < 7; i++) {
        final day = DateTime.now().subtract(Duration(days: 6 - i));
        text(
          c,
          preview ? 'Oct ${i + 1}' : '${day.month}/${day.day}',
          Offset(pointX(i) - 30, bottom + 22.6),
          size: 12.5,
          width: 60,
          align: TextAlign.center,
        );
      }
    } else {
      const labels = [
        'Harsh Braking',
        'Sudden\nAcceleration',
        'Speeding',
        'Route Deviation',
      ];
      for (var i = 0; i < values.length; i++) {
        final width = w * 80 / 478,
            x = left + w * (19.5 / 478 + i / 4),
            rh = h * values[i] / maxValue;
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, bottom - rh, width, rh),
            const Radius.circular(3),
          ),
          Paint()..color = _eventColors[i % 4],
        );
        text(
          c,
          '${values[i].round()}',
          Offset(x, bottom - rh - 8.288),
          size: 14,
          color: C.ink,
          weight: FontWeight.w700,
          width: width,
          align: TextAlign.center,
        );
        text(
          c,
          labels[i % 4],
          Offset(x - 20, bottom + 22.304),
          size: 13,
          color: const Color(0xFF222222),
          width: width + 40,
          align: TextAlign.center,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashboardChart old) =>
      old.line != line ||
      old.preview != preview ||
      old.values.toString() != values.toString() ||
      old.secondary.toString() != secondary.toString();
}
