import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/pools_list_viewmodel.dart';

/// Vista de lista de piscinas de una cuenta.
class PoolsListView extends StatelessWidget {
  const PoolsListView({
    super.key,
    required this.cuentaNombre,
    this.onPiscinaSelected,
  });

  final String cuentaNombre;
  final void Function(Piscina piscina)? onPiscinaSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewModel = context.watch<PoolsListViewModel>();

    return Scaffold(
      appBar: AppBar(
        title: Text(cuentaNombre),
      ),
      body: _buildBody(context, theme, viewModel),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    PoolsListViewModel viewModel,
  ) {
    switch (viewModel.state) {
      case PoolsState.initial:
      case PoolsState.loading:
        return const Center(child: CircularProgressIndicator());

      case PoolsState.error:
        return _buildError(context, theme, viewModel);

      case PoolsState.loaded:
        return _buildList(context, theme, viewModel);
    }
  }

  Widget _buildError(
    BuildContext context,
    ThemeData theme,
    PoolsListViewModel viewModel,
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
    PoolsListViewModel viewModel,
  ) {
    if (viewModel.piscinas.isEmpty) {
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
              'No hay piscinas en esta cuenta',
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
        itemCount: viewModel.piscinas.length,
        itemBuilder: (context, index) {
          final piscina = viewModel.piscinas[index];
          return _buildPiscinaCard(context, theme, piscina);
        },
      ),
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
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (piscina.ubicacion != null)
              Text(
                piscina.ubicacion!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            if (piscina.litros != null)
              Text(
                '${piscina.litros!} L',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => onPiscinaSelected?.call(piscina),
      ),
    );
  }
}
