import 'package:flutter/widgets.dart';

/// Custom UI shown when notification permission must be changed in settings.
///
/// Pass an implementation to `NotificationConfig.permissionDialog` to replace
/// the default Material dialog.
abstract interface class IPermissionDialog {
  /// Shows the explanation and returns whether to open the system settings.
  Future<bool> show({
    required BuildContext context,
    required String title,
    required String message,
    required String openSettingsLabel,
    required String notNowLabel,
  });
}
