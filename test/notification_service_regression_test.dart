import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show
        AndroidFlutterLocalNotificationsPlugin,
        IOSFlutterLocalNotificationsPlugin,
        InterruptionLevel;
import 'package:flutter_local_smart_notifications/flutter_local_smart_notifications.dart';
import 'package:flutter_local_smart_notifications/notifications/data/routing/notification_response_codec.dart';
import 'package:flutter_local_smart_notifications/notifications/data/storage/notification_storage_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pluginChannel = MethodChannel(
  'dexterous.com/flutter/local_notifications',
);
const _timezoneChannel = MethodChannel('flutter_timezone');

const _channel = NotificationChannelConfig(
  id: 'general',
  name: 'General',
  description: 'General notifications',
);

NotificationConfig _config({
  PermissionConfig permissions = const PermissionConfig(),
  ReminderConfig reminders = const ReminderConfig(),
}) => NotificationConfig(
  enabledProviders: NotificationFeature.values.toSet(),
  channels: const [_channel],
  androidDefaultIcon: '@mipmap/ic_launcher',
  permissionConfig: permissions,
  reminderConfig: reminders,
  logLevel: LogLevel.none,
);

NotificationPayload _payload(
  int id, {
  String channelId = 'general',
  bool silent = false,
}) => NotificationPayload(
  id: id,
  title: 'Title',
  body: 'Body',
  channelId: channelId,
  silent: silent,
);

