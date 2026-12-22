// lib/infra/app_version/supabase_version_requirement_source.dart
//
// Lectura de `public.app_versions` (la política deja leer a `authenticated`;
// `anon` no tiene acceso). Por eso la mínima se consulta con sesión iniciada.

import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_version_gate.dart';
import 'version_requirement.dart';

/// Arma la fuente de producción: la fila de [appCode] y [platform]
/// (`'android'` o `'ios'`). La tabla guarda una por app y plataforma.
VersionRequirementSource supabaseVersionRequirementSource({
  required SupabaseClient Function() client,
  required String appCode,
  required String platform,
  Duration timeout = const Duration(seconds: 10),
}) {
  return () async {
    final row = await client()
        .from('app_versions')
        .select('min_version, update_url')
        .eq('app_code', appCode)
        .eq('platform', platform)
        .maybeSingle()
        .timeout(timeout);
    return VersionRequirement.fromRow(row);
  };
}
