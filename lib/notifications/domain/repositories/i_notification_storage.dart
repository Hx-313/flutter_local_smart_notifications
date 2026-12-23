// lib/services/notifications/domain/repositories/i_notification_storage.dart
// DOMAIN | Storage interface for reminders, schedules, permissions, routing

import '../entities/reminder_notification.dart';
import '../entities/notification_result.dart';
import '../entities/routing_event.dart';
import '../entities/scheduled_notification.dart';

abstract interface class INotificationStorage {
  // Pending Reminders (for reboot survival)
  Future<NotificationResult<void>> saveReminder(ReminderNotification reminder);
  Future<NotificationResult<ReminderNotification?>> getReminder(int id);
  Future<NotificationResult<List<ReminderNotification>>> getAllReminders();
  Future<NotificationResult<void>> removeReminder(int id);
  Future<NotificationResult<void>> clearAllReminders();

  // Wall-clock schedules (for timezone changes)
  Future<NotificationResult<void>> saveWallClockSchedule(
    ScheduledNotification notification,
  );
  Future<NotificationResult<List<ScheduledNotification>>>
  getWallClockSchedules();
  Future<NotificationResult<void>> removeWallClockSchedule(int id);
  Future<NotificationResult<void>> clearWallClockSchedules();

  // Permission tracking
  Future<NotificationResult<void>> savePermissionAsked(bool asked);
  Future<NotificationResult<bool>> hasPermissionBeenAsked();
  Future<NotificationResult<void>> incrementDenialCount({int atLeast = 1});
  Future<NotificationResult<void>> resetDenialCount();
  Future<NotificationResult<int>> getDenialCount();
  Future<NotificationResult<bool>> shouldShowPermissionDialog({
    required Duration cooldown,
  });
  Future<NotificationResult<void>> recordPermissionPromptShown();
  Future<NotificationResult<void>> savePendingRoutingEvent(RoutingEvent event);
  Future<NotificationResult<List<RoutingEvent>>> consumePendingRoutingEvents();
  Future<NotificationResult<String?>> getLastKnownTimezone();
  Future<NotificationResult<void>> saveLastKnownTimezone(String timezone);
}
