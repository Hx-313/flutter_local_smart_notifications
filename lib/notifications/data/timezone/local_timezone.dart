import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/scheduled_notification.dart';

/// Points `tz.local` at the device timezone and returns its identifier.
///
/// Devices still report legacy aliases such as `Asia/Calcutta` or `UTC`, which
/// only the `latest_all` database contains.
Future<String> initializeLocalTimezone() async {
  tz_data.initializeTimeZones();
  final timezone = await FlutterTimezone.getLocalTimezone();
  tz.setLocalLocation(tz.getLocation(timezone.identifier));
  return timezone.identifier;
}

/// Resolves [value] in the device timezone according to [semantics].
tz.TZDateTime resolveScheduledTime(
  DateTime value,
  NotificationScheduleSemantics semantics,
) => switch (semantics) {
  NotificationScheduleSemantics.absoluteInstant => tz.TZDateTime.from(
    value,
    tz.local,
  ),
  NotificationScheduleSemantics.localWallClock => tz.TZDateTime(
    tz.local,
    value.year,
    value.month,
    value.day,
    value.hour,
    value.minute,
    value.second,
    value.millisecond,
    value.microsecond,
  ),
};
