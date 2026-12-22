import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../core/service_locator.dart';
import '../../sync/sync.dart';
import '../../sync/open_sync_screen.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/background_upload_tile.dart';
import '../widgets/photo_wifi_only_tile.dart';
import '../widgets/sign_out_dialogs.dart';
import 'queue_debug_view.dart';

/// Vista de configuración.
class SettingsView extends StatelessWidget {
  const SettingsView({
    super.key,
    this.onSignOut,
  });

  final VoidCallback? onSignOut;

  /// Navega a la vista de configuración con el provider correcto.
  static void navigateTo(BuildContext context, {VoidCallback? onSignOut}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => SettingsViewModel(
            authRepository: sl.authRepository,
            catalogRepository: sl.catalogRepository,
            queueRepository: sl.queueRepository,
            syncEngine: sl.syncEngine,
            syncRequester: sl.syncRequester,
            requestSignOut: sl.requestSignOut,
          ),
          child: SettingsView(onSignOut: onSignOut),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<SettingsViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Configuración'),
      ),
      body: viewModel.isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: viewModel.refresh,
              child: ListView(
                padding: const EdgeInsets.all(GustaguaSpacing.md),
                children: [
                  // Sección de usuario
                  _buildUserSection(context, theme, viewModel),
                  const SizedBox(height: GustaguaSpacing.lg),

                  // Sección de sincronización
                  _buildSyncSection(context, theme, viewModel),
                  const SizedBox(height: GustaguaSpacing.lg),

                  // Sección de cola
                  _buildQueueSection(context, theme, viewModel),
                  const SizedBox(height: GustaguaSpacing.lg),

                  // Sección de catálogos
                  _buildCatalogsSection(context, theme, viewModel),
                  const SizedBox(height: GustaguaSpacing.xl),

                  // Botón de cerrar sesión
                  _buildSignOutButton(context, theme, viewModel),
                ],
              ),
            ),
    );
  }

  Widget _buildUserSection(
    BuildContext context,
    ThemeData theme,
    SettingsViewModel viewModel,
  ) {
    final user = viewModel.user;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        child: Row(
          children: [
            CircleAvatar(
              radius: 30,
              backgroundColor: GustaguaColors.primaryCyan.withValues(alpha: 0.2),
              child: Text(
                user?.nombreCompleto.substring(0, 1).toUpperCase() ?? '?',
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: GustaguaColors.primaryCyan,
                ),
              ),
            ),
            const SizedBox(width: GustaguaSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user?.nombreCompleto ?? 'Usuario',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    user?.email ?? '',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  if (user != null) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      children: user.roles.map((r) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            r.nombre,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncSection(
    BuildContext context,
    ThemeData theme,
    SettingsViewModel viewModel,
  ) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(GustaguaSpacing.md),
            child: Row(
              children: [
                Icon(Icons.sync, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  'Sincronización',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // «Subir fotos solo con Wi-Fi» (SYNC-33): solo afecta a las fotos.
          PhotoWifiOnlyTile(
            preference: sl.photoUploadPreference,
            progress: sl.syncProgress,
            onChanged: sl.notifyPhotoPreferenceChanged,
          ),
          // «Subir en segundo plano» (mobile#90): el servicio con notificación
          // es solo de Android.
          if (defaultTargetPlatform == TargetPlatform.android) ...[
            const Divider(height: 1),
            BackgroundUploadTile(
              preference: sl.backgroundUploadPreference,
              fallbacks: sl.backgroundUploadFallbacks,
            ),
          ],
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.cloud_sync),
            title: const Text('Sincronizar todo'),
            subtitle: const Text('Catálogos y cola de envío'),
            trailing: viewModel.isSyncing
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: viewModel.isSyncing ? null : viewModel.syncAll,
          ),
          ListTile(
            leading: const Icon(Icons.download),
            title: const Text('Actualizar catálogos'),
            subtitle: const Text('Descargar datos nuevos'),
            trailing: const Icon(Icons.chevron_right),
            onTap: viewModel.isSyncing ? null : viewModel.syncCatalogs,
          ),
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('Forzar resincronización'),
            subtitle: const Text('Volver a bajar todo y reemplazar los catálogos'),
            trailing: const Icon(Icons.chevron_right),
            onTap: viewModel.isSyncing
                ? null
                : () => _forceResync(context, viewModel),
          ),
        ],
      ),
    );
  }

  /// Fuerza la resincronización y dice cómo salió. Sin red no se pierde nada:
  /// el aviso lo aclara y dice qué hacer.
  Future<void> _forceResync(
    BuildContext context,
    SettingsViewModel viewModel,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    await viewModel.forceResync();
    final error = viewModel.syncError;
    viewModel.clearSyncError();
    messenger.showSnackBar(
      SnackBar(content: Text(error ?? 'Catálogos actualizados.')),
    );
  }

  Widget _buildQueueSection(
    BuildContext context,
    ThemeData theme,
    SettingsViewModel viewModel,
  ) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(GustaguaSpacing.md),
            child: Row(
              children: [
                Icon(Icons.cloud_upload, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  'Cola de Envío',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // La pantalla «Sincronización»: lo pendiente por reporte, visita o
          // producto, con «Reintentar», «Exportar» y «Descartar».
          Padding(
            padding: const EdgeInsets.all(GustaguaSpacing.md),
            child: SyncEntry(
              controller: safeSyncStatus(),
              onOpen: () => openSyncScreen(context),
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: CircleAvatar(
              radius: 16,
              backgroundColor: Colors.orange.withValues(alpha: 0.2),
              child: Text(
                '${viewModel.pendingReports}',
                style: const TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
            title: const Text('Pendientes'),
            subtitle: const Text('Esperando conexión'),
          ),
          if (viewModel.failedReports > 0)
            ListTile(
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: Colors.red.withValues(alpha: 0.2),
                child: Text(
                  '${viewModel.failedReports}',
                  style: const TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ),
              title: const Text('Fallidos'),
              subtitle: const Text('Requieren atención'),
              trailing: TextButton(
                onPressed: viewModel.processQueue,
                child: const Text('Reintentar'),
              ),
            ),
          if (viewModel.pendingReports > 0)
            Padding(
              padding: const EdgeInsets.all(GustaguaSpacing.md),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: viewModel.isSyncing ? null : viewModel.processQueue,
                  icon: const Icon(Icons.upload),
                  label: const Text('Procesar cola'),
                ),
              ),
            ),
          // Botón para vista de debug
          ListTile(
            leading: const Icon(Icons.bug_report),
            title: const Text('Vista de debug'),
            subtitle: const Text('Ver detalles de la cola'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const QueueDebugView()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogsSection(
    BuildContext context,
    ThemeData theme,
    SettingsViewModel viewModel,
  ) {
    final dateFormat = DateFormat('dd/MM HH:mm');

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(GustaguaSpacing.md),
            child: Row(
              children: [
                Icon(Icons.storage, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  'Catálogos Locales',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ...viewModel.catalogDates.entries.map((entry) {
            final lastSync = entry.value;
            final label = _getCatalogLabel(entry.key);

            return ListTile(
              dense: true,
              title: Text(label),
              trailing: Text(
                lastSync != null ? dateFormat.format(lastSync) : 'Sin sincronizar',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: lastSync == null
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildSignOutButton(
    BuildContext context,
    ThemeData theme,
    SettingsViewModel viewModel,
  ) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: viewModel.isSigningOut
            ? null
            : () => _confirmSignOut(context, viewModel),
        icon: const Icon(Icons.logout),
        label: const Text('Cerrar Sesión'),
        style: OutlinedButton.styleFrom(
          foregroundColor: theme.colorScheme.error,
          side: BorderSide(color: theme.colorScheme.error),
        ),
      ),
    );
  }

  String _getCatalogLabel(String key) {
    return switch (key) {
      'piscinas' => 'Piscinas',
      'propiedades' => 'Propiedades',
      'tareas' => 'Tareas',
      'items' => 'Productos',
      _ => key,
    };
  }

  Future<void> _confirmSignOut(
    BuildContext context,
    SettingsViewModel viewModel,
  ) async {
    final signedOut = await runSignOutFlow(
      context,
      check: viewModel.checkSignOut,
      signOut: viewModel.signOut,
      onSeePending: () => openSyncScreen(context),
    );
    if (!signedOut) return;
    if (context.mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    onSignOut?.call();
  }
}
