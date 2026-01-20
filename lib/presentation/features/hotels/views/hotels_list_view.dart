import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/hotels_list_viewmodel.dart';

/// Vista de lista de hoteles/cuentas con sus piscinas.
class HotelsListView extends StatelessWidget {
  const HotelsListView({
    super.key,
    this.onPiscinaSelected,
  });

  /// Callback cuando se selecciona una piscina.
  final void Function(Piscina piscina)? onPiscinaSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<HotelsListViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Seleccionar Piscina'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: GustaguaSpacing.md,
              vertical: GustaguaSpacing.sm,
            ),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Buscar hotel o piscina...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: viewModel.searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: viewModel.clearSearch,
                      )
                    : null,
                filled: true,
                fillColor: theme.colorScheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(GustaguaRadius.md),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: viewModel.search,
            ),
          ),
        ),
      ),
      body: _buildBody(context, theme, viewModel),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    HotelsListViewModel viewModel,
  ) {
    switch (viewModel.state) {
      case HotelsState.initial:
      case HotelsState.loading:
        return const Center(child: CircularProgressIndicator());

      case HotelsState.error:
        return _buildError(context, theme, viewModel);

      case HotelsState.loaded:
        return _buildList(context, theme, viewModel);
    }
  }

  Widget _buildError(
    BuildContext context,
    ThemeData theme,
    HotelsListViewModel viewModel,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GustaguaSpacing.lg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 64,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              viewModel.errorMessage ?? 'Error desconocido',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: GustaguaSpacing.lg),
            AdaptiveButton(
              text: 'Reintentar',
              onPressed: viewModel.refresh,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    ThemeData theme,
    HotelsListViewModel viewModel,
  ) {
    final piscinasByCuenta = viewModel.piscinasByCuenta;

    if (piscinasByCuenta.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.pool_outlined,
              size: 64,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
            const SizedBox(height: GustaguaSpacing.md),
            Text(
              viewModel.searchQuery.isEmpty
                  ? 'No hay piscinas asignadas'
                  : 'No se encontraron resultados',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: viewModel.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.all(GustaguaSpacing.md),
        itemCount: piscinasByCuenta.length,
        itemBuilder: (context, index) {
          final cuentaId = piscinasByCuenta.keys.elementAt(index);
          final piscinas = piscinasByCuenta[cuentaId]!;

          return _buildCuentaSection(context, theme, cuentaId, piscinas);
        },
      ),
    );
  }

  Widget _buildCuentaSection(
    BuildContext context,
    ThemeData theme,
    String cuentaId,
    List<Piscina> piscinas,
  ) {
    // TODO: Obtener nombre de la cuenta desde el catálogo
    final cuentaNombre = 'Hotel $cuentaId';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: GustaguaSpacing.sm),
          child: Row(
            children: [
              Icon(
                Icons.hotel,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                cuentaNombre,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${piscinas.length} piscina(s)',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
        ...piscinas.map((piscina) => _buildPiscinaCard(context, theme, piscina)),
        const SizedBox(height: GustaguaSpacing.md),
      ],
    );
  }

  Widget _buildPiscinaCard(
    BuildContext context,
    ThemeData theme,
    Piscina piscina,
  ) {
    return Card(
      margin: const EdgeInsets.only(bottom: GustaguaSpacing.sm),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: GustaguaColors.primaryCyan.withValues(alpha: 0.2),
          child: Icon(
            Icons.pool,
            color: GustaguaColors.primaryCyan,
          ),
        ),
        title: Text(piscina.nombre),
        subtitle: piscina.ubicacion != null
            ? Text(
                piscina.ubicacion!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )
            : null,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => onPiscinaSelected?.call(piscina),
      ),
    );
  }
}
