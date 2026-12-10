import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../models/greenhouse_models.dart';
import 'auth_service.dart';

class GreenhouseInfo {
  final String id;
  final String ownerId;
  final String name;
  final String mode; // 'manual' | 'auto'
  final bool awayMode;

  const GreenhouseInfo({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.mode,
    required this.awayMode,
  });

  factory GreenhouseInfo.fromMap(String id, Map<String, dynamic> map) {
    return GreenhouseInfo(
      id: id,
      ownerId: (map['ownerId'] as String?) ?? '',
      name: (map['name'] as String?) ?? 'My Greenhouse',
      mode: (map['mode'] as String?) ?? 'auto',
      awayMode: (map['awayMode'] as bool?) ?? false,
    );
  }
}

/// Data Layer for SmartGreen (Week 4: Per-user greenhouse isolation + M2/M3 live streams)
/// Completely decoupled from UI widgets.
class GreenhouseService {
  static final GreenhouseService _instance = GreenhouseService._internal();
  factory GreenhouseService() => _instance;

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  String? _activeGreenhouseId;
  String? _activeUserId;
  GreenhouseInfo? _currentInfo;
  bool _isLoadingGreenhouse = false;

  // In-memory state cache for instant UI responsiveness
  late SensorReadings _currentReadings;
  late List<DeviceItem> _currentDevices;
  late List<AlertNotice> _currentAlerts;
  late List<HistoryEntry> _currentHistory;

  // Active Firestore subscriptions (cancelled cleanly on logout / user switch)
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  // Broadcast controllers
  final StreamController<GreenhouseInfo?> _infoController =
      StreamController<GreenhouseInfo?>.broadcast();
  final StreamController<SensorReadings> _readingsController =
      StreamController<SensorReadings>.broadcast();
  final StreamController<List<DeviceItem>> _devicesController =
      StreamController<List<DeviceItem>>.broadcast();
  final StreamController<List<AlertNotice>> _alertsController =
      StreamController<List<AlertNotice>>.broadcast();
  final StreamController<List<HistoryEntry>> _historyController =
      StreamController<List<HistoryEntry>>.broadcast();

  GreenhouseService._internal() {
    _initializeDefaults();
  }

  String? get activeGreenhouseId => _activeGreenhouseId;
  GreenhouseInfo? get currentInfo => _currentInfo;
  bool get isLoadingGreenhouse => _isLoadingGreenhouse;

  void _initializeDefaults() {
    _currentReadings = SensorReadings(
      temperature: 24.6,
      airHumidity: 68.0,
      soilMoisture: 64.0,
      lightKlx: 12.4,
      waterLevelLiters: 984.0,
      updatedAt: DateTime.now(),
    );

    _currentDevices = [
      DeviceItem(
        id: 'irrigation',
        name: 'Irrigation Pump',
        state: false,
        updatedAt: DateTime.now(),
      ),
      DeviceItem(
        id: 'ventilation',
        name: 'Roof Ventilation',
        state: false,
        updatedAt: DateTime.now(),
      ),
      DeviceItem(
        id: 'lighting',
        name: 'Grow Lighting',
        state: true,
        updatedAt: DateTime.now(),
      ),
    ];

    _currentAlerts = [
      AlertNotice(
        id: 'alert_1',
        type: 'critical',
        title: 'High Temperature Warning',
        message: 'Temperature reached 37.0°C (above max threshold 30°C)',
        value: 37.0,
        createdAt: DateTime.now().subtract(const Duration(minutes: 18)),
      ),
      AlertNotice(
        id: 'alert_2',
        type: 'warning',
        title: 'Low Soil Moisture',
        message: 'Soil moisture dropped to 28% in Bed 2',
        value: 28.0,
        createdAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),
    ];

    final now = DateTime.now();
    _currentHistory = List.generate(7, (index) {
      final day = now.subtract(Duration(days: 6 - index));
      final temp = (index == 4) ? 45.2 : (23.5 + (index * 1.2) % 4.0);
      final moisture = (index == 4) ? 22.0 : (60.0 + (index * 2.0) % 8.0);
      return HistoryEntry(
        timestamp: day,
        temperature: temp,
        soilMoisture: moisture,
        airHumidity: 66.0,
      );
    });
  }

