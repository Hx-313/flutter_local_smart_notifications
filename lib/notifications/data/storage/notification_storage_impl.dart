import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/notification_result.dart';
import '../../domain/entities/reminder_notification.dart';
import '../../domain/entities/routing_event.dart';
import '../../domain/entities/scheduled_notification.dart';
import '../../domain/failures/notification_failure.dart';
import '../../domain/repositories/i_notification_storage.dart';

class NotificationStorageImpl implements INotificationStorage {
  static const _remindersKey = 'ns_reminders';
  static const _wallClockSchedulesKey = 'ns_wall_clock_schedules';
  static const _permissionAskedKey = 'ns_permission_asked';
  static const _denialCountKey = 'ns_denial_count';
  static const _permissionDialogAtKey = 'ns_permission_dialog_at';
  static const _pendingRoutingEventsKey = 'ns_pending_routing_events';
  static const _lastKnownTimezoneKey = 'ns_last_known_timezone';

  SharedPreferences? _prefs;

  Future<SharedPreferences> get _preferences async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  @override
  Future<NotificationResult<void>> saveReminder(
    ReminderNotification reminder,
  ) => _write(
    'Failed to save reminder',
    (prefs) => _updateRecords(
      prefs,
      _remindersKey,
      (records) => records['${reminder.payload.id}'] = reminder.toMap(),
    ),
  );

