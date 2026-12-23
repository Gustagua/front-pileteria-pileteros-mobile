// QA de mobile#146, «sin sesión y sin señal»: el teléfono que viene de la
// versión anterior y el aviso de arriba de Home.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/auth_datasource.dart';
import 'package:gpg/data/repositories/auth_repository_impl.dart';
import 'package:gpg/domain/repositories/auth_repository.dart';
import 'package:gpg/presentation/widgets/persistent_sync_banner.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:hive_ce/hive.dart';

class _Local extends Fake implements AuthLocalDataSource {
  _Local([this.session]);
  AuthSession? session;

  @override
  Future<AuthSession?> getSession() async => session;
}

class _Repo extends Fake implements AuthRepository {
  final states = StreamController<AuthState>.broadcast();
  final online = StreamController<bool>.broadcast();
  bool refreshes = false;
  int attempts = 0;

  @override
  AuthState get syncState => AuthState.unsynced;

  @override
  Stream<AuthState> watchSyncState() => states.stream;

  @override
  Future<bool> refreshSilently() async {
    attempts++;
    if (refreshes) states.add(AuthState.synced);
    return refreshes;
  }

  @override
  Future<bool> ensureValidSdkSession() async => false;
}

Widget _banner(_Repo repo, VoidCallback onLogin) => MaterialApp(
  theme: GustaguaTheme.light,
  home: Scaffold(
    body: Column(
      children: [
        PersistentSyncBanner(
          authRepository: repo,
          onlineChanges: repo.online.stream,
          onLogin: onLogin,
        ),
      ],
    ),
  ),
);

void main() {
  late Directory dir;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('qa146_sesion_');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test(
    'quien ya tenía sesión al actualizar puede entrar sin señal si después el '
    'teléfono la pierde',
    () async {
      const email = 'ana@gustagua.test';
      // Viene de la versión anterior: sesión guardada y ningún dueño anotado.
      final local = _Local(
        AuthSession(
          accessToken: 'a',
          refreshToken: 'r',
          userId: 'u1',
          email: email,
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      AuthRepositoryImpl repo() => AuthRepositoryImpl(
        localDataSource: local,
        logger: const NullLogger(),
      );
      expect(await repo().adoptOfflineOwner(email), isTrue);

      local.session = null;

      expect(await repo().adoptOfflineOwner(email), isTrue);
    },
  );

  test(
    'quien ya tenía sesión y solo abre la app queda anotado como dueño',
    () async {
      const email = 'ana@gustagua.test';
      final local = _Local(
        AuthSession(
          accessToken: 'a',
          refreshToken: 'r',
          // El registro del repo recorta el id: como los reales, largo.
          userId: '0198f6a2-0000-7000-8000-000000000001',
          email: email,
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      AuthRepositoryImpl repo() => AuthRepositoryImpl(
        localDataSource: local,
        logger: const NullLogger(),
      );
      // El arranque de la app: no pasa por la pantalla de ingreso.
      expect(await repo().isAuthenticated(), isTrue);

      local.session = null;

      expect(await repo().adoptOfflineOwner(email), isTrue);
    },
  );

  testWidgets('al volver la señal pide iniciar sesión y el toque lleva al '
      'ingreso', (tester) async {
    final repo = _Repo();
    var logins = 0;
    await tester.pumpWidget(_banner(repo, () => logins++));

    repo.online.add(true);
    await tester.pumpAndSettle();

    expect(find.text(kBannerNeedsLogin), findsOneWidget);
    await tester.tap(find.text(kBannerNeedsLogin));
    expect(logins, 1);
    expect(repo.attempts, 1);
  });

  testWidgets('si la sesión se recupera sola, el aviso se va', (tester) async {
    final repo = _Repo()..refreshes = true;
    await tester.pumpWidget(_banner(repo, () {}));

    repo.online.add(true);
    await tester.pumpAndSettle();

    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('el aviso «Iniciá sesión…» cumple contraste y tamaño de toque', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final repo = _Repo();
    await tester.pumpWidget(_banner(repo, () {}));
    repo.online.add(true);
    await tester.pumpAndSettle();

    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });
}