  /// Binds Firestore listeners strictly to the greenhouse owned by `user.uid` (M1 Isolation).
  /// Returns `true` if a greenhouse belongs to this user, `false` otherwise.
  Future<bool> bindUser(AppUser user) async {
    await clearUser();
    _activeUserId = user.uid;
    _isLoadingGreenhouse = true;

    try {
      final query = await _firestore
          .collection('greenhouses')
          .where('ownerId', isEqualTo: user.uid)
          .limit(1)
          .get();

      if (query.docs.isEmpty) {
        // Second account / new user does NOT see another owner's greenhouse!
        _activeGreenhouseId = null;
        _currentInfo = null;
        _isLoadingGreenhouse = false;
        _infoController.add(null);
        return false;
      }

      final doc = query.docs.first;
      _activeGreenhouseId = doc.id;
      _currentInfo = GreenhouseInfo.fromMap(doc.id, doc.data());
      _isLoadingGreenhouse = false;
      _infoController.add(_currentInfo);

      _subscribeToGreenhouse(doc.id);
      return true;
    } catch (e) {
      debugPrint('Error finding user greenhouse: $e');
      _isLoadingGreenhouse = false;
      // Offline fallback only for Alex's known greenhouse
      if (user.uid == 'alex_morgan') {
        _activeGreenhouseId = 'smartgreen_1';
        _currentInfo = const GreenhouseInfo(
          id: 'smartgreen_1',
          ownerId: 'alex_morgan',
          name: 'Atyrau Dacha Greenhouse',
          mode: 'auto',
          awayMode: false,
        );
        _infoController.add(_currentInfo);
        _subscribeToGreenhouse('smartgreen_1');
        return true;
      }
      _activeGreenhouseId = null;
      _currentInfo = null;
      _infoController.add(null);
      return false;
    }
  }

