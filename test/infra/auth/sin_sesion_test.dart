// Sin sesión y sin señal, el piletero trabaja y envía después (mobile#146):
// quién es el dueño del trabajo, qué ve otro usuario y cuándo se pide iniciar
// sesión. Más lo que se borra del cifrado que no se usa.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/auth_datasource.dart';
import 'package:gpg/data/repositories/auth_repository_impl.dart';
import 'package:gpg/domain/repositories/auth_repository.dart';
import 'package:gpg/infra/auth/lus_key_service.dart';
import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/storage/legacy_worker_auth_purge.dart';
import 'package:gpg/presentation/widgets/persistent_sync_banner.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_ce/hive.dart';

class _Local extends Fake implements AuthLocalDataSource {
  _Local([this.session]);
  AuthSession? session;

  @override
  Future<AuthSession?> getSession() async => session;
}

class _Repo extends Fake implements AuthRepository {
  final states = StreamController<AuthState>.broadcast();
  bool refreshes = false;
  bool hasSdkSession = false;
  int attempts = 0;

  @override
  AuthState get syncState => AuthState.unsynced;

  @override
  Stream<AuthState> watchSyncState() => states.stream;

  @override
  Future<bool> refreshSilently() async {
    attempts++;
    return refreshes;
  }

  @override
  Future<bool> ensureValidSdkSession() async => hasSdkSession;
}

AuthSession _session(String userId, String email) => AuthSession(
  accessToken: 'a',
  refreshToken: 'r',
  userId: userId,
  email: email,
  expiresAt: DateTime.now().add(const Duration(hours: 1)),
);

void main() {
  late Directory dir;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('sin_sesion_');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('de quién son los datos de desbloqueo', () {
    test('se encuentra por el correo, sin importar mayúsculas', () async {
      final lus = LusKeyService();
      await lus.saveOwner(userId: 'u1', email: ' Ana@Gustagua.test ');

      expect(await lus.ownerIdFor('ana@gustagua.TEST'), 'u1');
      expect(await lus.ownerIdFor('beto@gustagua.test'), isNull);
    });

    test('cerrar sesión lo borra', () async {
      final lus = LusKeyService();
      await lus.saveOwner(userId: 'u1', email: 'ana@gustagua.test');

      await lus.clear();

      expect(await lus.ownerIdFor('ana@gustagua.test'), isNull);
    });

    test('se borra la clave de cifrado y el verificador queda', () async {
      final lus = LusKeyService();
      await lus.provision('clave-de-ana');
      await lus.storage.write(key: 'lus_enc_key_v1', value: 'vieja');

      await lus.purgeEncryptionKey();

      expect(await lus.storage.read(key: 'lus_enc_key_v1'), isNull);
      expect(await lus.verify('clave-de-ana'), isTrue);
    });

    test('se borra el box cifrado; sin él no pasa nada', () async {
      await (await Hive.openBox<dynamic>(kLegacyEncryptedBoxName)).close();

      await purgeLegacyEncryptedBox();
      await purgeLegacyEncryptedBox();

      expect(await Hive.boxExists(kLegacyEncryptedBoxName), isFalse);
    });
  });

  group('ingreso sin conexión', () {
    AuthRepositoryImpl repo(_Local local) =>
        AuthRepositoryImpl(localDataSource: local, logger: const NullLogger());

    test('sin sesión, el trabajo queda a nombre del dueño', () async {
      await LusKeyService().saveOwner(
        userId: 'u1',
        email: 'ana@gustagua.test',
      );
      final auth = repo(_Local());

      expect(await auth.adoptOfflineOwner('ana@gustagua.test'), isTrue);

      expect(auth.currentUserId, 'u1');
      expect(auth.syncState, AuthState.unsynced);
      // Leer la sesión (que no hay) no lo olvida.
      await auth.getCurrentUser();
      expect(auth.currentUserId, 'u1');
    });

    test('con otro correo no se adopta a nadie', () async {
      await LusKeyService().saveOwner(
        userId: 'u1',
        email: 'ana@gustagua.test',
      );

      expect(
        await repo(_Local()).adoptOfflineOwner('beto@gustagua.test'),
        isFalse,
      );
      expect(
        await repo(
          _Local(_session('u1', 'ana@gustagua.test')),
        ).adoptOfflineOwner('beto@gustagua.test'),
        isFalse,
      );
    });

    test('con la sesión guardada vale la sesión', () async {
      final auth = repo(_Local(_session('u2', 'beto@gustagua.test')));

      expect(await auth.adoptOfflineOwner('beto@gustagua.test'), isTrue);
      expect(auth.currentUserId, 'u2');
    });
  });

  group('la visita abierta es de cada usuario', () {
    test('otro no la ve ni la cierra, y al volver sigue ahí', () async {
      if (!Hive.isAdapterRegistered(VisitaActivaAdapter().typeId)) {
        Hive.registerAdapter(VisitaActivaAdapter());
      }
      var user = 'u1';
      final cache = VisitaStateCache(
        box: await Hive.openBox<VisitaActiva>('visita'),
        currentUserId: () => user,
      );
      await cache.registrarEntrada(
        visitaId: 'v1',
        cuentaId: 'c1',
        cuentaNombre: 'Hotel Sol',
        pileteroId: 'u1',
      );

      user = 'u2';
      expect(cache.visitaActiva, isNull);
      expect(await cache.registrarSalida(), isNull);
      await cache.registrarEntrada(
        visitaId: 'v2',
        cuentaId: 'c2',
        cuentaNombre: 'Hotel Mar',
        pileteroId: 'u2',
      );

      user = 'u1';
      expect(cache.visitaActivaId, 'v1');
      await cache.registrarSalida();
      expect(cache.visitaActiva, isNull);
      user = 'u2';
      expect(cache.visitaActivaId, 'v2');
    });
  });

  group('al volver la señal', () {
    Future<void> pump(
      WidgetTester tester,
      _Repo repo,
      Stream<bool> online,
      VoidCallback onLogin,
    ) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PersistentSyncBanner(
            authRepository: repo,
            onlineChanges: online,
            onLogin: onLogin,
          ),
        ),
      ),
    );

    testWidgets('sin sesión que renovar pide iniciar sesión', (tester) async {
      final repo = _Repo();
      final online = StreamController<bool>();
      var logins = 0;
      await pump(tester, repo, online.stream, () => logins++);

      online.add(true);
      await tester.pumpAndSettle();

      expect(repo.attempts, 1);
      await tester.tap(find.text(kBannerNeedsLogin));
      expect(logins, 1);
    });

    testWidgets('con sesión en el teléfono sigue reintentando', (tester) async {
      final repo = _Repo()..hasSdkSession = true;
      final online = StreamController<bool>();
      await pump(tester, repo, online.stream, () => fail('no pide ingreso'));

      online.add(false);
      await tester.pumpAndSettle();
      expect(repo.attempts, 0);
      online.add(true);
      await tester.pumpAndSettle();

      expect(find.text(kBannerNeedsLogin), findsNothing);
    });

    testWidgets('al recuperarse la sesión el aviso se va', (tester) async {
      final repo = _Repo();
      final online = StreamController<bool>();
      await pump(tester, repo, online.stream, () {});
      online.add(true);
      await tester.pumpAndSettle();

      repo.states.add(AuthState.synced);
      await tester.pumpAndSettle();

      expect(find.byType(InkWell), findsNothing);
    });
  });
}
