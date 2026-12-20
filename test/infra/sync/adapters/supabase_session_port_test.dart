// test/infra/sync/adapters/supabase_session_port_test.dart
//
// SYNC-22 (mobile#64): el adaptador de sesión del motor. Sesión vencida,
// renovación, y que la falta de red no cierre la sesión (D-30).

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/plugin_connectivity_port.dart';
import 'package:gpg/infra/sync/adapters/supabase_session_port.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class _MockGoTrueClient extends Mock implements GoTrueClient {}

Session _session(
  String userId, {
  String? refreshToken = 'refresh',
  int expiresIn = 3600,
}) => Session(
  accessToken: 'access-$userId',
  tokenType: 'bearer',
  refreshToken: refreshToken,
  expiresIn: expiresIn,
  user: User(
    id: userId,
    appMetadata: const {},
    userMetadata: const {},
    aud: 'authenticated',
    createdAt: '2026-12-20T00:00:00Z',
  ),
);

void main() {
  late _MockGoTrueClient auth;
  late StreamController<AuthState> authEvents;
  late InMemorySyncTriggers triggers;
  Session? current;
  SupabaseSessionPort? port;

  SupabaseSessionPort build() {
    port = SupabaseSessionPort(auth: auth, triggers: triggers);
    return port!;
  }

  setUp(() {
    current = _session('u1');
    auth = _MockGoTrueClient();
    authEvents = StreamController<AuthState>.broadcast();
    triggers = InMemorySyncTriggers();
    when(() => auth.currentSession).thenAnswer((_) => current);
    when(() => auth.onAuthStateChange).thenAnswer((_) => authEvents.stream);
  });

  tearDown(() async {
    await port?.dispose();
    port = null;
    await authEvents.close();
    triggers.dispose();
  });

  group('quién tiene sesión', () {
    test('con sesión del SDK, el usuario es el de esa sesión', () {
      expect(build().currentUserId, 'u1');
    });

    test('sin sesión en el SDK, no hay usuario', () {
      current = null;

      expect(build().currentUserId, isNull);
    });

    test(
      'sesión sin token de renovación: no se puede renovar, no hay sesión',
      () {
        current = _session('u1', refreshToken: '');

        expect(build().currentUserId, isNull);
      },
    );
  });

  group('sesión vencida', () {
    test('token de acceso vencido pero renovable: la sesión sigue', () {
      // expiresIn negativo: el token de acceso ya venció. El SDK lo renueva
      // solo cuando haya red; mientras, lo pendiente espera.
      current = _session('u1', expiresIn: -60);

      expect(build().currentUserId, 'u1');
    });

    test('el servidor rechazó la renovación: cierre y aviso', () async {
      final session = build();
      final seen = <String?>[];
      final sub = session.changes.listen(seen.add);

      current = null;
      authEvents.add(const AuthState(AuthChangeEvent.signedOut, null));
      await pumpEventQueue();

      expect(session.currentUserId, isNull);
      expect(seen, [null]);
      await sub.cancel();
    });

    test('un cierre repetido no se avisa dos veces', () async {
      final session = build();
      final seen = <String?>[];
      final sub = session.changes.listen(seen.add);

      current = null;
      authEvents
        ..add(const AuthState(AuthChangeEvent.signedOut, null))
        ..add(const AuthState(AuthChangeEvent.signedOut, null));
      await pumpEventQueue();

      expect(seen, [null]);
      await sub.cancel();
    });

    test(
      'volver a iniciar sesión avisa el usuario y despierta al motor',
      () async {
        current = null;
        final session = build();
        final seen = <String?>[];
        final sub = session.changes.listen(seen.add);

        current = _session('u1');
        authEvents.add(AuthState(AuthChangeEvent.signedIn, current));
        await pumpEventQueue();

        expect(session.currentUserId, 'u1');
        expect(seen, ['u1']);
        expect(triggers.fired, [SyncTriggerReason.sessionChanged]);
        await sub.cancel();
      },
    );
  });

  group('renovación', () {
    test(
      'renovar el token despierta al motor pero no cambia de usuario',
      () async {
        final session = build();
        final seen = <String?>[];
        final sub = session.changes.listen(seen.add);

        current = _session('u1');
        authEvents.add(AuthState(AuthChangeEvent.tokenRefreshed, current));
        await pumpEventQueue();

        expect(seen, isEmpty);
        expect(triggers.fired, [SyncTriggerReason.sessionChanged]);
        await sub.cancel();
      },
    );

    test('otro usuario inicia sesión: se avisa el cambio', () async {
      final session = build();
      final seen = <String?>[];
      final sub = session.changes.listen(seen.add);

      current = _session('u2');
      authEvents.add(AuthState(AuthChangeEvent.signedIn, current));
      await pumpEventQueue();

      expect(session.currentUserId, 'u2');
      expect(seen, ['u2']);
      await sub.cancel();
    });

    test(
      'el evento inicial y la recuperación de contraseña no despiertan al motor',
      () async {
        build();

        authEvents
          ..add(AuthState(AuthChangeEvent.initialSession, current))
          ..add(AuthState(AuthChangeEvent.passwordRecovery, current));
        await pumpEventQueue();

        expect(triggers.fired, isEmpty);
      },
    );
  });

  group('sin red (D-30)', () {
    test(
      'una renovación que falla por falta de red no cierra la sesión',
      () async {
        final session = build();
        final seen = <String?>[];
        final sub = session.changes.listen(seen.add);

        authEvents.addError(AuthRetryableFetchException(message: 'sin señal'));
        authEvents.addError(const SocketException('sin red'));
        await pumpEventQueue();

        expect(session.currentUserId, 'u1');
        expect(seen, isEmpty);
        expect(triggers.fired, isEmpty);
        await sub.cancel();
      },
    );

    test('perder la red no cambia la sesión ni la avisa', () async {
      final session = build();
      final seen = <String?>[];
      final sub = session.changes.listen(seen.add);
      final network = StreamController<List<ConnectivityResult>>.broadcast();
      var reading = [ConnectivityResult.wifi];
      final connectivity = PluginConnectivityPort(
        read: () async => reading,
        onChanged: network.stream,
      );
      await connectivity.check();

      reading = [ConnectivityResult.none];
      network.add(reading);
      await pumpEventQueue();

      expect(await connectivity.check(), NetworkKind.none);
      expect(session.currentUserId, 'u1');
      expect(seen, isEmpty);
      await sub.cancel();
      await connectivity.dispose();
      await network.close();
    });
  });

  test('después de dispose no avisa más', () async {
    final session = build();
    final seen = <String?>[];
    final sub = session.changes.listen(seen.add, onError: (_) {});

    await session.dispose();
    current = null;
    authEvents.add(const AuthState(AuthChangeEvent.signedOut, null));
    await pumpEventQueue();

    expect(seen, isEmpty);
    await sub.cancel();
  });
}