  /// Clears all active listeners when signing out
  Future<void> clearUser() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    _activeGreenhouseId = null;
    _activeUserId = null;
    _currentInfo = null;
    _infoController.add(null);
  }

  void _subscribeToGreenhouse(String greenhouseId) {
    try {
      // 0. Root greenhouse metadata (mode, awayMode, name)
      _subscriptions.add(
        _firestore
            .collection('greenhouses')
            .doc(greenhouseId)
            .snapshots()
            .listen(
          (doc) {
            if (doc.exists && doc.data() != null) {
              _currentInfo = GreenhouseInfo.fromMap(doc.id, doc.data()!);
              _infoController.add(_currentInfo);
            }
          },
          onError: (err) => debugPrint('Greenhouse meta stream note: $err'),
        ),
      );

      // 1. Current sensor readings (M2 Dashboard live stream)
      _subscriptions.add(
        _firestore
            .collection('greenhouses')
            .doc(greenhouseId)
            .collection('readings')
            .doc('current')
            .snapshots()
            .listen(
          (doc) {
            if (doc.exists && doc.data() != null) {
              _currentReadings = SensorReadings.fromMap(doc.data()!);
              _readingsController.add(_currentReadings);
            }
          },
          onError: (err) => debugPrint('Sensor stream fallback active: $err'),
        ),
      );

      // 2. Controllable devices (M3 Control live stream)
      _subscriptions.add(
        _firestore
            .collection('greenhouses')
            .doc(greenhouseId)
            .collection('devices')
            .snapshots()
            .listen(
          (snapshot) {
            if (snapshot.docs.isNotEmpty) {
              final firestoreDevices = snapshot.docs
                  .map((doc) => DeviceItem.fromMap(doc.id, doc.data()))
                  .toList();

              for (final d in firestoreDevices) {
                final idx = _currentDevices.indexWhere((item) => item.id == d.id);
                if (idx != -1) {
                  _currentDevices[idx] = d;
                } else {
                  _currentDevices.add(d);
                }
              }
              _devicesController.add(List.from(_currentDevices));
            }
          },
          onError: (err) => debugPrint('Devices stream fallback active: $err'),
        ),
      );

      // 3. Alerts (M5)
      _subscriptions.add(
        _firestore
            .collection('greenhouses')
            .doc(greenhouseId)
            .collection('alerts')
            .snapshots()
            .listen(
          (snapshot) {
            if (snapshot.docs.isNotEmpty) {
              _currentAlerts = snapshot.docs
                  .map((doc) => AlertNotice.fromMap(doc.id, doc.data()))
                  .toList();
              _alertsController.add(List.from(_currentAlerts));
            }
          },
          onError: (err) => debugPrint('Alerts stream fallback active: $err'),
        ),
      );

      // 4. 7-day History (M6)
      _subscriptions.add(
        _firestore
            .collection('greenhouses')
            .doc(greenhouseId)
            .collection('history')
            .orderBy('timestamp', descending: false)
            .snapshots()
            .listen(
          (snapshot) {
            if (snapshot.docs.isNotEmpty) {
              _currentHistory = snapshot.docs
                  .map((doc) => HistoryEntry.fromMap(doc.data()))
                  .toList();
              _historyController.add(List.from(_currentHistory));
            }
          },
          onError: (err) => debugPrint('History stream fallback active: $err'),
        ),
      );
    } catch (e) {
      debugPrint('GreenhouseService subscription notice: $e');
    }
  }

  Stream<GreenhouseInfo?> getGreenhouseInfoStream() async* {
    yield _currentInfo;
    yield* _infoController.stream;
  }

  Stream<SensorReadings> getSensorReadingsStream() async* {
    yield _currentReadings;
    yield* _readingsController.stream;
  }

  Stream<List<DeviceItem>> getDevicesStream() async* {
    yield List.from(_currentDevices);
    yield* _devicesController.stream;
  }

  Stream<List<HistoryEntry>> getHistoryStream() async* {
    yield List.from(_currentHistory);
    yield* _historyController.stream;
  }

  Stream<List<AlertNotice>> getAlertsStream() async* {
    yield List.from(_currentAlerts);
    yield* _alertsController.stream;
  }

  /// Updates Away Mode in Firestore
  Future<bool> setAwayMode(bool enabled) async {
    final ghId = _activeGreenhouseId;
    if (_currentInfo != null) {
      _currentInfo = GreenhouseInfo(
        id: _currentInfo!.id,
        ownerId: _currentInfo!.ownerId,
        name: _currentInfo!.name,
        mode: _currentInfo!.mode,
        awayMode: enabled,
      );
      _infoController.add(_currentInfo);
    }
    if (ghId == null) return false;
    try {
      await _firestore.collection('greenhouses').doc(ghId).set({
        'awayMode': enabled,
      }, SetOptions(merge: true));
      return true;
    } catch (e) {
      debugPrint('Away mode sync note: $e');
      return false;
    }
  }

  /// Updates Operating Mode ('manual' | 'auto') in Firestore
  Future<bool> setOperatingMode(String mode) async {
    final ghId = _activeGreenhouseId;
    if (_currentInfo != null) {
      _currentInfo = GreenhouseInfo(
        id: _currentInfo!.id,
        ownerId: _currentInfo!.ownerId,
        name: _currentInfo!.name,
        mode: mode,
        awayMode: _currentInfo!.awayMode,
      );
      _infoController.add(_currentInfo);
    }
    if (ghId == null) return false;
    try {
      await _firestore.collection('greenhouses').doc(ghId).set({
        'mode': mode,
      }, SetOptions(merge: true));
      return true;
    } catch (e) {
      debugPrint('Mode sync note: $e');
      return false;
    }
  }

  /// M3 Control: Toggles device state, persists to Firestore within 5s, and logs an event.
  /// Returns `true` if confirmed saved to Firestore.
  Future<bool> toggleDevice(String deviceId, bool newState) async {
    final ghId = _activeGreenhouseId;
    final now = DateTime.now();

    // 1. Optimistic local state update (0ms UI feedback)
    final index = _currentDevices.indexWhere((d) => d.id == deviceId);
    if (index != -1) {
      final existing = _currentDevices[index];
      _currentDevices[index] = DeviceItem(
        id: existing.id,
        name: existing.name,
        state: newState,
        updatedAt: now,
      );
      _devicesController.add(List.from(_currentDevices));
    }

    if (ghId == null) return false;

    // 2. Persist state to Firestore `devices/{deviceId}` & log to `events/`
    try {
      await _firestore
          .collection('greenhouses')
          .doc(ghId)
          .collection('devices')
          .doc(deviceId)
          .set({
        'state': newState ? 'on' : 'off',
        'updatedAt': now.toIso8601String(),
      }, SetOptions(merge: true));

      await _firestore
          .collection('greenhouses')
          .doc(ghId)
          .collection('events')
          .add({
        'device': deviceId,
        'action': newState ? 'on' : 'off',
        'userId': _activeUserId ?? 'unknown',
        'createdAt': now.toIso8601String(),
        'litersUsed': 0.0,
      });

      return true;
    } catch (e) {
      debugPrint('Firestore device toggle sync note: $e');
      return false;
    }
  }

  /// Quick action: Trigger manual watering burst & log liters used
  Future<bool> triggerQuickWatering({double liters = 10.0}) async {
    final ghId = _activeGreenhouseId;
    final now = DateTime.now();
    await toggleDevice('irrigation', true);

    _currentReadings = SensorReadings(
      temperature: _currentReadings.temperature,
      airHumidity: (_currentReadings.airHumidity + 2).clamp(0, 100),
      soilMoisture: (_currentReadings.soilMoisture + 6).clamp(0, 100),
      lightKlx: _currentReadings.lightKlx,
      waterLevelLiters: (_currentReadings.waterLevelLiters - liters).clamp(0, 5000),
      updatedAt: now,
    );
    _readingsController.add(_currentReadings);

    if (ghId == null) return false;
    try {
      await _firestore
          .collection('greenhouses')
          .doc(ghId)
          .collection('readings')
          .doc('current')
          .set(_currentReadings.toMap(), SetOptions(merge: true));

      await _firestore
          .collection('greenhouses')
          .doc(ghId)
          .collection('events')
          .add({
        'device': 'irrigation',
        'action': 'quick_water',
        'userId': _activeUserId ?? 'unknown',
        'createdAt': now.toIso8601String(),
        'litersUsed': liters,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Persist automation thresholds to settings/main (matches Week 2 Firestore schema)
  Future<void> saveSettings({
    required double maxTemp,
    required double minSoilMoisture,
    required bool isCelsius,
  }) async {
    final ghId = _activeGreenhouseId;
    if (ghId == null) return;
    try {
      await _firestore
          .collection('greenhouses')
          .doc(ghId)
          .collection('settings')
          .doc('main')
          .set({
        'maxTemp': maxTemp,
        'minSoilMoisture': minSoilMoisture,
        'units': isCelsius ? 'celsius' : 'fahrenheit',
        'updatedAt': DateTime.now().toIso8601String(),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Settings save note: $e');
    }
  }
}
