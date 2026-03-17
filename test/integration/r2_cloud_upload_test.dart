// test/integration/r2_cloud_upload_test.dart
//
// Test de integración para validar la subida real de una imagen a R2
// usando el código interno de GPG Mobile y la Edge Function cloud
// sign-upload.
//
// Requisitos:
// - URL/key de Supabase cloud disponibles por dart-define, variables de
//   entorno o scripts/env.local.json.
// - Usuario válido para login por dart-define o variables de entorno:
//   R2_TEST_EMAIL y R2_TEST_PASSWORD.
// - Imagen de prueba presente en testUpload.png en la raíz del repo,
//   o path alternativo mediante R2_TEST_UPLOAD_PATH.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:gpg/data/repositories/r2_image_upload_repository.dart';
import 'package:gpg/infra/edge_functions/edge_functions_service.dart';

const _envNameDefine = String.fromEnvironment(
  'R2_TEST_ENV',
  defaultValue: 'staging',
);
const _emailDefine = String.fromEnvironment('R2_TEST_EMAIL', defaultValue: '');
const _passwordDefine = String.fromEnvironment(
  'R2_TEST_PASSWORD',
  defaultValue: '',
);
const _uploadPathDefine = String.fromEnvironment(
  'R2_TEST_UPLOAD_PATH',
  defaultValue: '../../../testUpload.png',
);
const _stagingUrlDefine = String.fromEnvironment(
  'SUPABASE_URL_STAGING',
  defaultValue: '',
);
const _stagingPublishableKeyDefine = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY_STAGING',
  defaultValue: '',
);
const _stagingAnonKeyDefine = String.fromEnvironment(
  'SUPABASE_ANON_KEY_STAGING',
  defaultValue: '',
);
const _productionUrlDefine = String.fromEnvironment(
  'SUPABASE_URL_PROD',
  defaultValue: '',
);
const _productionPublishableKeyDefine = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY_PROD',
  defaultValue: '',
);
const _productionAnonKeyDefine = String.fromEnvironment(
  'SUPABASE_ANON_KEY_PROD',
  defaultValue: '',
);

final _config = _R2CloudTestConfig.load();

@Skip(
  'Test de integración cloud - ejecutar manualmente con: '
  'flutter test test/integration/r2_cloud_upload_test.dart',
)
void main() {
  group('[R2] Upload cloud via edge function', () {
    late SupabaseClient supabase;
    late R2ImageUploadRepository repository;

    setUpAll(() async {
      if (!_config.canRun) {
        return;
      }

      supabase = SupabaseClient(_config.supabaseUrl, _config.supabaseKey);

      await supabase.auth.signInWithPassword(
        email: _config.email,
        password: _config.password,
      );

      repository = R2ImageUploadRepository(
        edgeFunctions: EdgeFunctionsService(supabase: supabase),
      );
    });

    tearDownAll(() async {
      if (!_config.canRun) {
        return;
      }

      await supabase.auth.signOut();
    });

    test(
      'sube testUpload.png a R2 y deja la URL pública accesible',
      timeout: const Timeout(Duration(minutes: 2)),
      skip: _config.skipReason,
      () async {
        final reportId = 'r2-cloud-upload-test-${DateTime.now().millisecondsSinceEpoch}';

        final result = await repository.uploadImage(
          localPath: _config.uploadPath,
          reportId: reportId,
        );

        expect(
          result.isSuccess,
          isTrue,
          reason: result.isFailure ? result.error.message : null,
        );

        final upload = result.value;

        // URL para validación manual en navegador durante pruebas live.
        print('R2_TEST_PUBLIC_URL=${upload.remoteUrl}');

        expect(upload.localPath, equals(_config.uploadPath));
        expect(upload.mimeType, equals('image/png'));
        expect(upload.size, greaterThan(0));
        expect(upload.remoteUrl, contains('/$reportId/'));
        expect(upload.remoteUrl, endsWith('.png'));

        final existsResult = await repository.imageExists(upload.remoteUrl);

        expect(existsResult.isSuccess, isTrue);
        expect(existsResult.value, isTrue);
      },
    );
  });
}

class _R2CloudTestConfig {
  const _R2CloudTestConfig({
    required this.environment,
    required this.supabaseUrl,
    required this.supabaseKey,
    required this.email,
    required this.password,
    required this.uploadPath,
    required this.canRun,
    this.skipReason,
  });

  final String environment;
  final String supabaseUrl;
  final String supabaseKey;
  final String email;
  final String password;
  final String uploadPath;
  final bool canRun;
  final String? skipReason;