  @override
  Future<NotificationResult<ReminderNotification?>> getReminder(int id) async {
    try {
      final data = _records(await _preferences, _remindersKey)['$id'];
      if (data == null) return const NotificationSuccess(null);
      return NotificationSuccess(ReminderNotification.fromMap(data));
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to read reminder', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<List<ReminderNotification>>>
  getAllReminders() async {
    try {
      final records = _records(await _preferences, _remindersKey);
      return NotificationSuccess(
        _decodeValid(
          records.values,
          (data) => ReminderNotification.fromMap(data as Map<String, dynamic>),
        ),
      );
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to read reminders', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> removeReminder(int id) => _write(
    'Failed to remove reminder',
    (prefs) => _updateRecords(
      prefs,
      _remindersKey,
      (records) => records.remove('$id'),
    ),
  );

  @override
  Future<NotificationResult<void>> clearAllReminders() => _write(
    'Failed to clear reminders',
    (prefs) => prefs.remove(_remindersKey),
  );

  @override
  Future<NotificationResult<void>> saveWallClockSchedule(
    ScheduledNotification notification,
  ) => _write(
    'Failed to save schedule',
    (prefs) => _updateRecords(
      prefs,
      _wallClockSchedulesKey,
      (records) => records['${notification.payload.id}'] = notification.toMap(),
    ),
  );

  @override
  Future<NotificationResult<List<ScheduledNotification>>>
  getWallClockSchedules() async {
    try {
      final records = _records(await _preferences, _wallClockSchedulesKey);
      return NotificationSuccess(
        _decodeValid(
          records.values,
          (data) => ScheduledNotification.fromMap(data as Map<String, dynamic>),
        ),
      );
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to read schedules', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> removeWallClockSchedule(int id) => _write(
    'Failed to remove schedule',
    (prefs) => _updateRecords(
      prefs,
      _wallClockSchedulesKey,
      (records) => records.remove('$id'),
    ),
  );

  @override
  Future<NotificationResult<void>> clearWallClockSchedules() => _write(
    'Failed to clear schedules',
    (prefs) => prefs.remove(_wallClockSchedulesKey),
  );

  @override
  Future<NotificationResult<void>> savePermissionAsked(bool asked) async {
    try {
      final prefs = await _preferences;
      await prefs.setBool(_permissionAskedKey, asked);
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageWriteFailure('Failed to save permission state', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<bool>> hasPermissionBeenAsked() async {
    try {
      final prefs = await _preferences;
      return NotificationSuccess(prefs.getBool(_permissionAskedKey) ?? false);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to read permission state', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> incrementDenialCount({
    int atLeast = 1,
  }) async {
    try {
      final prefs = await _preferences;
      final current = prefs.getInt(_denialCountKey) ?? 0;
      await prefs.setInt(_denialCountKey, max(current + 1, atLeast));
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageWriteFailure('Failed to update denial count', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> resetDenialCount() async {
    try {
      final prefs = await _preferences;
      await prefs.remove(_denialCountKey);
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageWriteFailure('Failed to reset denial count', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<int>> getDenialCount() async {
    try {
      final prefs = await _preferences;
      return NotificationSuccess(prefs.getInt(_denialCountKey) ?? 0);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to read denial count', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<bool>> shouldShowPermissionDialog({
    required Duration cooldown,
  }) async {
    try {
      final prefs = await _preferences;
      final lastShown = prefs.getInt(_permissionDialogAtKey);
      if (lastShown == null) return const NotificationSuccess(true);
      final elapsed = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(lastShown),
      );
      return NotificationSuccess(elapsed >= cooldown);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to read permission dialog cooldown', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> recordPermissionPromptShown() async {
    try {
      final prefs = await _preferences;
      await prefs.setInt(
        _permissionDialogAtKey,
        DateTime.now().millisecondsSinceEpoch,
      );
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageWriteFailure('Failed to save permission dialog time', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> savePendingRoutingEvent(
    RoutingEvent event,
  ) async {
    try {
      final prefs = await _preferences;
      await prefs.reload(); // Another isolate may have changed the events.
      final events = prefs.getStringList(_pendingRoutingEventsKey) ?? [];
      events.add(jsonEncode(event.toMap()));
      await prefs.setStringList(_pendingRoutingEventsKey, events);
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageWriteFailure('Failed to save pending routing event', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<List<RoutingEvent>>>
  consumePendingRoutingEvents() async {
    try {
      final prefs = await _preferences;
      await prefs.reload(); // The background isolate writes these events.
      final encoded = prefs.getStringList(_pendingRoutingEventsKey) ?? [];
      final events = _decodeValid(
        encoded,
        (item) => RoutingEvent.fromMap(
          Map<String, dynamic>.from(jsonDecode(item) as Map),
        ),
      );
      await prefs.remove(_pendingRoutingEventsKey);
      return NotificationSuccess(events);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to restore pending routing events', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<String?>> getLastKnownTimezone() async {
    try {
      final prefs = await _preferences;
      return NotificationSuccess(prefs.getString(_lastKnownTimezoneKey));
    } catch (e, s) {
      return NotificationFailureResult(
        StorageReadFailure('Failed to read last known timezone', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> saveLastKnownTimezone(
    String timezone,
  ) async {
    try {
      final prefs = await _preferences;
      await prefs.setString(_lastKnownTimezoneKey, timezone);
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageWriteFailure('Failed to save last known timezone', e, s),
      );
    }
  }

  Future<NotificationResult<void>> _write(
    String failureMessage,
    Future<void> Function(SharedPreferences prefs) write,
  ) async {
    try {
      await write(await _preferences);
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        StorageWriteFailure(failureMessage, e, s),
      );
    }
  }

  Map<String, dynamic> _records(SharedPreferences prefs, String key) {
    final json = prefs.getString(key);
    if (json == null) return {};
    return Map<String, dynamic>.from(jsonDecode(json) as Map);
  }

  Future<void> _updateRecords(
    SharedPreferences prefs,
    String key,
    void Function(Map<String, dynamic> records) update,
  ) async {
    final records = _records(prefs, key);
    update(records);
    await prefs.setString(key, jsonEncode(records));
  }

  /// Decodes [items], dropping malformed ones so that a single corrupt record
  /// cannot make every other record unreadable.
  List<T> _decodeValid<S, T>(Iterable<S> items, T Function(S item) decode) {
    final decoded = <T>[];
    for (final item in items) {
      try {
        decoded.add(decode(item));
      } catch (_) {
        // Skip the malformed record.
      }
    }
    return decoded;
  }
}
