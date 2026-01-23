import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../core/service_locator.dart';

/// Vista de detalle de un reporte existente (solo lectura).
/// 
/// Similar a ReportCheckView del legacy, muestra:
/// - Información del reporte (fecha, piletero, hotel, pileta)
/// - Mediciones (pH, cloro, sal, producción)
/// - Checklist de tareas realizadas
/// - Estado de la piscina
/// - Productos usados
/// - Imágenes
/// - Observaciones
class ReportDetailView extends StatefulWidget {
  const ReportDetailView({
    super.key,
    required this.reporte,
  });

  final Reporte reporte;

  @override
  State<ReportDetailView> createState() => _ReportDetailViewState();
}

class _ReportDetailViewState extends State<ReportDetailView> {
  bool _isLoading = true;
  String? _hotelNombre;
  String? _piscinaNombre;
  String? _pileteroNombre;

  @override
  void initState() {
    super.initState();
    _loadRelatedData();
  }

  Future<void> _loadRelatedData() async {
    try {
      final catalogRepo = sl.catalogRepository;
      
      // Cargar piscina
      final piscinasResult = await catalogRepo.getPiscinas();
      piscinasResult.when(
        success: (piscinas) {
          final piscina = piscinas.where((p) => p.id == widget.reporte.piscinaId).firstOrNull;
          _piscinaNombre = piscina?.nombre ?? 'Piscina #${widget.reporte.piscinaId}';
          
          if (piscina != null) {
            // Cargar cuenta (hotel)
            catalogRepo.getCuentas().then((cuentasResult) {
              cuentasResult.when(
                success: (cuentas) {
                  final cuenta = cuentas.where((c) => c.id == piscina.cuentaId).firstOrNull;
                  if (mounted) {
                    setState(() {
                      _hotelNombre = cuenta?.nombre ?? 'Hotel desconocido';
                    });
                  }
                },
                failure: (_) {
                  if (mounted) {
                    setState(() => _hotelNombre = 'Hotel desconocido');
                  }
                },
              );
            });
          }
        },
        failure: (_) {
          _piscinaNombre = 'Piscina #${widget.reporte.piscinaId}';
        },
      );

      // TODO: Cargar piletero cuando tengamos el endpoint
      _pileteroNombre = 'Piletero';

      if (mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reporte = widget.reporte;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isLoading 
            ? 'Cargando...' 
            : '${_hotelNombre ?? 'Hotel'} - ${_piscinaNombre ?? 'Piscina'}'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Encabezado con fecha y piletero
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Fecha: ${_formatFecha(reporte.realizadoEn)}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              'Hora: ${_formatHora(reporte.realizadoEn)}',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'Piletero:',
                              style: theme.textTheme.bodySmall,
                            ),
                            Text(
                              _pileteroNombre ?? '-',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Datos químicos/mediciones
                Text('Mediciones', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        _buildMedicionRow(
                          context,
                          'pH',
                          reporte.reactivoPh?.toStringAsFixed(1) ?? '-',
                          Icons.science_outlined,
                        ),
                        const Divider(),
                        _buildMedicionRow(
                          context,
                          'Cloro',
                          '${reporte.reactivoCloro?.toStringAsFixed(1) ?? '-'} ppm',
                          Icons.water_drop_outlined,
                        ),
                        if (reporte.salPpm != null) ...[
                          const Divider(),
                          _buildMedicionRow(
                            context,
                            'Sal',
                            '${reporte.salPpm ?? '-'} ppm',
                            Icons.grain_outlined,
                          ),
                        ],
                        if (reporte.porcentajeProduccion != null) ...[
                          const Divider(),
                          _buildMedicionRow(
                            context,
                            'Producción',
                            '${reporte.porcentajeProduccion ?? '-'}%',
                            Icons.speed_outlined,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Estado del reporte
                Text('Estado del reporte', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        _buildEstadoChip(context, reporte.estado),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Observaciones
                if (reporte.observaciones?.isNotEmpty ?? false) ...[
                  Text('Observaciones', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        reporte.observaciones!,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // TODO: Agregar imágenes cuando estén disponibles
                // TODO: Agregar productos usados cuando estén disponibles
                // TODO: Agregar tareas cuando estén disponibles

                // Info de revisión
                _buildRevisionInfo(context, reporte),
                
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _buildMedicionRow(
    BuildContext context,
    String label,
    String value,
    IconData icon,
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Text(label, style: theme.textTheme.bodyMedium),
          const Spacer(),
          Text(
            value,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEstadoChip(BuildContext context, EstadoReporte estado) {
    final theme = Theme.of(context);
    
    Color color;
    String label;
    IconData icon;
    
    switch (estado) {
      case EstadoReporte.borrador:
        color = Colors.grey;
        label = 'Borrador';
        icon = Icons.edit_outlined;
      case EstadoReporte.enviado:
        color = Colors.blue;
        label = 'Enviado';
        icon = Icons.send_outlined;
      case EstadoReporte.observado:
        color = Colors.orange;
        label = 'Observado';
        icon = Icons.visibility_outlined;
      case EstadoReporte.aprobado:
        color = Colors.green;
        label = 'Aprobado';
        icon = Icons.check_circle_outline;
    }
    
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRevisionInfo(BuildContext context, Reporte reporte) {
    final theme = Theme.of(context);
    final revisado = reporte.revisorId != null;

    if (!revisado) {
      return Card(
        color: theme.colorScheme.surfaceContainerLow,
        child: const Padding(
          padding: EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 18),
              SizedBox(width: 8),
              Text('Aún no revisado'),
            ],
          ),
        ),
      );
    }

    return Card(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            const Icon(Icons.verified, color: Colors.blue),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Revisado${reporte.revisadoEn != null ? ' el ${_formatFecha(reporte.revisadoEn!)}' : ''}',
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatFecha(DateTime fecha) {
    return '${fecha.day.toString().padLeft(2, '0')}/${fecha.month.toString().padLeft(2, '0')}/${fecha.year}';
  }

  String _formatHora(DateTime fecha) {
    return '${fecha.hour.toString().padLeft(2, '0')}:${fecha.minute.toString().padLeft(2, '0')}';
  }
}
