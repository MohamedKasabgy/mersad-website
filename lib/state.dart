import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'mobile_gateway.dart';
import 'biometric_store.dart';
import 'telemetry_codec.dart';

class DeliveryTrip {
  DeliveryTrip(
    this.id,
    this.company,
    this.pickup,
    this.destination,
    this.distance, {
    this.complete = false,
    this.status = 'planned',
    this.captureTransport = 'ble',
    this.speedLimitKph,
    Map<String, dynamic>? rawRecord,
  }) : record = Map<String, dynamic>.from(rawRecord ?? {});
  final String id, company, pickup, destination;
  final double distance;
  final double? speedLimitKph;
  final Map<String, dynamic> record;
  Map<String, dynamic> get rawRecord => record;
  bool complete;
  String status;
  final String captureTransport;
  String? riderId, riderName;
  Map<String, dynamic> toJson() => {
    ...record,
    'id': id,
    'company': company,
    'pickup': pickup,
    'destination': destination,
    'distance_m': distance * 1000,
    'state': status,
    'capture_transport': captureTransport,
    'speed_limit_kph': speedLimitKph,
    'rider_id': riderId,
    'rider': riderName,
  };
  factory DeliveryTrip.fromJson(Map<String, dynamic> j) {
    final trip = DeliveryTrip(
      j['id'],
      j['company'] ?? 'Personal trip',
      j['pickup'],
      j['destination'],
      (j['distance_m'] as num).toDouble() / 1000,
      complete: j['state'] == 'completed',
      status: j['state'],
      captureTransport: j['capture_transport'] ?? 'ble',
      speedLimitKph: (j['speed_limit_kph'] as num?)?.toDouble(),
      rawRecord: j,
    );
    trip.riderId = j['rider_id'];
    trip.riderName = j['rider'];
    return trip;
  }
}

class AppState extends ChangeNotifier {
  AppState({
    this.persist = true,
    this.demoMode = const bool.fromEnvironment('MERSAD_DEMO'),
    http.Client? client,
    MobileGateway? gateway,
  }) : _client = client ?? http.Client(),
       gateway = gateway ?? MobileGateway() {
    this.gateway.onRecord = (record, capture, uncertainty) {
      final acceptedTrip = _acceptRecording ? activeTrip : null;
      final acceptedUser = userId;
      final acceptedEpoch = _sessionEpoch;
      final acceptedPreview = previewMode;
      final phoneReading = this.gateway.phoneGps == null
          ? null
          : Map<String, dynamic>.from(this.gateway.phoneGps!);
      _recording = _recording
          .then(
            (_) => _receiveMobile(
              record,
              capture,
              uncertainty,
              acceptedTrip,
              acceptedUser,
              phoneReading,
              acceptedEpoch,
              acceptedPreview,
            ),
          )
          .catchError((Object e) {
            if (!_currentSession(acceptedEpoch)) return;
            lastError = 'Recording error: ${readableError(e)}';
            if (!_disposed) notifyListeners();
          });
    };
    this.gateway.onChanged = () {
      _selectPosition();
      if (!_disposed) notifyListeners();
    };
  }
  final bool persist;
  final bool demoMode;
  String get _preferencesKey => demoMode ? 'mersad.demo.v1' : 'mersad.local.v2';
  String get _apiPrefix => demoMode ? '/demo/api' : '/api';
  final MobileGateway gateway;
  Future<void> _recording = Future.value();
  bool _flushing = false, _acceptRecording = true;
  int _sessionEpoch = 0, _tripDetailRequest = 0;
  bool _currentSession(int epoch) => !_disposed && epoch == _sessionEpoch;
  int queuedSamples = 0;
  bool rememberSession = true;
  bool _enrollBiometricAfterPassword = false;
  String _biometricDeviceId =
      'mersad-ios-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
  String serverUrl = apiBase;
  String transport = 'usb';
  String? pairedDeviceId;
  DateTime? _lastMobileReceipt, _latestCapture;
  Map<String, dynamic>? position;
  String? _positionSource;
  Map<String, dynamic>? get phoneGps => gateway.phoneGps;
  bool get externalFixed {
    final status = deviceStatus, captured = _latestCapture;
    if (!telemetryAvailable || status == null || captured == null) return false;
    final reading = externalGps(status, captured);
    final at = DateTime.tryParse(reading['captured_at'] as String);
    if (at == null || reading['fix_ok'] != true) return false;
    final age = DateTime.now().toUtc().difference(at).inMilliseconds;
    return age >= -1000 && age <= 3000;
  }

