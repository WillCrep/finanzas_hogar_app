import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as timezone_data;
import 'package:timezone/timezone.dart' as timezone;
import 'automatic_payment_schedule.dart';

class PaymentNotificationService {
  static const _payloadPrefix = 'fixed-payment:';
  static const _channelId = 'fixed_payment_due';
  static const _channelName = 'Vencimientos de pagos fijos';
  static final _notifications = FlutterLocalNotificationsPlugin();
  static Future<void>? _initialization;
  static void Function(String? payload)? onNotificationTap;

  static bool get _isSupported =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<void> initialize() {
    if (!_isSupported) return Future<void>.value();
    return _initialization ??= _initialize();
  }

  static Future<void> _initialize() async {
    timezone_data.initializeTimeZones();
    try {
      final timeZoneInfo = await FlutterTimezone.getLocalTimezone();
      timezone.setLocalLocation(timezone.getLocation(timeZoneInfo.identifier));
    } catch (error, stackTrace) {
      // Una zona no reconocida no debe impedir que la app arranque ni que
      // el usuario pueda activar las demás funciones.
      debugPrint('No se pudo detectar la zona horaria local: $error');
      debugPrintStack(stackTrace: stackTrace);
      timezone.setLocalLocation(timezone.getLocation('UTC'));
    }

    await _notifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) =>
          onNotificationTap?.call(response.payload),
    );
  }

  static Future<bool?> requestPermission() async {
    if (!_isSupported) return null;
    await initialize();
    if (defaultTargetPlatform == TargetPlatform.android) {
      return _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    }
    return _notifications
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);
  }

  static Future<void> synchronize(
    List<Map<String, dynamic>> subscriptions,
  ) async {
    if (!_isSupported) return;
    await initialize();

    final expectedNotificationIds = <int>{};
    for (final subscription in subscriptions) {
      if ((subscription['reminderEnabled'] as int? ?? 1) != 1) continue;

      final dueDay = subscription['dueDay'] as int;
      var dueDate = subscription['nextAutomaticDate'] == null
          ? AutomaticPaymentSchedule.firstDueDateOnOrAfter(DateTime.now(), dueDay)
          : AutomaticPaymentSchedule.parseDate(
              subscription['nextAutomaticDate'] as String,
            );
      final reminderDays = (subscription['reminderDaysBefore'] as int? ?? 5)
          .clamp(0, 30);
      var reminderDate = dueDate.subtract(Duration(days: reminderDays));
      final today = timezone.TZDateTime.now(timezone.local);
      while (!reminderDate.isAfter(today)) {
        dueDate = AutomaticPaymentSchedule.nextDueDate(dueDate, dueDay);
        reminderDate = dueDate.subtract(Duration(days: reminderDays));
      }

      final id = 100000 + (subscription['id'] as int);
      final scheduledDate = timezone.TZDateTime(
        timezone.local,
        reminderDate.year,
        reminderDate.month,
        reminderDate.day,
        9,
      );
      if (!scheduledDate.isAfter(timezone.TZDateTime.now(timezone.local))) {
        continue;
      }

      expectedNotificationIds.add(id);
      final amount = (subscription['amount'] as num).toStringAsFixed(2);
      final isVariable = (subscription['amountType'] as String? ?? 'FIXED') == 'VARIABLE';
      final autoPayment = (subscription['autoPayment'] as int? ?? 0) == 1;
      await _notifications.zonedSchedule(
        id: id,
        title: 'Recordatorio: ${subscription['name']}',
        body: isVariable
            ? 'Monto pendiente • ${subscription['accountName']}'
            : (autoPayment
                ? 'Se registrará en $reminderDays días • $amount ${subscription['currency'] ?? 'PEN'}'
                : 'Vence en $reminderDays días • ${subscription['accountName']}'),
        scheduledDate: scheduledDate,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: 'Avisos de vencimientos de pagos fijos.',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: '$_payloadPrefix${subscription['id']}',
      );
    }

    final pending = await _notifications.pendingNotificationRequests();
    for (final request in pending) {
      if (request.payload?.startsWith(_payloadPrefix) == true &&
          !expectedNotificationIds.contains(request.id)) {
        await _notifications.cancel(id: request.id);
      }
    }
  }
}
