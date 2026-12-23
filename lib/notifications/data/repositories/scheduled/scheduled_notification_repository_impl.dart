import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide RepeatInterval;

import '../../../core/config/notification_channel_config.dart';
import '../../../core/config/notification_config.dart';
import '../../../domain/entities/notification_result.dart';
import '../../../domain/entities/routing_event.dart';
import '../../../domain/entities/scheduled_notification.dart';
import '../../../domain/failures/notification_failure.dart';
import '../../../domain/repositories/i_notification_logger.dart';
import '../../../domain/repositories/i_notification_storage.dart';
import '../../../domain/repositories/i_permission_repository.dart';
import '../../../domain/repositories/i_scheduled_notification_repository.dart';
import '../../routing/notification_response_codec.dart';
import '../../timezone/local_timezone.dart';

class ScheduledNotificationRepositoryImpl
    implements IScheduledNotificationRepository {
  final FlutterLocalNotificationsPlugin _plugin;
  final NotificationConfig _config;
  final INotificationStorage _storage;
  final INotificationLogger _logger;
  final IPermissionRepository _permissions;

  ScheduledNotificationRepositoryImpl({
    required this._config,
    required this._storage,
    required this._logger,
    required this._plugin,
    required this._permissions,
  });

  @override
  Future<NotificationResult<void>> restore({
    required bool timezoneChanged,
  }) async {
    if (!timezoneChanged) return const NotificationSuccess(null);
    try {
      final stored = await _storage.getWallClockSchedules();
      if (stored.isFailure) {
        return NotificationFailureResult(stored.failureOrNull!);
      }
      final pendingIds = await _ownPendingIds();
      for (final notification in stored.valueOrNull!) {
        final id = notification.payload.id;
        if (!pendingIds.contains(id)) {
          // Already delivered or cancelled; do not bring it back.
          await _storage.removeWallClockSchedule(id);
          continue;
        }
        final result = await schedule(notification);
        if (result.isFailure) {
          _logger.warning(
            'Could not move notification $id to the new timezone: '
            '${result.failureOrNull}',
          );
        }
      }
      return const NotificationSuccess(null);
    } catch (e, s) {
      return NotificationFailureResult(
        SchedulingFailure('Restoring schedules failed', e, s),
      );
    }
  }

  /// Pending identifiers created through [schedule], excluding reminders and
  /// notifications the app scheduled without this package.
  Future<Set<int>> _ownPendingIds() async {
    final pending = await _plugin.pendingNotificationRequests();
    return {
      for (final request in pending)
        if (decodeNotificationResponsePayload(request.payload)?.source ==
            NotificationSource.scheduled)
          request.id,
    };
  }

  @override
  Future<NotificationResult<void>> schedule(
    ScheduledNotification notification,
  ) async {
    try {
      final channel = _config.getChannel(notification.payload.channelId);
      if (channel == null) {
        return NotificationFailureResult(
          ChannelNotRegisteredFailure(notification.payload.channelId),
        );
      }

      if (notification.exactTiming) {
        final exactAlarm = await _permissions.canScheduleExactAlarms();
        if (exactAlarm.isFailure) {
          return NotificationFailureResult(exactAlarm.failureOrNull!);
        }
        if (!exactAlarm.valueOrNull!) {
          return const NotificationFailureResult(ExactAlarmPermissionFailure());
        }
      }

      final pending = await _plugin.pendingNotificationRequests();
      final platformName = defaultTargetPlatform.name;
      final platformLimit = defaultTargetPlatform == TargetPlatform.iOS
          ? 64 - _config.reminderConfig.iosReservedSlots
          : _config.reminderConfig.maxPendingNotifications;
      final effectiveLimit =
          platformLimit < _config.reminderConfig.maxPendingNotifications
          ? platformLimit
          : _config.reminderConfig.maxPendingNotifications;
      final currentCount =
          pending.length -
          (pending.any((item) => item.id == notification.payload.id) ? 1 : 0);
      if (currentCount >= effectiveLimit) {
        return NotificationFailureResult(
          PlatformLimitExceededFailure(
            platform: platformName,
            effectiveCap: effectiveLimit,
            currentCount: currentCount,
            requestedCount: 1,
            remainingCapacity: (effectiveLimit - currentCount).clamp(
              0,
              effectiveLimit,
            ),
          ),
        );
      }

      final scheduledTz = resolveScheduledTime(
        notification.scheduledTime,
        notification.semantics,
      );
      final details = _buildNotificationDetails(notification, channel);

      final matchComponents = _mapRepeatInterval(notification.repeatInterval);
      final androidMode = notification.exactTiming
          ? notification.allowWhileIdle
                ? AndroidScheduleMode.exactAllowWhileIdle
                : AndroidScheduleMode.exact
          : notification.allowWhileIdle
          ? AndroidScheduleMode.inexactAllowWhileIdle
          : AndroidScheduleMode.inexact;

      await _plugin.zonedSchedule(
        id: notification.payload.id,
        title: notification.payload.title,
        body: notification.payload.body,
        scheduledDate: scheduledTz,
        notificationDetails: details,
        androidScheduleMode: androidMode,

        matchDateTimeComponents: matchComponents,
        payload: encodeNotificationResponsePayload(
          data: notification.payload.data,
          source: NotificationSource.scheduled,
        ),
      );

      final id = notification.payload.id;
      final stored =
          notification.semantics == NotificationScheduleSemantics.localWallClock
          ? await _storage.saveWallClockSchedule(notification)
          : await _storage.removeWallClockSchedule(id);
      if (stored.isFailure) return stored;

      _logger.info(
        'Scheduled notification: ${notification.payload.id} for $scheduledTz',
      );
      return const NotificationSuccess(null);
    } catch (e, s) {
      _logger.error('Failed to schedule notification', e, s);
      return NotificationFailureResult(
        SchedulingFailure('Schedule failed', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<void>> cancel(int id) async {
    try {
      await _plugin.cancel(id: id);
      return await _storage.removeWallClockSchedule(id);
    } catch (e, s) {
      return NotificationFailureResult(UnknownFailure('Cancel failed', e, s));
    }
  }

  @override
  Future<NotificationResult<void>> cancelAll() async {
    try {
      for (final id in await _ownPendingIds()) {
        await _plugin.cancel(id: id);
      }
      return await _storage.clearWallClockSchedules();
    } catch (e, s) {
      return NotificationFailureResult(
        UnknownFailure('CancelAll failed', e, s),
      );
    }
  }

  @override
  Future<NotificationResult<List<int>>> getPendingIds() async {
    try {
      final pending = await _plugin.pendingNotificationRequests();
      return NotificationSuccess(pending.map((p) => p.id).toList());
    } catch (e, s) {
      return NotificationFailureResult(
        UnknownFailure('GetPending failed', e, s),
      );
    }
  }

  NotificationDetails _buildNotificationDetails(
    ScheduledNotification notification,
    NotificationChannelConfig channel,
  ) {
    final soundName = notification.payload.soundName ?? channel.soundName;
    final hasSound =
        soundName != null && _config.soundAssets.containsKey(soundName);
    final androidSound = hasSound
        ? RawResourceAndroidNotificationSound(soundName)
        : null;

    final android = AndroidNotificationDetails(
      channel.id,
      channel.name,
      channelDescription: channel.description,
      importance: _mapImportance(channel.importance),
      priority: Priority.high,
      playSound: !notification.payload.silent && channel.playSound,
      silent: notification.payload.silent,
      sound: androidSound,
      enableVibration: channel.enableVibration,
      vibrationPattern: channel.vibrationPattern != null
          ? Int64List.fromList(channel.vibrationPattern!)
          : null,
      color: _config.androidDefaultColor,
      icon: _config.androidDefaultIcon,
    );

    final ios = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: channel.showBadge,
      presentSound: !notification.payload.silent && channel.playSound,
      sound: hasSound ? soundName : null,
    );

    return NotificationDetails(android: android, iOS: ios);
  }

  DateTimeComponents? _mapRepeatInterval(RepeatInterval interval) =>
      switch (interval) {
        RepeatInterval.none => null,
        RepeatInterval.daily => DateTimeComponents.time,
        RepeatInterval.weekly => DateTimeComponents.dayOfWeekAndTime,
        RepeatInterval.monthly => DateTimeComponents.dayOfMonthAndTime,
        RepeatInterval.yearly => DateTimeComponents.dateAndTime,
      };

  Importance _mapImportance(ChannelImportance importance) =>
      switch (importance) {
        ChannelImportance.none => Importance.none,
        ChannelImportance.min => Importance.min,
        ChannelImportance.low => Importance.low,
        ChannelImportance.defaultImportance => Importance.defaultImportance,
        ChannelImportance.high => Importance.high,
        ChannelImportance.max => Importance.max,
      };
}
