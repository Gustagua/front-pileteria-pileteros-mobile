import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../../../core/service_locator.dart';
import '../../../../domain/repositories/report_repository.dart';
import '../../../../infra/logging/console_logger.dart';
import '../../../widgets/product_selector.dart';

/// Vista de detalle de un reporte existente (solo lectura).
/// 
/// Muestra toda la información del reporte:
/// - Información general (fecha, piletero, hotel, pileta)
/// - Mediciones (pH, cloro, sal, producción) con colores por estado
/// - Productos usados
/// - Imágenes con carrusel y zoom
/// - Observaciones
/// - Estado de revisión
class ReportDetailView extends StatefulWidget {
  const ReportDetailView({
    super.key,
    required this.reporte,
  });

  /// El reporte a mostrar. Puede tener datos relacionados parciales.
  final Reporte reporte;

  @override
  State<ReportDetailView> createState() => _ReportDetailViewState();
}

class _ReportDetailViewState extends State<ReportDetailView> {
  final _logger = ConsoleLogger(tag: 'ReportDetail');
  bool _isLoading = true;
  String? _error;
  late Reporte _reporte;
  int _selectedImageIndex = 0;
  
  // Catálogos locales para resolver nombres
  Map<int, Item> _itemsMap = {};
  Map<int, Marca> _marcasMap = {};
  Map<int, Tarea> _tareasMap = {};
  Map<int, UnidadMedida> _unidadesMap = {};
  
  // Para añadir productos
  AddProductPermission? _addProductPermission;
  bool _checkingPermission = false;
  bool _addingProduct = false;

  @override
  void initState() {
    super.initState();
    _reporte = widget.reporte;
    _loadCatalogs();
    _loadFullReport();
    // La verificación de permisos se hace después de cargar el reporte completo
  }

  /// Verifica si se puede agregar productos a este reporte.
  Future<void> _checkAddProductPermission() async {
    if (_reporte.id <= 0) {
      return; // Skip para reportes locales
    }
    
    setState(() => _checkingPermission = true);
    
    try {
      final result = await sl.reportRepository.canAddProduct(_reporte.id);
      
      if (mounted) {
        result.when(
          success: (permission) {
            setState(() {
              _addProductPermission = permission;
              _checkingPermission = false;
            });
          },
          failure: (failure) {
            _logger.warn('Permission check failed', ctx: {
              'message': failure.message,
            });
            setState(() => _checkingPermission = false);
          },
        );
      }
    } catch (e) {
      _logger.warn('Error checking add product permission', ctx: {'error': e.toString()});
      if (mounted) {
        setState(() => _checkingPermission = false);
      }
    }
  }

  /// Carga catálogos locales para resolver nombres.
  Future<void> _loadCatalogs() async {
    final catalogRepo = sl.catalogRepository;
    
    // Cargar items/productos
    final itemsResult = await catalogRepo.getItems();
    if (itemsResult.isSuccess) {
      _itemsMap = {for (final i in itemsResult.value) i.id: i};
    }
    
    // Cargar marcas
    final marcasResult = await catalogRepo.getMarcas();
    if (marcasResult.isSuccess) {
      _marcasMap = {for (final m in marcasResult.value) m.id: m};
    }
    
    // Cargar tareas
    final tareasResult = await catalogRepo.getTareas();
    if (tareasResult.isSuccess) {
      _tareasMap = {for (final t in tareasResult.value) t.id: t};
    }

    // Cargar unidades de medida
    final unidadesResult = await catalogRepo.getUnidades();
    if (unidadesResult.isSuccess) {
      _unidadesMap = {for (final u in unidadesResult.value) u.id: u};
    }
    
    if (mounted) setState(() {});
  }

