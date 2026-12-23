import 'scheduled_notification.dart';

/// Encodes [time] so that it survives a device timezone change.
///
/// An absolute instant is written in UTC. A wall-clock time is written without
/// an offset, because only its calendar fields carry meaning.
String encodeScheduledTime(
  DateTime time,
  NotificationScheduleSemantics semantics,
) => switch (semantics) {
  NotificationScheduleSemantics.absoluteInstant =>
    time.toUtc().toIso8601String(),
  NotificationScheduleSemantics.localWallClock => _withoutOffset(
    time.toIso8601String(),
  ),
};

/// Decodes a value written by [encodeScheduledTime].
DateTime decodeScheduledTime(
  String encoded,
  NotificationScheduleSemantics semantics,
) => switch (semantics) {
  NotificationScheduleSemantics.absoluteInstant => DateTime.parse(
    encoded,
  ).toLocal(),
  NotificationScheduleSemantics.localWallClock => DateTime.parse(
    _withoutOffset(encoded),
  ),
};

String _withoutOffset(String encoded) =>
    encoded.endsWith('Z') ? encoded.substring(0, encoded.length - 1) : encoded;