  static _R2CloudTestConfig load() {
    final environment = _envNameDefine.toLowerCase() == 'production'
        ? 'production'
        : 'staging';
    final envFileValues = _readEnvLocalJson();

    final url = _firstNonEmpty([
      environment == 'production' ? _productionUrlDefine : _stagingUrlDefine,
      Platform.environment[
        environment == 'production' ? 'SUPABASE_URL_PROD' : 'SUPABASE_URL_STAGING'
      ],
      envFileValues[
        environment == 'production' ? 'SUPABASE_URL_PROD' : 'SUPABASE_URL_STAGING'
      ],
    ]);

    final key = _firstNonEmpty([
      if (environment == 'production') _productionAnonKeyDefine,
      if (environment == 'staging') _stagingAnonKeyDefine,
      Platform.environment[
        environment == 'production'
            ? 'SUPABASE_ANON_KEY_PROD'
            : 'SUPABASE_ANON_KEY_STAGING'
      ],
      envFileValues[
        environment == 'production'
            ? 'SUPABASE_ANON_KEY_PROD'
            : 'SUPABASE_ANON_KEY_STAGING'
      ],
    ]);

    final email = _firstNonEmpty([
      _emailDefine,
      Platform.environment['R2_TEST_EMAIL'],
      Platform.environment['GPG_R2_TEST_EMAIL'],
    ]);
    final password = _firstNonEmpty([
      _passwordDefine,
      Platform.environment['R2_TEST_PASSWORD'],
      Platform.environment['GPG_R2_TEST_PASSWORD'],
    ]);
    final uploadPath = _resolveFilePath(_uploadPathDefine);

    final missing = <String>[];
    if (url.isEmpty) {
      missing.add('Supabase URL ($environment)');
    }
    if (key.isEmpty) {
      missing.add('Supabase publishable/anon key ($environment)');
    }
    if (email.isEmpty) {
      missing.add('R2_TEST_EMAIL');
    }
    if (password.isEmpty) {
      missing.add('R2_TEST_PASSWORD');
    }
    if (uploadPath == null) {
      missing.add('testUpload.png');
    }

    if (missing.isNotEmpty) {
      return _R2CloudTestConfig(
        environment: environment,
        supabaseUrl: url,
        supabaseKey: key,
        email: email,
        password: password,
        uploadPath: uploadPath ?? _uploadPathDefine,
        canRun: false,
        skipReason:
            'Falta configuración para correr el test cloud: ${missing.join(', ')}.',
      );
    }

    return _R2CloudTestConfig(
      environment: environment,
      supabaseUrl: url,
      supabaseKey: key,
      email: email,
      password: password,
      uploadPath: uploadPath!,
      canRun: true,
    );
  }

  static Map<String, String> _readEnvLocalJson() {
    final scriptFile = File(Platform.script.toFilePath());
    final testDir = scriptFile.parent.path;
    final appDir = path.dirname(path.dirname(testDir));
    
    final candidates = [
      path.join(Directory.current.path, 'scripts', 'env.local.json'),
      path.join(appDir, '..', '..', 'scripts', 'env.local.json'),
      path.join(appDir, 'scripts', 'env.local.json'),
      path.join(Directory.current.path, '..', '..', '..', 'scripts', 'env.local.json'),
      '/c/Repos/gustagua/scripts/env.local.json',
      'c:\\Repos\\gustagua\\scripts\\env.local.json',
    ];

    for (final candidate in candidates) {
      final file = File(path.normalize(candidate));
      if (!file.existsSync()) {
        continue;
      }

      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map<String, dynamic>) {
          return decoded.map(
            (key, value) => MapEntry(key, value?.toString() ?? ''),
          );
        }
      } catch (_) {
        continue;
      }
    }

    return const {};
  }

  static String? _resolveFilePath(String rawPath) {
    final candidates = <String>[rawPath];

    if (!path.isAbsolute(rawPath)) {
      candidates.add(path.join(Directory.current.path, rawPath));
      candidates.add(path.join(Directory.current.path, '..', '..', '..', rawPath));
      candidates.add(path.join(Directory.current.path, '..', '..', '..', 'testUpload.png'));
      candidates.add(path.join(Directory.current.path, 'testUpload.png'));
    }

    for (final candidate in candidates) {
      final normalized = path.normalize(candidate);
      if (File(normalized).existsSync()) {
        return normalized;
      }
    }

    return null;
  }
}

String _firstNonEmpty(Iterable<String?> values) {
  for (final value in values) {
    if (value != null && value.trim().isNotEmpty) {
      return value.trim();
    }
  }

  return '';
}