  /// Carga el reporte completo con todos los datos relacionados.
  Future<void> _loadFullReport() async {
    _logger.debug('Loading full report', ctx: {'id': _reporte.id});
    
    try {
      final reportRepo = sl.reportRepository;
      _logger.debug('Calling getReporteById', ctx: {'id': _reporte.id});
      
      final result = await reportRepo.getReporteById(_reporte.id.toString());

      _logger.debug('Result received', ctx: {
        'isSuccess': result.isSuccess,
      });

      if (mounted) {
        result.when(
          success: (fullReport) {
            _logger.debug('Report loaded', ctx: {
              'piscinaNombre': fullReport.piscinaNombre,
              'cuentaNombre': fullReport.cuentaNombre,
              'imagenesCount': fullReport.imagenes?.length ?? 0,
              'itemsCount': fullReport.items?.length ?? 0,
              'tareasCount': fullReport.tareas?.length ?? 0,
            });
            setState(() {
              _reporte = fullReport;
              _isLoading = false;
            });
            // Verificar permisos después de cargar el reporte completo
            _checkAddProductPermission();
          },
          failure: (failure) {
            _logger.warn('Failed to load report', ctx: {
              'message': failure.message,
            });
            setState(() {
              _error = failure.message;
              _isLoading = false;
            });
          },
        );
      }
    } catch (e, st) {
      _logger.error('Exception loading report', exception: e, stackTrace: st);
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Nombres a mostrar (de los datos relacionados o placeholder)
    final hotelNombre = _reporte.cuentaNombre ?? 'Hotel';
    final piscinaNombre = _reporte.piscinaNombre ?? 'Piscina #${_reporte.piscinaId}';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isLoading ? 'Cargando...' : '$hotelNombre - $piscinaNombre',
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.error_outline, size: 64, color: theme.colorScheme.error),
                      const SizedBox(height: 16),
                      Text('Error al cargar el reporte', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(_error!, style: theme.textTheme.bodySmall),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: _loadFullReport,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Reintentar'),
                      ),
                    ],
                  ),
                )
              : _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width > 700;

    if (isWide) {
      // Layout horizontal para tablets
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Imágenes a la izquierda
          Expanded(
            flex: 5,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: _buildImageSection(theme),
            ),
          ),
          // Detalles a la derecha
          Expanded(
            flex: 4,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: _buildDetailsSection(theme),
            ),
          ),
        ],
      );
    }

    // Layout vertical para móvil
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildImageSection(theme),
        const SizedBox(height: 16),
        _buildDetailsSection(theme),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SECCIÓN DE IMÁGENES
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildImageSection(ThemeData theme) {
    final imagenes = _reporte.imagenes ?? [];

    if (imagenes.isEmpty) {
      return Card(
        child: Container(
          height: 200,
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.image_not_supported,
                  size: 48, color: theme.colorScheme.onSurface.withValues(alpha: 0.4)),
              const SizedBox(height: 12),
              Text(
                'Sin imágenes',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Imagen principal con navegación
          Stack(
            children: [
              GestureDetector(
                onTap: () => _showImageZoom(imagenes),
                child: AspectRatio(
                  aspectRatio: 16 / 10,
                  child: CachedNetworkImage(
                    imageUrl: imagenes[_selectedImageIndex].url,
                    fit: BoxFit.cover,
                    placeholder: (_, __) => Container(
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: const Center(child: CircularProgressIndicator()),
                    ),
                    errorWidget: (_, __, ___) => Container(
                      color: theme.colorScheme.surface,
                      child: Icon(Icons.broken_image,
                          size: 48, color: theme.colorScheme.onSurface.withValues(alpha: 0.4)),
                    ),
                  ),
                ),
              ),
              // Indicador de zoom
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(Icons.zoom_in, color: Colors.white, size: 18),
                ),
              ),
              // Contador
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_selectedImageIndex + 1} / ${imagenes.length}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
              // Botones prev/next
              if (imagenes.length > 1) ...[
                Positioned(
                  left: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _buildNavButton(
                      icon: Icons.chevron_left,
                      onTap: _selectedImageIndex > 0
                          ? () => setState(() => _selectedImageIndex--)
                          : null,
                    ),
                  ),
                ),
                Positioned(
                  right: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _buildNavButton(
                      icon: Icons.chevron_right,
                      onTap: _selectedImageIndex < imagenes.length - 1
                          ? () => setState(() => _selectedImageIndex++)
                          : null,
                    ),
                  ),
                ),
              ],
            ],
          ),
          // Thumbnails
          if (imagenes.length > 1)
            Container(
              padding: const EdgeInsets.all(8),
              child: SizedBox(
                height: 50,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: imagenes.length,
                  itemBuilder: (context, index) {
                    final isSelected = index == _selectedImageIndex;
                    return GestureDetector(
                      onTap: () => setState(() => _selectedImageIndex = index),
                      child: Container(
                        width: 50,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isSelected
                                ? theme.colorScheme.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Opacity(
                            opacity: isSelected ? 1.0 : 0.6,
                            child: CachedNetworkImage(
                              imageUrl: imagenes[index].url,
                              fit: BoxFit.cover,
                              placeholder: (_, __) =>
                                  Container(color: theme.colorScheme.surfaceContainerHighest),
                              errorWidget: (_, __, ___) =>
                                  const Icon(Icons.broken_image, size: 16),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNavButton({required IconData icon, VoidCallback? onTap}) {
    final isEnabled = onTap != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: isEnabled ? Colors.black54 : Colors.black26,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: isEnabled ? Colors.white : Colors.white38, size: 24),
        ),
      ),
    );
  }

  void _showImageZoom(List<ReporteImagen> imagenes) {
    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (context) => _ImageZoomDialog(
        imagenes: imagenes,
        initialIndex: _selectedImageIndex,
        onIndexChanged: (index) => setState(() => _selectedImageIndex = index),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SECCIÓN DE DETALLES
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildDetailsSection(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildInfoCard(theme),
        const SizedBox(height: 12),
        _buildEstadoPiscinaCard(theme),
        const SizedBox(height: 12),
        _buildMedicionesCard(theme),
        if (_reporte.tieneTareas) ...[
          const SizedBox(height: 12),
          _buildTareasCard(theme),
        ],
        if (_reporte.observaciones?.isNotEmpty ?? false) ...[
          const SizedBox(height: 12),
          _buildObservacionesCard(theme),
        ],
        // Mostrar productos si hay items O si se pueden agregar
        if (_reporte.tieneItems || (_addProductPermission?.canAdd ?? false)) ...[
          const SizedBox(height: 12),
          _buildProductosCard(theme),
        ],
        const SizedBox(height: 12),
        _buildRevisionCard(theme),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildInfoCard(ThemeData theme) {
    final hotelNombre = _reporte.cuentaNombre ?? 'Hotel desconocido';
    final piscinaNombre = _reporte.piscinaNombre ?? 'Piscina #${_reporte.piscinaId}';
    final pileteroNombre = _reporte.pileteroNombre ?? 'Piletero';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Hotel y piscina
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.hotel, color: theme.colorScheme.primary, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hotelNombre,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        piscinaNombre,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Divider(color: theme.dividerColor),
            const SizedBox(height: 12),

            // Fecha y hora
            _buildInfoRow(theme, Icons.calendar_today, 'Fecha', _formatFullDate(_reporte.realizadoEn)),
            const SizedBox(height: 8),
            _buildInfoRow(theme, Icons.access_time, 'Hora', _formatTime(_reporte.realizadoEn)),
            const SizedBox(height: 8),
            _buildInfoRow(theme, Icons.person, 'Piletero', pileteroNombre),
          ],
        ),
      ),
    );
  }

  Widget _buildMedicionesCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.science, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Mediciones',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Mediciones en fila compacta con colores
            // Usa getters helper del modelo (ph, cloroLibre, salPpm, temperatura, produccionCloro)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_reporte.ph != null)
                  _buildCompactMedicion(
                    theme,
                    'pH',
                    _reporte.ph!.toStringAsFixed(1),
                    _getPhColor(_reporte.ph!),
                  ),
                if (_reporte.cloroLibre != null)
                  _buildCompactMedicion(
                    theme,
                    'Cloro',
                    '${_reporte.cloroLibre!.toStringAsFixed(1)} ppm',
                    _getCloroColor(_reporte.cloroLibre!),
                  ),
                if (_reporte.salPpm != null)
                  _buildCompactMedicion(
                    theme,
                    'Sal',
                    '${_reporte.salPpm!.toInt()} ppm',
                    _getSalColor(_reporte.salPpm!),
                  ),
                if (_reporte.temperatura != null)
                  _buildCompactMedicion(
                    theme,
                    'Temp',
                    '${_reporte.temperatura!.toStringAsFixed(1)} °C',
                    _getTempColor(_reporte.temperatura!),
                  ),
                if (_reporte.produccionCloro != null)
                  _buildCompactMedicion(
                    theme,
                    'Prod.',
                    '${_reporte.produccionCloro}%',
                    theme.colorScheme.secondary,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEstadoPiscinaCard(ThemeData theme) {
    // El estado de piscina ahora viene directamente del campo estado del reporte
    final estadoValor = _reporte.estado.intValue;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.water, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Estado de la piscina',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            EstadoPiscinaChip(estado: estadoValor),
          ],
        ),
      ),
    );
  }

  Widget _buildTareasCard(ThemeData theme) {
    final tareas = _reporte.tareas ?? [];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.checklist, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Tareas realizadas',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${tareas.length}',
                    style: TextStyle(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...tareas.map((tarea) => _buildTareaRow(theme, tarea)),
          ],
        ),
      ),
    );
  }

  Widget _buildTareaRow(ThemeData theme, ReporteTarea tarea) {
    // Resolver nombre de la tarea desde el catálogo local
    final tareaInfo = _tareasMap[tarea.tareaId];
    final nombre = tareaInfo?.nombre ?? 'Tarea #${tarea.tareaId}';
    final descripcion = tareaInfo?.descripcion;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.5))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.check_circle,
            color: Colors.green,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nombre,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
                if (descripcion != null)
                  Text(
                    descripcion,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactMedicion(ThemeData theme, String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildObservacionesCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notes, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Observaciones',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Text(_reporte.observaciones!, style: theme.textTheme.bodyMedium),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProductosCard(ThemeData theme) {
    final items = _reporte.items ?? [];
    final canAdd = _addProductPermission?.canAdd ?? false;
    final hoursLeft = _addProductPermission?.hoursRemaining;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.inventory_2, color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Productos utilizados',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                // Botón para agregar producto (si tiene permiso)
                if (canAdd && !_checkingPermission)
                  TextButton.icon(
                    onPressed: _addingProduct ? null : _showAddProductDialog,
                    icon: _addingProduct
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add, size: 18),
                    label: const Text('Agregar'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                if (_checkingPermission)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            // Info de tiempo restante
            if (canAdd && hoursLeft != null && hoursLeft > 0) ...[
              const SizedBox(height: 4),
              Text(
                'Puedes agregar productos por ${hoursLeft.toStringAsFixed(1)}h más',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (items.isEmpty)
              Text(
                'No se registraron productos',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  fontStyle: FontStyle.italic,
                ),
              )
            else
              ...items.map((item) => _buildProductoRow(theme, item)),
          ],
        ),
      ),
    );
  }

  /// Muestra el diálogo para agregar un producto al reporte.
  Future<void> _showAddProductDialog() async {
    // Obtener listas de productos y marcas
    final productos = _itemsMap.values.toList();
    final marcas = _marcasMap.values.toList();

    if (productos.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No hay productos disponibles')),
        );
      }
      return;
    }

    final selection = await showProductSelector(
      context: context,
      productos: productos,
      marcas: marcas,
      unidades: _unidadesMap.values.toList(),
      title: 'Agregar producto al reporte',
    );

    if (selection == null || !mounted) return;

    setState(() => _addingProduct = true);

    try {
      final result = await sl.reportRepository.addProductToReport(
        AddProductData(
          reporteId: _reporte.id,
          itemId: selection.item.id,
          cantidadUsada: selection.cantidad,
          nombreSnapshot: selection.nombreSnapshot,
          marcaSnapshot: selection.marcaSnapshot,
        ),
      );

      if (mounted) {
        result.when(
          success: (_) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Producto "${selection.item.nombre}" agregado. Se sincronizará pronto.',
                ),
                backgroundColor: Colors.green,
              ),
            );
            // Agregar el item localmente a la UI
            setState(() {
              final newItem = ReporteItem(
                reporteId: _reporte.id,
                itemId: selection.item.id,
                cantidadUsada: selection.cantidad,
                nombreSnapshot: selection.nombreSnapshot,
                marcaSnapshot: selection.marcaSnapshot,
              );
              // Crear nueva lista con el item añadido
              final currentItems = List<ReporteItem>.from(_reporte.items ?? []);
              currentItems.add(newItem);
              _reporte = _reporte.copyWithRelated(items: currentItems);
            });
          },
          failure: (failure) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Error: ${failure.message}'),
                backgroundColor: Colors.red,
              ),
            );
          },
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _addingProduct = false);
      }
    }
  }

  Widget _buildProductoRow(ThemeData theme, ReporteItem item) {
    // Resolver nombres: preferir snapshot, fallback a catálogo local
    final itemInfo = _itemsMap[item.itemId];
    final nombre = item.nombreSnapshot ?? itemInfo?.nombre ?? 'Producto #${item.itemId}';
    final marca = item.marcaSnapshot ?? 
        (itemInfo?.marcaId != null ? _marcasMap[itemInfo!.marcaId]?.nombre : null);
    final unidad = itemInfo?.unidadMedidaId != null
      ? _unidadesMap[itemInfo!.unidadMedidaId!]?.abreviatura
      : null;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.5))),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.science, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nombre,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
                if (marca != null)
                  Text(
                    marca,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
              ],
            ),
          ),
          if (item.cantidadUsada != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${item.cantidadUsada!.toStringAsFixed(item.cantidadUsada! % 1 == 0 ? 0 : 1)}${unidad != null ? ' $unidad' : ''}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRevisionCard(ThemeData theme) {
    final revisado = _reporte.revisorId != null;

    if (!revisado) {
      return Card(
        color: Colors.orange.withValues(alpha: 0.1),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.pending, color: Colors.orange.shade700),
              const SizedBox(width: 12),
              Text(
                'Pendiente de revisión',
                style: TextStyle(
                  color: Colors.orange.shade700,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      color: Colors.green.withValues(alpha: 0.1),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            const Icon(Icons.verified, color: Colors.green),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Revisado${_reporte.revisadoEn != null ? ' el ${_formatFullDate(_reporte.revisadoEn!)}' : ''}',
                style: const TextStyle(
                  color: Colors.green,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(ThemeData theme, IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
        const SizedBox(width: 10),
        Text(
          '$label: ',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ══════════════════════════════════════════════════════════════════════════

  Color _getPhColor(double ph) {
    if (ph >= 7.2 && ph <= 7.6) return Colors.green;
    if (ph >= 7.0 && ph <= 7.8) return Colors.orange;
    return Colors.red;
  }

  Color _getCloroColor(double cloro) {
    if (cloro >= 1.0 && cloro <= 3.0) return Colors.green;
    if (cloro >= 0.5 && cloro <= 4.0) return Colors.orange;
    return Colors.red;
  }

  Color _getSalColor(double sal) {
    if (sal >= 3000 && sal <= 3500) return Colors.green;
    if (sal >= 2800 && sal <= 4000) return Colors.orange;
    return Colors.red;
  }

  Color _getTempColor(double temp) {
    if (temp >= 26 && temp <= 30) return Colors.green;
    if (temp >= 24 && temp <= 32) return Colors.orange;
    return Colors.red;
  }

  String _formatFullDate(DateTime fecha) {
    return '${fecha.day.toString().padLeft(2, '0')}/'
        '${fecha.month.toString().padLeft(2, '0')}/'
        '${fecha.year}';
  }

  String _formatTime(DateTime fecha) {
    return '${fecha.hour.toString().padLeft(2, '0')}:'
        '${fecha.minute.toString().padLeft(2, '0')}';
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// DIALOG DE ZOOM DE IMÁGENES
// ══════════════════════════════════════════════════════════════════════════════

class _ImageZoomDialog extends StatefulWidget {
  const _ImageZoomDialog({
    required this.imagenes,
    required this.initialIndex,
    required this.onIndexChanged,
  });

  final List<ReporteImagen> imagenes;
  final int initialIndex;
  final ValueChanged<int> onIndexChanged;

  @override
  State<_ImageZoomDialog> createState() => _ImageZoomDialogState();
}

class _ImageZoomDialogState extends State<_ImageZoomDialog> {
  late int _currentIndex;
  late PageController _pageController;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // PageView con imágenes
          PageView.builder(
            controller: _pageController,
            itemCount: widget.imagenes.length,
            onPageChanged: (index) {
              setState(() => _currentIndex = index);
              widget.onIndexChanged(index);
            },
            itemBuilder: (context, index) {
              return InteractiveViewer(
                minScale: 0.5,
                maxScale: 4.0,
                child: Center(
                  child: CachedNetworkImage(
                    imageUrl: widget.imagenes[index].url,
                    fit: BoxFit.contain,
                    placeholder: (_, __) => const Center(child: CircularProgressIndicator()),
                    errorWidget: (_, __, ___) => const Icon(Icons.broken_image, size: 64, color: Colors.white54),
                  ),
                ),
              );
            },
          ),

          // Botón cerrar
          Positioned(
            top: 16,
            right: 16,
            child: IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
            ),
          ),

          // Contador
          Positioned(
            top: 16,
            left: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                '${_currentIndex + 1} / ${widget.imagenes.length}',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          ),

          // Navegación
          if (widget.imagenes.length > 1) ...[
            Positioned(
              left: 16,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton(
                  onPressed: _currentIndex > 0
                      ? () => _pageController.previousPage(
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeInOut,
                          )
                      : null,
                  icon: const Icon(Icons.chevron_left, size: 36),
                  color: Colors.white,
                  disabledColor: Colors.white38,
                ),
              ),
            ),
            Positioned(
              right: 16,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton(
                  onPressed: _currentIndex < widget.imagenes.length - 1
                      ? () => _pageController.nextPage(
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeInOut,
                          )
                      : null,
                  icon: const Icon(Icons.chevron_right, size: 36),
                  color: Colors.white,
                  disabledColor: Colors.white38,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
