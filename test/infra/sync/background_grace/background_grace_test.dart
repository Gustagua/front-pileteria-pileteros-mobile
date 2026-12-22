// test/infra/sync/background_grace/background_grace_test.dart
//
// M-38a: API Dart de la prórroga de iOS (pedir y soltar), probada con un
// emisor de salida falso y un gateway de mentira (no depende del motor).
//  - si el sistema no da la prórroga, la app sigue sin ella y no falla;
//  - el vencimiento lo atiende el nativo: Dart solo recibe el aviso;
//  - una sola prórroga por salida: doble pedido no la duplica;
//  - casos límite: falla a mitad, pedidos seguidos sin esperar, reentrada.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/background_grace/background_grace.dart';
import 'package:gpg/infra/sync/background_grace/background_grace_gateway.dart';
import 'package:gpg/infra/sync/background_grace/pending_photos_notice.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;

class _FakeGateway implements BackgroundGraceGateway {
  final List<String> calls = [];
  final List<PendingPhotosNotice> notices = [];
  final StreamController<BackgroundGraceSignal> _signals =
      StreamController<BackgroundGraceSignal>.broadcast(sync: true);

  bool grant = true;
  Object? beginError;
  Object? updateError;
  Object? endError;
  Completer<void>? beginGate;

  @override
  Future<bool> begin(PendingPhotosNotice notice) async {
    calls.add('begin');
    if (beginGate != null) await beginGate!.future;
    if (beginError != null) throw beginError!;
    notices.add(notice);
    return grant;
  }

  @override
  Future<void> updateNotice(PendingPhotosNotice notice) async {
    calls.add('update');
    if (updateError != null) throw updateError!;
    notices.add(notice);
  }

  @override
  Future<void> end(PendingPhotosNotice notice) async {
    calls.add('end');
    if (endError != null) throw endError!;
    notices.add(notice);
  }

  @override
  Stream<BackgroundGraceSignal> get signals => _signals.stream;

  void emit(BackgroundGraceSignal s) => _signals.add(s);
}

class _RecordingLogger extends NullLogger {
  _RecordingLogger();
  final List<String> warnings = [];
  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      warnings.add(message);
}

/// Emisor de salida falso: hace de motor de subida (que es otro issue).
class _FakeExitEmitter {
  _FakeExitEmitter(this.grace);
  final BackgroundGrace grace;

  Future<void> leaveWith({required int photos, required int uploaded}) async {
    await grace.request(remainingPhotos: photos);
    for (var done = 1; done <= uploaded; done++) {
      await grace.updateRemaining(photos - done);
    }
    await grace.release(remainingPhotos: photos - uploaded);
  }
}

