// test/infra/notifications/notification_permission_prompt_test.dart
//
// M-37a: el permiso de notificaciones se pide una sola vez, con explicación.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/notifications/notification_permission_prompt.dart';

class _FakeGateway implements NotificationPermissionGateway {
  bool granted = false;
  bool grantsOnRequest = true;
  Object? requestError;
  int requests = 0;

  @override
  Future<bool> isGranted() async => granted;

  @override
  Future<bool> request() async {
    requests++;
    if (requestError != null) throw requestError!;
    granted = grantsOnRequest;
    return grantsOnRequest;
  }
}

class _FakeMemory implements NotificationPermissionMemory {
  bool asked = false;
  @override
  Future<bool> wasAsked() async => asked;
  @override
  Future<void> markAsked() async => asked = true;
}

void main() {
  late _FakeGateway gateway;
  late _FakeMemory memory;
  late NotificationPermissionPrompt prompt;
  late int explained;

  Future<bool> explain() async {
    explained++;
    return true;
  }

  setUp(() {
    gateway = _FakeGateway();
    memory = _FakeMemory();
    explained = 0;
    prompt = NotificationPermissionPrompt(gateway: gateway, memory: memory);
  });

  test('primera vez: explica, pide y recuerda que ya preguntó', () async {
    final outcome = await prompt.ensureAsked(explain: explain);
    expect(outcome, NotificationPermissionOutcome.granted);
    expect(explained, 1);
    expect(gateway.requests, 1);
    expect(memory.asked, isTrue);
  });

  test('ya concedido: no explica ni pide', () async {
    gateway.granted = true;
    final outcome = await prompt.ensureAsked(explain: explain);
    expect(outcome, NotificationPermissionOutcome.alreadyGranted);
    expect(explained, 0);
    expect(gateway.requests, 0);
  });

  test('una sola vez: la apertura siguiente no vuelve a preguntar', () async {
    gateway.grantsOnRequest = false;
    expect(
      await prompt.ensureAsked(explain: explain),
      NotificationPermissionOutcome.denied,
    );
    expect(
      await prompt.ensureAsked(explain: explain),
      NotificationPermissionOutcome.alreadyAsked,
    );
    expect(explained, 1);
    expect(gateway.requests, 1);
  });

  test(
    'si no quiere seguir, no se abre el diálogo del sistema ni se insiste',
    () async {
      final outcome = await prompt.ensureAsked(explain: () async => false);
      expect(outcome, NotificationPermissionOutcome.denied);
      expect(gateway.requests, 0);
      expect(
        await prompt.ensureAsked(explain: explain),
        NotificationPermissionOutcome.alreadyAsked,
      );
    },
  );

  test('doble llamada seguida: la explicación sale una sola vez', () async {
    final gate = Completer<bool>();
    final a = prompt.ensureAsked(
      explain: () {
        explained++;
        return gate.future;
      },
    );
    final b = prompt.ensureAsked(explain: explain);
    gate.complete(true);
    expect(await a, NotificationPermissionOutcome.granted);
    expect(await b, NotificationPermissionOutcome.granted);
    expect(explained, 1);
    expect(gateway.requests, 1);
  });

  test(
    'la app se cierra en medio del diálogo: no se insiste al volver',
    () async {
      final never = Completer<bool>();
      unawaited(prompt.ensureAsked(explain: () => never.future));
      await Future<void>.delayed(Duration.zero);
      expect(memory.asked, isTrue);
    },
  );

  test('falla del sistema al pedir: no lanza y cuenta como negado', () async {
    gateway.requestError = StateError('sin actividad');
    final outcome = await prompt.ensureAsked(explain: explain);
    expect(outcome, NotificationPermissionOutcome.denied);
  });

  test('falla al mostrar la explicación: no lanza', () async {
    final outcome = await prompt.ensureAsked(
      explain: () async => throw StateError('sin contexto'),
    );
    expect(outcome, NotificationPermissionOutcome.denied);
    expect(gateway.requests, 0);
  });
}
