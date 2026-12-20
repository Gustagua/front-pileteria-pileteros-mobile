// test/infra/sync/foreground/plugin_upload_service_gateway_test.dart
//
// M-37a: lo que el gateway le pide al plugin nativo: servicio de tipo dataSync,
// que no revive solo (START_NOT_STICKY), con barra de progreso y fijo.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/plugin_upload_service_gateway.dart';
import 'package:gpg/infra/sync/foreground/upload_progress.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final calls = <MethodCall>[];

  const content = UploadNotificationContent(
    title: 'Enviando reporte de Norte',
    body: 'Foto 3 de 8',
    percent: 31,
  );

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('en Android', () {
    setUp(() {
      calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
    });

    test('start: canal y servicio dataSync, no sticky, con la barra', () async {
      await PluginUploadServiceGateway().start(content);

      expect(calls.map((c) => c.method), [
        'createNotificationChannel',
        'startForegroundService',
      ]);
      final args = calls.last.arguments as Map<Object?, Object?>;
      final data = args['notificationData'] as Map<Object?, Object?>;
      expect(data['id'], PluginUploadServiceGateway.notificationId);
      expect(data['title'], 'Enviando reporte de Norte');
      expect(data['body'], 'Foto 3 de 8');
      // START_NOT_STICKY: si el proceso muere, el sistema no revive el servicio.
      expect(args['startType'], AndroidServiceStartType.startNotSticky.index);
      expect(args['foregroundServiceTypes'], [
        AndroidServiceForegroundType.foregroundServiceTypeDataSync.value,
      ]);
      final specifics = data['platformSpecifics'] as Map<Object?, Object?>;
      expect(specifics['ongoing'], isTrue);
      expect(specifics['showProgress'], isTrue);
      expect(specifics['progress'], 31);
      expect(specifics['maxProgress'], 100);
      expect(specifics['indeterminate'], isFalse);
      expect(specifics['channelId'], PluginUploadServiceGateway.channelId);
    });

    test('start sin porcentaje: barra indeterminada', () async {
      await PluginUploadServiceGateway().start(
        const UploadNotificationContent(title: 't', body: 'Enviando los datos'),
      );
      final data =
          (calls.last.arguments as Map<Object?, Object?>)['notificationData']
              as Map<Object?, Object?>;
      final specifics = data['platformSpecifics'] as Map<Object?, Object?>;
      expect(specifics['indeterminate'], isTrue);
    });

    test(
      'update: la misma notificación (mismo id), sin reiniciar el servicio',
      () async {
        await PluginUploadServiceGateway().update(content);
        expect(calls.single.method, 'show');
        final args = calls.single.arguments as Map<Object?, Object?>;
        expect(args['id'], PluginUploadServiceGateway.notificationId);
        expect(args['body'], 'Foto 3 de 8');
      },
    );

    test('stop: detiene el servicio y quita la notificación', () async {
      await PluginUploadServiceGateway().stop();
      expect(calls.map((c) => c.method), ['stopForegroundService', 'cancel']);
      expect(
        (calls.last.arguments as Map<Object?, Object?>)['id'],
        PluginUploadServiceGateway.notificationId,
      );
    });
  });

  test('fuera de Android lanza (quien lo usa sigue sin servicio)', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final gateway = PluginUploadServiceGateway();
    await expectLater(gateway.start(content), throwsUnsupportedError);
    await expectLater(gateway.stop(), throwsUnsupportedError);
  });
}