  final http.Client _client;
  String riderName = 'Ahmed Al-Harbi',
      phone = '+966 50 123 4567',
      email = 'ahmed@example.com',
      companyName = 'Delivery Company';
  String? nationalId, drivingLicense, commercialRegistration, publicRiderId;
  String companyStatus = 'approved';
  String? accountCreatedAt, avatarBase64;
  bool get companyPending => role == 'manager' && companyStatus != 'approved';
  String role = 'rider',
      token = '',
      userId = '',
      companyFilter = 'All',
      companyCode = 'MRS-JED-4821';
  bool previewMode = false,
      notifications = true,
      deviceLinked = false,
      telemetryAvailable = false,
      serverAvailable = false;
  String telemetryMessage = 'Not connected', lastError = '';
  final companies = <String>['HungerStation', 'Jahez', 'Keeta'];
  List<Map<String, dynamic>> companyRecords = [], events = [], riders = [];
  Map<String, dynamic> analytics = {}, tripDetail = {};
  Map<String, dynamic>? selectedEntity;
  List<DeliveryTrip> _serverTrips = [];
  final _previewTrips = [
    DeliveryTrip('HS-T0582', 'HungerStation', 'Al-Rawdah', 'Al-Hamra', 6.3),
    DeliveryTrip('JZ-T0321', 'Jahez', 'Al-Balad', 'Al-Safa', 8.1),
    DeliveryTrip('KT-T0148', 'Keeta', 'Al-Naseem', 'Al-Rawdah', 5.2),
    DeliveryTrip(
      'HS-T0579',
      'HungerStation',
      'Al-Salamah',
      'Al-Zahra',
      7.4,
      complete: true,
      status: 'completed',
    ),
  ];
  List<DeliveryTrip> get trips => previewMode ? _previewTrips : _serverTrips;
  DeliveryTrip? activeTrip, selectedTrip;
  DateTime? tripStarted;
  Map<String, dynamic>? telemetry;
  Timer? _poll;
  bool _polling = false, _disposed = false;
  static const apiBase = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'http://127.0.0.1:8765',
  );
  Map<String, String> get headers => {
    'Content-Type': 'application/json',
    if (token.isNotEmpty) 'Authorization': 'Bearer $token',
  };
  Future<dynamic> api(
    String path, {
    String method = 'GET',
    Object? body,
  }) async {
    final epoch = _sessionEpoch;
    final uri = Uri.parse(
      '${serverUrl.replaceFirst(RegExp(r'/+$'), '')}$_apiPrefix$path',
    );
    final response =
        await (method == 'POST'
                ? _client.post(
                    uri,
                    headers: headers,
                    body: jsonEncode(body ?? {}),
                  )
                : method == 'PATCH'
                ? _client.patch(uri, headers: headers, body: jsonEncode(body))
                : _client.get(uri, headers: headers))
            .timeout(const Duration(seconds: 10));
    if (!_currentSession(epoch)) throw StateError('Account changed');
    dynamic data;
    try {
      data = jsonDecode(response.body);
    } catch (_) {
      data = response.body;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = data is Map ? data['detail'] : null;
      throw ApiException(
        response.statusCode,
        detail is String ? detail : 'Request failed (${response.statusCode})',
      );
    }
    return data;
  }

  Future<List<int>> exportReport({
    required String reportType,
    required String format,
    String period = 'last7',
    String? companyId,
    String? riderId,
    String? eventType,
  }) async {
    final epoch = _sessionEpoch, owner = userId, bearer = token;
    if (token.isEmpty || userId.isEmpty) {
      throw StateError('Sign in to export reports');
    }
    if (!{
          'trips',
          'riders',
          'events',
          'route_compliance',
          'patterns',
          'hotspots',
        }.contains(reportType) ||
        !{'csv', 'pdf', 'xlsx'}.contains(format)) {
      throw StateError('Unsupported report format');
    }
    if (companyId != null &&
        !companyRecords.any((company) => company['id'] == companyId)) {
      throw StateError('Report is outside your company workspace');
    }
    final uri =
        Uri.parse(
          '${serverUrl.replaceFirst(RegExp(r'/+$'), '')}$_apiPrefix/reports/export',
        ).replace(
          queryParameters: {
            'type': reportType,
            'format': format,
            'period': period,
            'company_id': ?companyId,
            'rider_id': ?riderId,
            'event_type': ?eventType,
          },
        );
    final capturedHeaders = Map<String, String>.from(headers);
    final response = await _client
        .get(uri, headers: capturedHeaders)
        .timeout(const Duration(seconds: 30));
    if (!_currentSession(epoch) || owner != userId || bearer != token) {
      throw StateError('Account changed');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Report export failed (${response.statusCode})';
      try {
        final data = jsonDecode(response.body);
        if (data is Map && data['detail'] is String) message = data['detail'];
      } catch (_) {}
      throw ApiException(response.statusCode, message);
    }
    return response.bodyBytes;
  }

  Future<void> load() async {
    if (!persist) return;
    final epoch = _sessionEpoch;
    try {
      final raw = await SharedPreferencesAsync().getString(_preferencesKey);
      if (!_currentSession(epoch) || raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      token = j['token'] ?? '';
      rememberSession = j['rememberSession'] ?? true;
      _biometricDeviceId = j['biometricDeviceId'] ?? _biometricDeviceId;
      userId = j['userId'] ?? '';
      avatarBase64 = userId.isNotEmpty && j['avatarOwnerId'] == userId
          ? j['avatarBase64']
          : null;
      pairedDeviceId = j['pairedDeviceId'];
      // Deployment configuration belongs to this release. A cached LAN IP
      // must not override an updated endpoint after the Mac's DHCP lease changes.
      companyRecords = (j['companyRecords'] as List? ?? [])
          .map((v) => Map<String, dynamic>.from(v))
          .toList();
      _serverTrips = (j['trips'] as List? ?? [])
          .map((v) => DeliveryTrip.fromJson(Map<String, dynamic>.from(v)))
          .toList();
      for (final t in _serverTrips) {
        if (t.status == 'active') activeTrip = t;
      }
      tripStarted = DateTime.tryParse(j['tripStarted'] ?? '');
      role = j['role'] ?? 'rider';
      riderName = j['name'] ?? riderName;
      phone = j['phone'] ?? phone;
      email = j['email'] ?? email;
      publicRiderId = j['publicRiderId'];
      companyStatus = j['companyStatus'] ?? 'approved';
      notifications = j['notifications'] ?? true;
      if (token.isNotEmpty) {
        try {
          _user(await api('/me'));
          await refreshWorkspace();
        } catch (e) {
          if (_currentSession(epoch) && e is ApiException && e.status == 401) {
            token = '';
          }
        }
      }
    } catch (_) {
      if (_currentSession(epoch)) token = '';
    }
  }

  void _user(dynamic data) {
    final u = Map<String, dynamic>.from(data as Map);
    userId = u['id'];
    role = u['role'];
    riderName = u['name'];
    phone = u['phone'];
    email = u['email'];
    nationalId = u['national_id'];
    drivingLicense = u['driving_license'];
    commercialRegistration = u['commercial_registration'];
    publicRiderId = u['public_rider_id'];
    companyStatus = u['company_status'] ?? 'approved';
    accountCreatedAt = u['account_created_at'];
    avatarBase64 = u['avatar_base64'];
  }

  Future<void> save() async {
    if (persist) {
      await SharedPreferencesAsync().setString(
        _preferencesKey,
        jsonEncode({
          'token': rememberSession ? token : '',
          'rememberSession': rememberSession,
          'biometricDeviceId': _biometricDeviceId,
          'userId': userId,
          'avatarOwnerId': userId,
          'avatarBase64': avatarBase64,
          'pairedDeviceId': pairedDeviceId,
          'companyRecords': companyRecords,
          'trips': _serverTrips.map((t) => t.toJson()).toList(),
          'tripStarted': tripStarted?.toIso8601String(),
          'role': role,
          'name': riderName,
          'phone': phone,
          'email': email,
          'publicRiderId': publicRiderId,
          'companyStatus': companyStatus,
          'notifications': notifications,
        }),
      );
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> authenticate({
    required String role,
    required String email,
    required String password,
    String? name,
    String phone = '',
    String? nationalId,
    String? drivingLicense,
    String? commercialRegistration,
    String? companyName,
    bool remember = true,
  }) async {
    final epoch = ++_sessionEpoch;
    _acceptRecording = false;
    final data = await api(
      '/auth/${name == null ? 'login' : 'register'}',
      method: 'POST',
      body: {
        'role': role,
        'email': email,
        'password': password,
        if (name != null) ...{
          'name': name,
          'phone': phone,
          if (nationalId != null && nationalId.trim().isNotEmpty)
            'national_id': nationalId.trim(),
          if (drivingLicense != null && drivingLicense.trim().isNotEmpty)
            'driving_license': drivingLicense.trim(),
          if (commercialRegistration != null &&
              commercialRegistration.trim().isNotEmpty)
            'commercial_registration': commercialRegistration.trim(),
          if (companyName != null && companyName.trim().isNotEmpty)
            'company_name': companyName.trim(),
        },
      },
    );
    rememberSession = remember;
    token = data['token'];
    _user(data['user']);
    previewMode = false;
    await refreshWorkspace();
    if (!_currentSession(epoch)) throw StateError('Account changed');
    _acceptRecording = true;
    await save();
    if (!_currentSession(epoch)) throw StateError('Account changed');
    if (!companyPending) await connectTelemetry();
    if (name == null &&
        role == 'rider' &&
        _enrollBiometricAfterPassword &&
        _currentSession(epoch)) {
      await _enrollBiometric(password, epoch);
    }
  }

  String get _biometricIssuer => serverUrl.replaceFirst(RegExp(r'/+$'), '');
  Future<void> signInBiometric({String? identifier}) async {
    final originalEpoch = _sessionEpoch;
    if (!await BiometricStore.supported()) {
      throw StateError(
        'Biometric sign in requires Face ID or Touch ID configured on this iPhone.',
      );
    }
    if (!_currentSession(originalEpoch)) throw StateError('Account changed');
    final protected = await BiometricStore.readCredential();
    if (!_currentSession(originalEpoch)) throw StateError('Account changed');
    Map<String, dynamic>? stored;
    try {
      if (protected != null) {
        stored = Map<String, dynamic>.from(jsonDecode(protected));
      }
    } catch (_) {}
    if (stored == null ||
        stored['server_url'] != _biometricIssuer ||
        stored['credential'] is! String ||
        stored['user_id'] is! String) {
      _enrollBiometricAfterPassword = true;
      throw StateError(
        'Sign in once with your password to enable biometric login on this device.',
      );
    }
    final epoch = ++_sessionEpoch;
    _acceptRecording = false;
    dynamic data;
    try {
      data = await api(
        '/auth/biometric/login',
        method: 'POST',
        body: {
          'credential': stored['credential'],
          'role': 'rider',
          if (identifier != null && identifier.trim().isNotEmpty)
            'identifier': identifier.trim(),
        },
      );
    } catch (e) {
      if (_currentSession(epoch) && e is ApiException && e.status == 401) {
        _enrollBiometricAfterPassword = true;
      }
      rethrow;
    }
    if (!_currentSession(epoch)) throw StateError('Account changed');
    final user = Map<String, dynamic>.from(data['user']);
    if (user['role'] != 'rider' || user['id'] != stored['user_id']) {
      throw StateError(
        'Biometric credential does not belong to this rider account.',
      );
    }
    rememberSession = true;
    token = data['token'];
    _user(user);
    previewMode = false;
    await refreshWorkspace();
    if (!_currentSession(epoch)) throw StateError('Account changed');
    _acceptRecording = true;
    await save();
    if (!_currentSession(epoch)) throw StateError('Account changed');
    await connectTelemetry();
  }

  Future<void> _enrollBiometric(String password, int epoch) async {
    _enrollBiometricAfterPassword = false;
    try {
      final enrollment = await api(
        '/auth/biometric/enroll',
        method: 'POST',
        body: {'current_password': password, 'device_id': _biometricDeviceId},
      );
      if (!_currentSession(epoch)) return;
      final protected = jsonEncode({
        'version': 1,
        'server_url': _biometricIssuer,
        'user_id': userId,
        'credential_id': enrollment['credential_id'],
        'credential': enrollment['credential'],
        'expires_at': enrollment['expires_at'],
      });
      final saved = await BiometricStore.saveCredential(protected);
      if (!_currentSession(epoch)) return;
      if (!saved) {
        await api(
          '/auth/biometric/revoke',
          method: 'POST',
          body: {'credential_id': enrollment['credential_id']},
        );
        lastError =
            'Biometric login could not be enabled. Sign in with your password.';
      }
    } catch (_) {
      if (_currentSession(epoch)) {
        lastError =
            'Biometric login could not be enabled. Sign in with your password.';
      }
    }
    if (!_disposed && _currentSession(epoch)) notifyListeners();
  }

  Future<void> logout() async {
    final epoch = ++_sessionEpoch;
    _acceptRecording = false;
    _poll?.cancel();
    // Start revocation using the old headers, then clear private UI state before
    // any await. Existing accepted records retain their captured queue owner.
    final revocation = token.isEmpty
        ? Future<dynamic>.value()
        : api('/auth/logout', method: 'POST').catchError((Object _) => null);
    final closing = gateway.disconnect();
    final stopping = gateway.stopLocation();
    token = '';
    userId = '';
    _enrollBiometricAfterPassword = false;
    nationalId = drivingLicense = commercialRegistration = publicRiderId = null;
    companyStatus = 'approved';
    accountCreatedAt = null;
    avatarBase64 = null;
    position = null;
    telemetry = null;
    _lastMobileReceipt = null;
    _latestCapture = null;
    _positionSource = null;
    deviceLinked = telemetryAvailable = false;
    telemetryMessage = 'Not connected';
    previewMode = false;
    _serverTrips = [];
    companyRecords = [];
    companies.clear();
    events = [];
    riders = [];
    analytics = {};
    tripDetail = {};
    selectedTrip = null;
    selectedEntity = null;
    activeTrip = null;
    tripStarted = null;
    queuedSamples = 0;
    if (!_disposed) notifyListeners();
    await Future.wait([_recording, closing, stopping, revocation]);
    if (_currentSession(epoch)) await save();
  }

  Future<void> refreshWorkspace() async {
    if (token.isEmpty || previewMode) return;
    if (companyPending) {
      companyRecords = [];
      companies.clear();
      _serverTrips = [];
      events = [];
      riders = [];
      analytics = {};
      companyCode = '';
      return;
    }
    final epoch = _sessionEpoch, owner = userId;
    final manager = role == 'manager';
    final formerActive = activeTrip;
    final data = await Future.wait([
      api('/companies'),
      api('/trips'),
      api('/events'),
      api('/analytics'),
      if (manager) api('/riders'),
    ]);
    if (!_currentSession(epoch)) return;
    final nextTrips = (data[1] as List)
        .map((v) => DeliveryTrip.fromJson(Map<String, dynamic>.from(v)))
        .toList();
    final finishedLocally = await gateway.pendingFinishes(owner);
    final pending = await gateway.pendingCount(owner);
    if (!_currentSession(epoch)) return;
    companyRecords = (data[0] as List)
        .map((v) => Map<String, dynamic>.from(v))
        .toList();
    companies
      ..clear()
      ..addAll(companyRecords.map((v) => v['name'] as String));
    if (manager && companyRecords.isNotEmpty) {
      companyName = companyRecords.first['name'];
      companyCode = companyRecords.first['code'];
    }
    _serverTrips = nextTrips;
    events = (data[2] as List)
        .map((v) => Map<String, dynamic>.from(v))
        .toList();
    analytics = Map<String, dynamic>.from(data[3]);
    riders = manager
        ? (data[4] as List).map((v) => Map<String, dynamic>.from(v)).toList()
        : [];
    for (final t in _serverTrips) {
      if (finishedLocally.contains(t.id)) {
        t.complete = true;
        t.status = 'completed';
      }
    }
    activeTrip = null;
    for (final trip in _serverTrips) {
      if (trip.status == 'active') {
        activeTrip = trip;
        break;
      }
    }
    if (activeTrip == null &&
        formerActive != null &&
        !finishedLocally.contains(formerActive.id) &&
        pending > 0) {
      activeTrip = formerActive;
    }
    serverAvailable = true;
    lastError = '';
    if (!_disposed) notifyListeners();
  }

  Future<DeliveryTrip> createTrip(
    String pickup,
    String destination, {
    String? companyId,
    double? speedLimitKph,
  }) async {
    if (previewMode) {
      final trip = DeliveryTrip(
        'DEMO-${trips.length + 1}',
        companies.isEmpty ? 'Personal trip' : companies.first,
        pickup,
        destination,
        0,
      );
      _previewTrips.insert(0, trip);
      notifyListeners();
      return trip;
    }
    final data = await api(
      '/trips',
      method: 'POST',
      body: {
        'pickup': pickup,
        'destination': destination,
        'company_id': companyId,
        'speed_limit_kph': speedLimitKph,
        'capture_transport': gateway.supported ? 'ble' : 'usb',
      },
    );
    await refreshWorkspace();
    return trips.firstWhere((t) => t.id == data['id']);
  }

  Future<void> startTrip(DeliveryTrip trip) async {
    final epoch = _sessionEpoch, owner = userId;
    if (activeTrip?.id == trip.id) return;
    if (activeTrip != null && activeTrip!.id != trip.id) {
      throw StateError('Finish the active trip first');
    }
    if (trip.complete) throw StateError('This trip is completed');
    final started = DateTime.now().toUtc();
    if (!previewMode) {
      try {
        await api(
          '/trips/${trip.id}/start',
          method: 'POST',
          body: {'started_at': started.toIso8601String()},
        );
      } catch (e) {
        if (!_currentSession(epoch) ||
            e is ApiException ||
            !gateway.supported) {
          rethrow;
        }
        await gateway.enqueue(owner, trip.id, {
          'started_at': started.toIso8601String(),
        }, kind: 'start');
      }
    }
    if (!_currentSession(epoch)) throw StateError('Account changed');
    activeTrip = trip;
    _acceptRecording = true;
    selectedTrip = trip;
    trip.status = 'active';
    tripStarted = started;
    trip.record['started_at'] = started.toIso8601String();
    if (gateway.supported && !previewMode) {
      try {
        await gateway.startLocation(background: true);
      } catch (e) {
        if (_currentSession(epoch)) lastError = readableError(e);
      }
    }
    if (_currentSession(epoch)) await save();
  }

  Future<void> finishTrip() async {
    final epoch = _sessionEpoch, owner = userId;
    final trip = activeTrip;
    if (trip == null) return;
    _acceptRecording = false;
    await _recording;
    if (!_currentSession(epoch)) throw StateError('Account changed');
    final completed = DateTime.now().toUtc();
    trip.record['completed_at'] = completed.toIso8601String();
    if (!previewMode) {
      if (gateway.supported) {
        await gateway.enqueue(owner, trip.id, {
          'completed_at': completed.toIso8601String(),
        }, kind: 'finish');
        if (!_currentSession(epoch)) throw StateError('Account changed');
        activeTrip = null;
        await flushQueue();
      } else {
        await api(
          '/trips/${trip.id}/finish',
          method: 'POST',
          body: {'completed_at': completed.toIso8601String()},
        );
      }
    }
    if (!_currentSession(epoch)) throw StateError('Account changed');
    trip.complete = true;
    trip.status = 'completed';
    selectedTrip = trip;
    activeTrip = null;
    tripStarted = null;
    await gateway.stopLocation();
    if (_currentSession(epoch)) await save();
  }

  Future<String?> linkCompany(String code) async {
    if (previewMode) {
      final name = {
        'HS001': 'HungerStation',
        'JZ001': 'Jahez',
        'KT001': 'Keeta',
        'MRS-JED-4821': 'Delivery Company',
      }[code.trim().toUpperCase()];
      if (name == null) return 'Use preview code HS001, JZ001 or KT001';
      if (!companies.contains(name)) companies.add(name);
      notifyListeners();
      return null;
    }
    try {
      await api('/companies/link', method: 'POST', body: {'code': code});
      await refreshWorkspace();
      return null;
    } catch (e) {
      return readableError(e);
    }
  }

  Future<void> refreshCompanyStatus() async {
    if (previewMode || role != 'manager' || token.isEmpty) return;
    final epoch = _sessionEpoch;
    final data = await api('/me');
    if (!_currentSession(epoch)) throw StateError('Account changed');
    _user(data);
    if (!companyPending) await refreshWorkspace();
    if (_currentSession(epoch)) await save();
  }

  Future<void> updateProfile({
    String? name,
    String? phone,
    String? email,
    String? commercialRegistration,
    String? photoBase64,
  }) async {
    final epoch = _sessionEpoch, owner = userId, bearer = token;
    final body = {
      'name': name ?? riderName,
      'phone': phone ?? this.phone,
      'email': email ?? this.email,
      if (role == 'manager')
        'commercial_registration':
            commercialRegistration ?? this.commercialRegistration,
    };
    if (photoBase64 != null) body['avatar_base64'] = photoBase64;
    if (!previewMode && token.isNotEmpty) {
      final updated = await api('/me', method: 'PATCH', body: body);
      if (!_currentSession(epoch) || userId != owner || token != bearer) {
        throw StateError('Account changed');
      }
      _user(updated);
    } else if (previewMode) {
      if (photoBase64 != null) avatarBase64 = photoBase64;
      riderName = body['name'] as String;
      this.phone = body['phone'] as String;
      this.email = body['email'] as String;
      if (role == 'manager') {
        this.commercialRegistration = body['commercial_registration'];
      }
    }
    if (_currentSession(epoch)) await save();
  }

  Future<void> loadTrip(DeliveryTrip trip, {bool quiet = false}) async {
    final epoch = _sessionEpoch, request = ++_tripDetailRequest;
    selectedTrip = trip;
    if (!quiet) tripDetail = {};
    if (!previewMode) {
      Map<String, dynamic> detail;
      try {
        detail = Map<String, dynamic>.from(await api('/trips/${trip.id}'));
      } catch (e) {
        if (!_currentSession(epoch) || e is ApiException) rethrow;
        if (quiet) return;
        detail = {};
      }
      if (!_currentSession(epoch) || request != _tripDetailRequest) return;
      tripDetail = detail;
    }
    if (_currentSession(epoch)) notifyListeners();
  }

  Future<void> connectTelemetry() async {
    final epoch = _sessionEpoch;
    _poll?.cancel();
    await _fetchTelemetry();
    if (_currentSession(epoch)) {
      _poll = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _fetchTelemetry(),
      );
    }
  }

  Future<void> _fetchTelemetry() async {
    if (_polling || _disposed) return;
    _polling = true;
    final epoch = _sessionEpoch;
    final mobileReceipt = _lastMobileReceipt;
    final mobileFresh =
        _lastMobileReceipt != null &&
        DateTime.now().toUtc().difference(_lastMobileReceipt!).inMilliseconds <=
            3500;
    try {
      if (gateway.supported) {
        if (!mobileFresh) {
          telemetry = null;
          telemetryAvailable = false;
          deviceLinked = false;
          _latestCapture = null;
          transport = gateway.phoneGps == null ? 'ble' : 'phone';
          telemetryMessage = gateway.bleConnected
              ? 'Waiting for Bluetooth readings'
              : 'Bluetooth device disconnected';
        }
        await api('/health');
        if (!_currentSession(epoch)) return;
      } else if (!mobileFresh) {
        final data = Map<String, dynamic>.from(await api('/telemetry'));
        if (!_currentSession(epoch)) return;
        // A delayed USB response must not replace a newer mobile record.
        if (_lastMobileReceipt != mobileReceipt) return;
        telemetry = data;
        telemetryAvailable = data['fresh'] == true && data['status'] != null;
        deviceLinked = telemetryAvailable;
        transport = 'usb';
        _latestCapture =
            DateTime.tryParse(data['received_at'] ?? '') ??
            DateTime.now().toUtc();
        telemetryMessage = telemetryAvailable
            ? 'Live device via gateway'
            : data['message'] ?? 'Waiting for device';
      }
      if (!_currentSession(epoch)) return;
      serverAvailable = true;
      if (token.isNotEmpty && !previewMode) {
        await flushQueue();
        await refreshWorkspace();
        final selected = selectedTrip;
        if (demoMode &&
            selected != null &&
            tripDetail['id'] == selected.id &&
            tripDetail['state'] != 'completed') {
          final current = trips
              .where((trip) => trip.id == selected.id)
              .firstOrNull;
          if (current != null) await loadTrip(current, quiet: true);
        }
      }
    } catch (_) {
      if (!_currentSession(epoch)) return;
      serverAvailable = false;
      if (!mobileFresh) {
        telemetryAvailable = false;
        deviceLinked = false;
        telemetryMessage = 'Server unavailable';
      }
    } finally {
      _polling = false;
      if (_currentSession(epoch)) {
        _selectPosition();
        notifyListeners();
      }
    }
  }

  void _selectPosition() {
    final status = deviceStatus;
    final external = telemetryAvailable && status != null
        ? externalGps(status, _latestCapture ?? DateTime.now().toUtc())
        : null;
    position = chooseGps(
      external,
      gateway.phoneGps,
      DateTime.now().toUtc(),
      previousSource: _positionSource,
    );
    _positionSource = position?['position_source'];
  }

  Future<void> _receiveMobile(
    Map<String, dynamic> r,
    DateTime capture,
    double? uncertainty,
    DeliveryTrip? acceptedTrip,
    String acceptedUser,
    Map<String, dynamic>? phoneReading,
    int acceptedEpoch,
    bool acceptedPreview,
  ) async {
    if (_disposed) return;
    final recordTransport =
        r['boot_id']?.toString().startsWith('phone-') == true ? 'phone' : 'ble';
    if (_currentSession(acceptedEpoch)) {
      _lastMobileReceipt = DateTime.now().toUtc();
      _latestCapture = capture;
      transport = r['boot_id']?.toString().startsWith('phone-') == true
          ? 'phone'
          : 'ble';
      telemetry = {
        'status': r,
        'fresh': true,
        'source': transport,
        'received_at': _lastMobileReceipt!.toIso8601String(),
      };
      telemetryAvailable = true;
      deviceLinked = transport == 'ble';
      telemetryMessage = transport == 'ble'
          ? 'Live Bluetooth device'
          : 'Phone GPS active; IMU disconnected';
      _selectPosition();
    }
    final trip = acceptedTrip;
    if (trip != null &&
        !acceptedPreview &&
        acceptedUser.isNotEmpty &&
        trip.captureTransport != 'usb') {
      bool fresh(String key) =>
          (r[key] as num? ?? -1) >= 0 && (r[key] as num? ?? 99999) <= 3000;
      final age =
          ((r['linear_age_ms'] as num? ?? -1) >= 0
                  ? (r['linear_age_ms'] as num)
                  : (r['accel_age_ms'] as num? ?? -1))
              .toInt();
      await gateway.enqueue(acceptedUser, trip.id, {
        'captured_at': capture.toUtc().toIso8601String(),
        'device_ms': r['ms'],
        'boot_id': r['boot_id'] ?? 'legacy',
        'source': recordTransport,
        'external_gps': externalGps(r, capture),
        'phone_gps': phoneReading,
        'accel': fresh('accel_age_ms') ? r['accel_mps2'] : null,
        'gyro': fresh('gyro_age_ms') ? r['gyro_radps'] : null,
        'linear_accel': fresh('linear_age_ms') ? r['linear_accel_mps2'] : null,
        if (age >= 0 && age <= 60000) 'sensor_age_ms': age,
        'clock_uncertainty_ms': ?uncertainty,
        if (r['motion_sample_count'] is num &&
            r['motion_window_start_ms'] is num &&
            r['motion_window_end_ms'] is num)
          'motion_window': {
            'start_ms': r['motion_window_start_ms'],
            'end_ms': r['motion_window_end_ms'],
            'sample_count': r['motion_sample_count'],
            'peak_mps2': r['motion_window_peak_mps2'],
            'gyro_peak_radps': r['gyro_window_peak_radps'],
            'over_threshold_ms': r['motion_over_threshold_ms'],
            'rms_mps2': r['motion_window_rms_mps2'],
          },
      });
      final pending = await gateway.pendingCount(acceptedUser);
      if (_currentSession(acceptedEpoch)) {
        queuedSamples = pending;
        unawaited(flushQueue());
      }
    }
    if (_currentSession(acceptedEpoch)) notifyListeners();
  }

  Future<void> flushQueue() async {
    if (_flushing || token.isEmpty || previewMode || !gateway.supported) return;
    _flushing = true;
    final epoch = _sessionEpoch, owner = userId;
    try {
      while (_currentSession(epoch)) {
        final rows = await gateway.pending(owner);
        if (!_currentSession(epoch)) return;
        if (rows.isEmpty) break;
        final first = rows.first, trip = first['trip_id'];
        if (first['kind'] == 'sample') {
          final batch = rows
              .takeWhile((r) => r['trip_id'] == trip && r['kind'] == 'sample')
              .toList();
          await api(
            '/trips/$trip/samples',
            method: 'POST',
            body: batch.map((r) => r['body']).toList(),
          );
          await gateway.acknowledge(batch.map((r) => r['id'] as int).toList());
        } else {
          await api(
            '/trips/$trip/${first['kind']}',
            method: 'POST',
            body: first['body'],
          );
          await gateway.acknowledge([first['id'] as int]);
        }
      }
      if (!_currentSession(epoch)) return;
      lastError = '';
      serverAvailable = true;
    } catch (e) {
      if (!_currentSession(epoch)) return;
      if (e is ApiException) lastError = 'Sync needs attention: ${e.message}';
      serverAvailable = false;
    } finally {
      final pending = await gateway.pendingCount(owner);
      _flushing = false;
      if (_currentSession(epoch)) {
        queuedSamples = pending;
        notifyListeners();
      }
    }
  }

  Future<List<Map<String, dynamic>>> scanBluetooth() => gateway.scan();
  Future<void> connectBluetooth(String id) async {
    final alreadyPaired =
        pairedDeviceId == id && gateway.connectedDeviceId == id;
    await gateway.connect(id);
    if (alreadyPaired) return;
    pairedDeviceId = id;
    await save();
    await connectTelemetry();
  }

  Future<void> enablePhoneGps() async {
    await gateway.startLocation(background: activeTrip != null);
    await connectTelemetry();
  }

  void disconnectDevice() {
    _poll?.cancel();
    unawaited(gateway.disconnect());
    deviceLinked = false;
    telemetryAvailable = false;
    telemetryMessage = 'Not connected';
    if (!_disposed) notifyListeners();
  }

  Map<String, dynamic>? get deviceStatus => telemetry?['status'] is Map
      ? Map<String, dynamic>.from(telemetry!['status'] as Map)
      : null;
  bool get gpsFixed {
    final stamp = DateTime.tryParse(position?['captured_at']?.toString() ?? '');
    if (stamp == null) return false;
    final age = DateTime.now().toUtc().difference(stamp).inMilliseconds;
    return age >= -1000 && age <= 3000;
  }

  String get gpsSourceLabel => !gpsFixed
      ? 'No fresh valid location'
      : position?['position_source'] == 'phone_gps'
      ? 'Phone GPS'
      : position?['position_source'] == 'external_gps'
      ? 'External GPS'
      : 'No valid location';
  double? get speedKph => gpsFixed && position?['speed_mps'] is num
      ? (position!['speed_mps'] as num).toDouble() * 3.6
      : null;
  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    unawaited(gateway.dispose());
    _client.close();
    super.dispose();
  }
}

String readableError(Object e) => e
    .toString()
    .replaceFirst('Bad state: ', '')
    .replaceFirst('Exception: ', '');
const riderNames = [
  'Ahmed Al-Harbi',
  'Khalid Nasser',
  'Yousef Qahtani',
  'Omar Saleh',
  'Faisal Ahmed',
  'Abdullah Salem',
];
const eventTypes = [
  'Harsh Braking',
  'Sudden Acceleration',
  'Speeding',
  'Route Deviation',
];
const eventLocations = [
  'King Road',
  'Al-Balad',
  'Palestine Street',
  'Al-Hamra',
  'King Abdulaziz Rd.',
];

class ApiException implements Exception {
  const ApiException(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}