/// A platform-side pending entry, as the upstream plugin reports it.
Map<String, Object?> _pendingEntry(int id, NotificationSource source) => {
  'id': id,
  'title': 'Title',
  'body': 'Body',
  'payload': encodeNotificationResponsePayload(data: const {}, source: source),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late List<Map<String, Object?>> pending;
  late String deviceTimezone;

  List<Map<Object?, Object?>> argumentsOf(String method) => [
    for (final call in calls)
      if (call.method == method) call.arguments as Map<Object?, Object?>,
  ];

  void usePlatform(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    if (platform == TargetPlatform.iOS) {
      IOSFlutterLocalNotificationsPlugin.registerWith();
    } else {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
    }
  }

  Future<NotificationService> start(NotificationConfig config) async {
    final result = await NotificationService.initialize(config);
    expect(result.failureOrNull, isNull);
    return result.valueOrNull!;
  }

  setUp(() {
    calls = [];
    pending = [];
    deviceTimezone = 'Europe/London';
    SharedPreferences.setMockInitialValues({});
    usePlatform(TargetPlatform.android);
    messenger.setMockMethodCallHandler(_pluginChannel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'initialize' => true,
        'pendingNotificationRequests' => pending,
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(
      _timezoneChannel,
      (_) async => {'identifier': deviceTimezone},
    );
  });

  tearDown(() async {
    await NotificationService.instance.dispose();
    messenger.setMockMethodCallHandler(_pluginChannel, null);
    messenger.setMockMethodCallHandler(_timezoneChannel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final alias in ['Asia/Calcutta', 'Europe/Kiev', 'US/Pacific', 'UTC']) {
    test('initializes when the device reports timezone $alias', () async {
      deviceTimezone = alias;
      await start(_config());
    });
  }

  group('restoring persisted state', () {
    test('an unschedulable reminder does not block initialization', () async {
      final orphan = ReminderNotification(
        payload: _payload(1, channelId: 'removed_channel'),
        scheduledTime: DateTime(2099),
      );
      final valid = ReminderNotification(
        payload: _payload(2),
        scheduledTime: DateTime(2099),
      );
      SharedPreferences.setMockInitialValues({
        'ns_reminders': jsonEncode({'1': orphan.toMap(), '2': valid.toMap()}),
      });

      await start(_config());

      expect(argumentsOf('zonedSchedule').map((a) => a['id']), [2]);
    });

    test('malformed records are skipped', () async {
      final valid = ReminderNotification(
        payload: _payload(2),
        scheduledTime: DateTime(2099),
      );
      final event = RoutingEvent(
        target: '/kept',
        source: NotificationSource.local,
        interaction: NotificationInteraction.tap,
        timestamp: DateTime(2026),
      );
      SharedPreferences.setMockInitialValues({
        'ns_reminders': jsonEncode({
          '1': {'payload': null},
          '2': valid.toMap(),
        }),
        'ns_pending_routing_events': ['not-json', jsonEncode(event.toMap())],
      });

      final service = await start(_config());

      expect(argumentsOf('zonedSchedule').map((a) => a['id']), [2]);
      expect((await service.onRoutingEvent.first).target, '/kept');
    });

    test('events written by the background isolate are not missed', () async {
      final storage = NotificationStorageImpl();
      expect((await storage.consumePendingRoutingEvents()).valueOrNull, []);

      // Simulate a write by another isolate, behind this isolate's cache.
      final event = RoutingEvent(
        target: '/background',
        source: NotificationSource.reminder,
        interaction: NotificationInteraction.action,
        timestamp: DateTime(2026),
      );
      SharedPreferences.setMockInitialValues({
        'ns_pending_routing_events': [jsonEncode(event.toMap())],
      });

      final events = (await storage.consumePendingRoutingEvents()).valueOrNull!;
      expect(events.map((e) => e.target), ['/background']);
    });
  });

  group('timezone semantics', () {
    test('absolute instants are stored with their UTC offset', () {
      final time = DateTime(2099, 6, 1, 9);
      final reminder = ReminderNotification(
        payload: _payload(1),
        scheduledTime: time,
      ).toMap();
      final scheduled = ScheduledNotification(
        payload: _payload(1),
        scheduledTime: time,
      ).toMap();

      expect(reminder['scheduledTime'], endsWith('Z'));
      expect(scheduled['scheduledTime'], endsWith('Z'));
      expect(ReminderNotification.fromMap(reminder).scheduledTime, time);
      expect(ScheduledNotification.fromMap(scheduled).scheduledTime, time);
    });

    test('wall-clock times are stored without an offset', () {
      final map = ReminderNotification(
        payload: _payload(1),
        scheduledTime: DateTime(2099, 6, 1, 9),
        semantics: NotificationScheduleSemantics.localWallClock,
      ).toMap();

      expect(map['scheduledTime'], '2099-06-01T09:00:00.000');
    });

    test('wall-clock schedules follow the device to a new timezone', () async {
      final config = _config();
      var service = await start(config);
      for (final (id, semantics) in [
        (1, NotificationScheduleSemantics.localWallClock),
        (2, NotificationScheduleSemantics.absoluteInstant),
        (3, NotificationScheduleSemantics.localWallClock),
      ]) {
        final result = await service.scheduleNotification(
          ScheduledNotification(
            payload: _payload(id),
            scheduledTime: DateTime(2099, 6, 1, 9),
            repeatInterval: RepeatInterval.daily,
            semantics: semantics,
          ),
        );
        expect(result.failureOrNull, isNull);
      }
      await service.dispose();

      // Notification 3 is no longer pending, so it must not be resurrected.
      pending = [
        _pendingEntry(1, NotificationSource.scheduled),
        _pendingEntry(2, NotificationSource.scheduled),
      ];
      calls.clear();
      deviceTimezone = 'Asia/Tokyo';
      service = await start(config);

      final rescheduled = argumentsOf('zonedSchedule').single;
      expect(rescheduled['id'], 1);
      expect(rescheduled['timeZoneName'], 'Asia/Tokyo');
      expect(rescheduled['scheduledDateTime'], '2099-06-01T09:00:00');
    });
  });

  test('cancelAllScheduled keeps reminders', () async {
    final service = await start(_config());
    pending = [
      _pendingEntry(1, NotificationSource.scheduled),
      _pendingEntry(2, NotificationSource.reminder),
    ];

    final result = await service.cancelAllScheduled();

    expect(result.isSuccess, isTrue);
    expect(calls.where((call) => call.method == 'cancelAll'), isEmpty);
    expect(argumentsOf('cancel').map((a) => a['id']), [1]);
  });

  test('silent payloads are silent on every delivery path', () async {
    final service = await start(_config());
    await service.showNotification(_payload(1, silent: true));
    await service.showReminder(
      ReminderNotification(payload: _payload(2, silent: true)),
    );
    await service.scheduleNotification(
      ScheduledNotification(
        payload: _payload(3, silent: true),
        scheduledTime: DateTime(2099),
      ),
    );

    final delivered = [...argumentsOf('show'), ...argumentsOf('zonedSchedule')];
    expect(delivered, hasLength(3));
    for (final arguments in delivered) {
      final android = arguments['platformSpecifics']! as Map<Object?, Object?>;
      expect(android['silent'], isTrue, reason: 'id ${arguments['id']}');
      expect(android['playSound'], isFalse, reason: 'id ${arguments['id']}');
    }
  });

  for (final (critical, level) in [
    (false, InterruptionLevel.timeSensitive),
    (true, InterruptionLevel.critical),
  ]) {
    test('iOS reminders use $level when critical is $critical', () async {
      usePlatform(TargetPlatform.iOS);
      final service = await start(
        _config(permissions: PermissionConfig(requestCriticalAlert: critical)),
      );

      await service.showReminder(ReminderNotification(payload: _payload(1)));

      final ios =
          argumentsOf('show').single['platformSpecifics']!
              as Map<Object?, Object?>;
      expect(ios['interruptionLevel'], level.index);
    });
  }

  test('expired reminders do not count against the active limit', () async {
    final service = await start(
      _config(reminders: const ReminderConfig(maxActiveReminders: 1)),
    );
    final expired = ReminderNotification(
      payload: _payload(1),
      scheduledTime: DateTime(2020),
    );
    await NotificationStorageImpl().saveReminder(expired);

    final accepted = await service.scheduleReminder(
      ReminderNotification(payload: _payload(2), scheduledTime: DateTime(2099)),
    );
    final rejected = await service.scheduleReminder(
      ReminderNotification(payload: _payload(3), scheduledTime: DateTime(2099)),
    );

    expect(accepted.failureOrNull, isNull);
    expect(rejected.failureOrNull, isA<ReminderLimitExceededFailure>());
  });

  test('a permanent denial raises the count to the settings limit', () async {
    final storage = NotificationStorageImpl();

    await storage.incrementDenialCount(atLeast: 3);
    expect((await storage.getDenialCount()).valueOrNull, 3);

    await storage.incrementDenialCount();
    expect((await storage.getDenialCount()).valueOrNull, 4);
  });

  test('instant-only apps do not depend on the device timezone', () async {
    deviceTimezone = 'Unknown/Zone';
    await start(
      const NotificationConfig(
        enabledProviders: {NotificationFeature.localInstant},
        channels: [_channel],
        androidDefaultIcon: '@mipmap/ic_launcher',
        logLevel: LogLevel.none,
      ),
    );
  });

  test('a custom permission dialog can use only the public API', () {
    final config = NotificationConfig(
      enabledProviders: const {NotificationFeature.localInstant},
      channels: const [_channel],
      androidDefaultIcon: '@mipmap/ic_launcher',
      permissionDialog: _CustomDialog(),
    );

    expect(config.permissionDialog, isA<IPermissionDialog>());
  });
}

class _CustomDialog implements IPermissionDialog {
  @override
  Future<bool> show({
    required BuildContext context,
    required String title,
    required String message,
    required String openSettingsLabel,
    required String notNowLabel,
  }) async => true;
}
