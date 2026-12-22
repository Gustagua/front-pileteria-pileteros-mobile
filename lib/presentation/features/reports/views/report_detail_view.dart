import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../core/service_locator.dart';
import '../../../../domain/repositories/report_repository.dart';
import '../../../../infra/logging/console_logger.dart';
import '../../../widgets/product_selector.dart';
import '../../sync/open_sync_screen.dart';
import '../widgets/report_detail_items.dart';
import '../widgets/report_detail_sections.dart';
import '../widgets/report_image_gallery.dart';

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

  int _photosRefresh = 0;

  /// Vuelve a pedir las fotos del reporte sin tapar la pantalla: se descartó
  /// (o se sacó de nuevo) una que faltaba enviar. Si falla, queda lo que había.
  Future<void> _refreshPhotos() async {
    final refresh = ++_photosRefresh;
    final result = await sl.reportRepository.getReporteById(
      _reporte.id.toString(),
    );
    if (!mounted || refresh != _photosRefresh) return;
    result.when(
      success: (fresh) => setState(
        () => _reporte = _reporte.copyWithRelated(imagenes: fresh.imagenes),
      ),
      failure: (failure) => _logger.warn(
        'Failed to refresh report photos',
        ctx: {'message': failure.message},
      ),
    );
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
              child: _buildGallery(),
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
        _buildGallery(),
        const SizedBox(height: 16),
        _buildDetailsSection(theme),
      ],
    );
  }

  Widget _buildGallery() => ReportImageGallery(
    imagenes: _reporte.imagenes ?? const [],
    loader: sl.reportPhotoLoader,
    sync: safeSyncStatus(),
    onOpenSync: () => openSyncScreen(context),
    onPhotoRemoved: _refreshPhotos,
  );

  // ══════════════════════════════════════════════════════════════════════════
  // SECCIÓN DE DETALLES
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildDetailsSection(ThemeData theme) {
    final canAdd = _addProductPermission?.canAdd ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReportDetailInfoCard(reporte: _reporte),
        const SizedBox(height: 12),
        ReportDetailEstadoCard(reporte: _reporte),
        const SizedBox(height: 12),
        ReportDetailMedicionesCard(reporte: _reporte),
        if (_reporte.tieneTareas) ...[
          const SizedBox(height: 12),
          ReportDetailTareasCard(reporte: _reporte, tareasMap: _tareasMap),
        ],
        if (_reporte.observaciones?.isNotEmpty ?? false) ...[
          const SizedBox(height: 12),
          ReportDetailObservacionesCard(reporte: _reporte),
        ],
        // Mostrar productos si hay items O si se pueden agregar
        if (_reporte.tieneItems || canAdd) ...[
          const SizedBox(height: 12),
          ReportDetailProductosCard(
            reporte: _reporte,
            itemsMap: _itemsMap,
            marcasMap: _marcasMap,
            unidadesMap: _unidadesMap,
            canAdd: canAdd,
            hoursLeft: _addProductPermission?.hoursRemaining,
            isCheckingPermission: _checkingPermission,
            isAddingProduct: _addingProduct,
            onAddProduct: _showAddProductDialog,
          ),
        ],
        const SizedBox(height: 12),
        ReportDetailRevisionCard(reporte: _reporte),
        const SizedBox(height: 24),
      ],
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
}
