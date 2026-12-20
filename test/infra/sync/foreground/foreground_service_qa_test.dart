// test/infra/sync/foreground/foreground_service_qa_test.dart
//
// QA #69 (M-37a): hallazgos del servicio en primer plano. Los tests con skip
// documentan un hallazgo abierto: el implementador saca la marca al arreglarlo.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/upload_foreground_service.dart';
import 'package:gpg/infra/sync/foreground/upload_progress.dart';
import 'package:gpg/infra/sync/foreground/upload_service_gateway.dart';

class _GatedGateway implements UploadServiceGateway {
  final List<String> calls = [];
  Completer<void>? updateGate;

  @override
  Future<void> start(UploadNotificationContent content) async =>
      calls.add('start');

  @override
  Future<void> update(UploadNotificationContent content) async {
    calls.add('update ${content.body}');
    if (updateGate != null) await updateGate!.future;
  }

  @override
  Future<void> stop() async => calls.add('stop');
}

class _ManualTimer implements Timer {
  _ManualTimer(this.callback);
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;
  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }

  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled && !fired;
  @override
  int get tick => fired ? 1 : 0;
}

void main() {
  test(
    'un aviso con avance real no se pierde si el corte por inactividad vence '
    'mientras está en cola',
    () async {
      final gateway = _GatedGateway();
      final timers = <_ManualTimer>[];
      final service = UploadForegroundService(
        gateway: gateway,
        timerFactory: (d, cb) {
          final t = _ManualTimer(cb);
          timers.add(t);
          return t;
        },
      );
      await service.start(
        const UploadProgress(reportLabel: 'X', photoNumber: 1, photoTotal: 8),
      );

      // Un aviso lento en vuelo y otro con avance real detrás.
      gateway.updateGate = Completer<void>();
      final slow = service.update(
        const UploadProgress(reportLabel: 'X', photoNumber: 2, photoTotal: 8),
      );
      final fresh = service.update(
        const UploadProgress(reportLabel: 'X', photoNumber: 3, photoTotal: 8),
      );
      await Future<void>.delayed(Duration.zero);

      // Vence el plazo del aviso 2 mientras el 3 espera su turno.
      timers.firstWhere((t) => t.isActive).fire();
      gateway.updateGate!.complete();
      gateway.updateGate = null;
      await slow;
      await fresh;
      await Future<void>.delayed(Duration.zero);

      // El aviso 3 llegó con avance: el servicio tiene que seguir vivo.
      expect(service.isRunning, isTrue);
    },
    skip:
        'QA #69 (menor): el corte por inactividad ya encolado detiene el '
        'servicio aunque llegó un aviso con avance antes de que corra',
  );

  test(
    'solo datos con fotos por venir: no dice «Foto 1 de N»',
    () {
      final c = const UploadProgress(
        reportLabel: 'Pileta Norte',
        photoNumber: 0,
        photoTotal: 8,
      ).toContent();
      // upload_progress.dart documenta photoNumber 0 = «salen solo los datos».
      expect(c.body, isNot('Foto 1 de 8'));
    },
    skip:
        'QA #69 (menor): photoNumber 0 con fotos por venir muestra «Foto 1 de '
        'N» aunque todavía sale solo el reporte',
  );
}