void main() {
  late _FakeGateway gateway;
  late _RecordingLogger logger;
  late BackgroundGrace grace;

  setUp(() {
    gateway = _FakeGateway();
    logger = _RecordingLogger();
    grace = BackgroundGrace(gateway: gateway, logger: logger);
  });

  tearDown(() => grace.dispose());

  group('pedir', () {
    test(
      'el sistema la da: queda en curso y el aviso lleva la cuenta',
      () async {
        final ok = await grace.request(remainingPhotos: 4);
        expect(ok, isTrue);
        expect(grace.isActive, isTrue);
        expect(gateway.notices.single.title, 'Quedan 4 fotos por enviar');
      },
    );

    test(
      'el sistema no la da: devuelve false, deja aviso en el log y no falla',
      () async {
        gateway.grant = false;
        final ok = await grace.request(remainingPhotos: 2);
        expect(ok, isFalse);
        expect(grace.isActive, isFalse);
        expect(logger.warnings, hasLength(1));
        // Sin prórroga, soltar y actualizar son inocuos.
        await grace.updateRemaining(1);
        await grace.release(remainingPhotos: 1);
        expect(gateway.calls, ['begin']);
      },
    );

    test(
      'el pedido lanza: no propaga, devuelve false y sigue sin prórroga',
      () async {
        gateway.beginError = StateError('canal roto');
        expect(await grace.request(remainingPhotos: 2), isFalse);
        expect(grace.isActive, isFalse);
        expect(logger.warnings.single, contains('sigo sin ella'));
      },
    );

    test('falla a mitad: el pedido siguiente se atiende normalmente', () async {
      gateway.beginError = StateError('una vez');
      await grace.request(remainingPhotos: 2);
      gateway.beginError = null;
      expect(await grace.request(remainingPhotos: 2), isTrue);
      expect(grace.isActive, isTrue);
    });

    test(
      'doble pedido seguido sin esperar: ni se pisan ni se pierden',
      () async {
        gateway.beginGate = Completer<void>();
        final first = grace.request(remainingPhotos: 3);
        final second = grace.request(remainingPhotos: 2);
        await Future<void>.delayed(Duration.zero);
        // El segundo no empezó: espera al primero.
        expect(gateway.calls, ['begin']);
        gateway.beginGate!.complete();
        expect(await first, isTrue);
        expect(await second, isTrue);
        expect(gateway.calls, ['begin', 'begin']);
        expect(gateway.notices.last.remainingPhotos, 2);
        expect(grace.isActive, isTrue);
      },
    );
  });

  group('actualizar la cuenta', () {
    test(
      'cambia el aviso; una cuenta igual no vuelve a llamar al nativo',
      () async {
        await grace.request(remainingPhotos: 3);
        await grace.updateRemaining(2);
        await grace.updateRemaining(2);
        expect(gateway.calls, ['begin', 'update']);
        expect(gateway.notices.last.title, 'Quedan 2 fotos por enviar');
      },
    );

    test('sin prórroga en curso no hace nada', () async {
      await grace.updateRemaining(1);
      expect(gateway.calls, isEmpty);
    });

    test('si el nativo falla al actualizar, no propaga', () async {
      await grace.request(remainingPhotos: 3);
      gateway.updateError = StateError('x');
      await grace.updateRemaining(2);
      expect(grace.isActive, isTrue);
      expect(logger.warnings.single, contains('aviso de la prórroga'));
    });
  });

  group('soltar', () {
    test(
      'suelta con las fotos que quedaron: el nativo recibe esa cuenta',
      () async {
        await grace.request(remainingPhotos: 3);
        await grace.release(remainingPhotos: 2);
        expect(grace.isActive, isFalse);
        expect(gateway.calls, ['begin', 'end']);
        expect(gateway.notices.last.remainingPhotos, 2);
        expect(gateway.notices.last.shouldShow, isTrue);
      },
    );

    test('terminó todo: suelta sin fotos pendientes (sin aviso)', () async {
      await grace.request(remainingPhotos: 1);
      await grace.release();
      expect(gateway.notices.last.shouldShow, isFalse);
    });

    test(
      'es idempotente: soltar dos veces llama una sola vez al nativo',
      () async {
        await grace.request(remainingPhotos: 1);
        await grace.release();
        await grace.release();
        expect(gateway.calls.where((c) => c == 'end'), hasLength(1));
      },
    );

    test('si el nativo falla al soltar, no propaga y queda suelta', () async {
      await grace.request(remainingPhotos: 1);
      gateway.endError = StateError('x');
      await grace.release(remainingPhotos: 1);
      expect(grace.isActive, isFalse);
      expect(logger.warnings.single, contains('soltar'));
    });

    test(
      'soltar y pedir sin esperar: la segunda salida arranca limpia',
      () async {
        await grace.request(remainingPhotos: 2);
        final release = grace.release(remainingPhotos: 2);
        final again = grace.request(remainingPhotos: 2);
        await release;
        expect(await again, isTrue);
        expect(gateway.calls, ['begin', 'end', 'begin']);
        expect(grace.isActive, isTrue);
      },
    );
  });

  group('vencimiento (lo atiende el nativo)', () {
    test(
      '«ending» le llega a quien corre la cola, con la prórroga viva',
      () async {
        await grace.request(remainingPhotos: 2);
        final seen = <BackgroundGraceSignal>[];
        grace.signals.listen(seen.add);
        gateway.emit(BackgroundGraceSignal.ending);
        await Future<void>.delayed(Duration.zero);
        expect(seen, [BackgroundGraceSignal.ending]);
        expect(grace.isActive, isTrue);
      },
    );

    test(
      '«expired»: el nativo ya la cerró; Dart no la suelta otra vez',
      () async {
        await grace.request(remainingPhotos: 2);
        final seen = <BackgroundGraceSignal>[];
        grace.signals.listen(seen.add);
        gateway.emit(BackgroundGraceSignal.expired);
        await Future<void>.delayed(Duration.zero);
        expect(seen, [BackgroundGraceSignal.expired]);
        expect(grace.isActive, isFalse);
        await grace.release(remainingPhotos: 2);
        expect(gateway.calls, ['begin']);
      },
    );

    test('vuelve a salir tras un vencimiento: pide otra prórroga', () async {
      await grace.request(remainingPhotos: 2);
      gateway.emit(BackgroundGraceSignal.expired);
      expect(await grace.request(remainingPhotos: 1), isTrue);
      expect(gateway.calls, ['begin', 'begin']);
    });
  });

  group('con el emisor de salida falso', () {
    test(
      'sale con 5 fotos, sube 2 y suelta con 3: el nativo avisa «3»',
      () async {
        await _FakeExitEmitter(grace).leaveWith(photos: 5, uploaded: 2);
        expect(gateway.calls, ['begin', 'update', 'update', 'end']);
        expect(gateway.notices.last.title, 'Quedan 3 fotos por enviar');
        expect(grace.isActive, isFalse);
      },
    );

    test('sube todo antes de soltar: no queda aviso', () async {
      await _FakeExitEmitter(grace).leaveWith(photos: 2, uploaded: 2);
      expect(gateway.notices.last.shouldShow, isFalse);
    });

    test(
      'dos salidas seguidas (volver atrás y reentrar) no se mezclan',
      () async {
        final emitter = _FakeExitEmitter(grace);
        await emitter.leaveWith(photos: 3, uploaded: 1);
        await emitter.leaveWith(photos: 2, uploaded: 0);
        expect(gateway.calls.where((c) => c == 'begin'), hasLength(2));
        expect(gateway.calls.where((c) => c == 'end'), hasLength(2));
        expect(gateway.notices.last.remainingPhotos, 2);
      },
    );
  });

  test('la versión sin plataforma (no iOS) no da prórroga ni falla', () async {
    final noop = BackgroundGrace(gateway: const NoopBackgroundGraceGateway());
    expect(await noop.request(remainingPhotos: 3), isFalse);
    await noop.updateRemaining(2);
    await noop.release(remainingPhotos: 2);
    await noop.dispose();
  });
}
