// QA del paso a `TaskSchedule` de gustagua_core
// (front-pileteria-pileteros-mobile#75, PR #145). Sin diseño versionado: se
// contrasta contra HU-M-09 («Tareas realizadas: agrupadas en «Atrasadas»,
// «Programadas para hoy» y «Opcionales», con próxima fecha, frecuencia y
// descripción») y docs/frecuencia-de-tareas.md.
//
// A diferencia de los tests de la card con listas armadas a mano, acá los
// grupos salen del cargador real del formulario (`ReportFormCatalogLoader`).
//
// Con la variable QA_CAPTURAS=<carpeta> guarda además capturas PNG (fuera del
// repo: `.dart_tool/` está ignorado).

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/presentation/features/reports/viewmodels/report_form_catalog_loader.dart';
import 'package:gpg/presentation/features/reports/viewmodels/report_form_viewmodel.dart';
import 'package:gpg/presentation/features/reports/viewmodels/task_schedule_presenter.dart';
import 'package:gpg/presentation/features/reports/views/widgets/tareas_card.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCatalogRepository extends Mock implements CatalogRepository {}

class _FakeViewModel extends Mock implements ReportFormViewModel {}

final _ts = DateTime(2026, 12, 21);

/// Mediodía de Argentina de hace [dias] días: los días se cuentan en esa zona,
/// no en la de la máquina (mobile#147).
DateTime _hace(int dias) {
  final hoy = argentinaDay(DateTime.now());
  return DateTime.utc(hoy.year, hoy.month, hoy.day - dias, 15);
}

/// Día de la semana (0 = domingo) de mañana: nunca es hoy.
int _diaDeManana() => (argentinaDay(DateTime.now()).weekday + 1) % 7;

TareaPiscina _tp(
  int id, {
  TipoFrecuencia? tipo,
  int intervalo = 1,
  List<int>? dias,
  DateTime? ultima,
  bool activo = true,
}) => TareaPiscina(
  tareaId: id,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: tipo,
  intervalo: intervalo,
  diasSemana: dias,
  ultimaEjecucion: ultima,
  activo: activo,
);

const _nombres = {
  1: 'Barrefondo',
  2: 'Skimmers',
  3: 'Retrolavado del filtro de arena y revisión de la bomba',
  4: 'Cepillado de paredes',
  5: 'Control de cloro',
  6: 'Lavado de canaletas',
  7: 'Revisión anual',
  8: 'Limpiar borde',
};

List<TareaPiscina> _tareas() => [
  _tp(1, tipo: TipoFrecuencia.cadaXDias, intervalo: 2, ultima: _hace(5)),
  _tp(2, tipo: TipoFrecuencia.semanal),
  // Vence hoy aunque hoy no sea un día elegido.
  _tp(
    3,
    tipo: TipoFrecuencia.semanal,
    dias: [_diaDeManana()],
    ultima: _hace(7),
  ),
  _tp(4, tipo: TipoFrecuencia.diaria, ultima: _hace(0)),
  _tp(5, tipo: TipoFrecuencia.cadaXDias, intervalo: 3, ultima: _hace(2)),
  _tp(6, tipo: TipoFrecuencia.cadaXDias, intervalo: 5, ultima: _hace(2)),
  _tp(7, tipo: TipoFrecuencia.cadaXMeses, intervalo: 12, ultima: _hace(2)),
  _tp(8),
];

Future<_FakeViewModel> _viewModel() async {
  final repo = _MockCatalogRepository();
  final piscina = Piscina(
    id: 7,
    cuentaId: 'c1',
    nombre: 'Piscina principal',
    activo: true,
    createdAt: _ts,
    updatedAt: _ts,
  );
  final catalogo = [
    for (final e in _nombres.entries)
      Tarea(
        id: e.key,
        nombre: e.value,
        descripcion: e.key == 1 ? 'Pasar el barrefondo por todo el piso' : null,
        orden: e.key,
        requiereFoto: false,
        activo: true,
        createdAt: _ts,
        updatedAt: _ts,
      ),
  ];
  when(
    () => repo.getPiscinaById('7'),
  ).thenAnswer((_) async => Result.success(piscina));
  when(() => repo.getCuentaById('c1')).thenAnswer(
    (_) async => Result.success(
      Cuenta(
        id: 'c1',
        tipo: TipoCuenta.empresa,
        nombre: 'Hotel Sol',
        activo: true,
        createdAt: _ts,
        updatedAt: _ts,
      ),
    ),
  );
  when(
    () => repo.getMedicionesByPiscina('7'),
  ).thenAnswer((_) async => const Result.success(<MedicionTipo>[]));
  when(
    () => repo.getPropiedadesByPiscina('7'),
  ).thenAnswer((_) async => const Result.success(<PropiedadPiscina>[]));
  when(
    () => repo.getPropiedadMediciones(),
  ).thenAnswer((_) async => const Result.success(<PropiedadMedicion>[]));
  when(
    () => repo.getTareasByPiscina('7'),
  ).thenAnswer((_) async => Result.success(_tareas()));
  when(
    () => repo.getTareas(),
  ).thenAnswer((_) async => Result.success(catalogo));
  when(
    () => repo.getItems(),
  ).thenAnswer((_) async => const Result.success(<Item>[]));
  when(
    () => repo.getMarcas(),
  ).thenAnswer((_) async => const Result.success(<Marca>[]));
  when(
    () => repo.getUnidades(),
  ).thenAnswer((_) async => const Result.success(<UnidadMedida>[]));

  const presenter = TaskSchedulePresenter();
  final catalogos = await ReportFormCatalogLoader(
    catalogRepository: repo,
    schedulePresenter: presenter,
  ).load(piscinaId: '7', cuentaId: 'c1');
  final grupos = catalogos.tareasAgrupadas;

  final vm = _FakeViewModel();
  when(
    () => vm.tareasAtrasadas,
  ).thenReturn(grupos[TaskClassification.overdue]!);
  when(() => vm.tareasHoy).thenReturn(grupos[TaskClassification.today]!);
  when(
    () => vm.tareasCompletadasHoy,
  ).thenReturn(grupos[TaskClassification.completedToday]!);
  // Mismo armado que `ReportFormViewModel.tareasOpcionales`.
  when(() => vm.tareasOpcionales).thenReturn([
    ...grupos[TaskClassification.completedToday]!,
    ...grupos[TaskClassification.upcoming]!,
    ...grupos[TaskClassification.optional]!,
  ]);
  when(() => vm.schedulePresenter).thenReturn(presenter);
  when(
    () => vm.getTareaById(any()),
  ).thenAnswer((i) => catalogos.tareasLookup[i.positionalArguments.first]);
  when(() => vm.isTareaCompletada(any())).thenReturn(false);
  when(() => vm.toggleTarea(any())).thenReturn(null);
  return vm;
}

final _capturaKey = GlobalKey();

Future<void> _bombear(
  WidgetTester tester,
  ReportFormViewModel vm, {
  Size size = const Size(360, 900),
  double textScale = 1,
  bool oscuro = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: GustaguaTheme.light,
      darkTheme: GustaguaTheme.dark,
      themeMode: oscuro ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: _capturaKey,
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: TareasCard(viewModel: vm),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _cargarFuentes() async {
  final raiz = Platform.environment['FLUTTER_ROOT'] ?? '/sdks/flutter';
  for (final e in {
    'Roboto': 'Roboto-Regular.ttf',
    'MaterialIcons': 'MaterialIcons-Regular.otf',
  }.entries) {
    final archivo = File('$raiz/bin/cache/artifacts/material_fonts/${e.value}');
    if (!archivo.existsSync()) continue;
    final loader = FontLoader(e.key)
      ..addFont(Future.value(ByteData.view(archivo.readAsBytesSync().buffer)));
    await loader.load();
  }
}

Future<void> _capturar(WidgetTester tester, String nombre) async {
  final carpeta = Platform.environment['QA_CAPTURAS'];
  if (carpeta == null) return;
  await tester.runAsync(() async {
    final boundary =
        _capturaKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(carpeta).createSync(recursive: true);
    File('$carpeta/$nombre.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

double _y(WidgetTester tester, String texto) =>
    tester.getTopLeft(find.text(texto)).dy;

void main() {
  setUpAll(_cargarFuentes);

  testWidgets('HU-M-09: cada tarea cae en su grupo, con su fecha y frecuencia '
      'calculadas por TaskSchedule', (tester) async {
    await _bombear(tester, await _viewModel());

    final manana = [
      'Dom',
      'Lun',
      'Mar',
      'Mié',
      'Jue',
      'Vie',
      'Sáb',
    ][_diaDeManana()];
    final lineas = [
      'Nunca realizada · Semanal',
      'Atrasada 3 días · Cada 2 días',
      'Hoy · Semanal ($manana)',
      '✓ Realizada hoy · Diaria',
      'Mañana · Cada 3 días',
      'En 3 días · Cada 5 días',
      // Más de 7 días: sin fecha, solo la frecuencia.
      'Cada 12 meses',
    ];
    for (final linea in lineas) {
      expect(find.text(linea), findsOneWidget, reason: linea);
    }

    final atrasadas = _y(tester, 'Atrasadas');
    final hoy = _y(tester, 'Programadas para hoy');
    final opcionales = _y(tester, 'Opcionales');
    // La nunca realizada va primera, después la de 3 días de atraso.
    expect(_y(tester, _nombres[2]!), greaterThan(atrasadas));
    expect(_y(tester, _nombres[1]!), greaterThan(_y(tester, _nombres[2]!)));
    expect(_y(tester, _nombres[1]!), lessThan(hoy));
    expect(_y(tester, _nombres[3]!), greaterThan(hoy));
    expect(_y(tester, _nombres[3]!), lessThan(opcionales));
    // La hecha hoy encabeza las opcionales.
    expect(_y(tester, _nombres[4]!), greaterThan(opcionales));
    expect(_y(tester, _nombres[5]!), greaterThan(_y(tester, _nombres[4]!)));
    // La sin frecuencia no lleva línea.
    expect(find.text(_nombres[8]!), findsOneWidget);
    await _capturar(tester, '75_360_claro');
  });

  testWidgets('la descripción se abre y se cierra, y tocar la fila la tilda', (
    tester,
  ) async {
    final vm = await _viewModel();
    await _bombear(tester, vm);

    await tester.tap(find.byTooltip('Ver descripcion'));
    await tester.pumpAndSettle();
    expect(find.text('Pasar el barrefondo por todo el piso'), findsOneWidget);
    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();
    expect(find.text('Pasar el barrefondo por todo el piso'), findsNothing);

    await tester.tap(find.text('Atrasada 3 días · Cada 2 días'));
    verify(() => vm.toggleTarea('1')).called(1);
  });

  testWidgets('toque y etiquetas cumplen las guías', (tester) async {
    final handle = tester.ensureSemantics();
    await _bombear(tester, await _viewModel());

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });

  for (final caso in [
    (ancho: 411.0, escala: 2.0),
    (ancho: 360.0, escala: 1.5),
    (ancho: 320.0, escala: 1.5),
  ]) {
    final ancho = caso.ancho.toInt();
    final porciento = (caso.escala * 100).toInt();
    testWidgets('$ancho px con texto al $porciento % no desborda', (
      tester,
    ) async {
      await _bombear(
        tester,
        await _viewModel(),
        size: Size(caso.ancho, 2200),
        textScale: caso.escala,
      );

      expect(tester.takeException(), isNull);
      expect(find.textContaining('En 3 días'), findsOneWidget);
      await _capturar(tester, '75_${ancho}_$porciento');
    });
  }

  // Preexistente (el PR #145 no tocó las dos filas de título de `TareasCard`):
  // «Tareas realizadas» y «Programadas para hoy» no envuelven.
  for (final ancho in [360.0, 320.0]) {
    testWidgets(
      '${ancho.toInt()} px con texto al 200 % no desborda',
      (tester) async {
        await _bombear(
          tester,
          await _viewModel(),
          size: Size(ancho, 2200),
          textScale: 2,
        );

        expect(tester.takeException(), isNull);
      },
      // QA #75: los títulos de la card desbordan a 360 px o menos con texto
      // al 200 %.
      skip: true,
    );
  }

  // Preexistente: «Programadas para hoy» y «Atrasadas» usan el color de marca
  // como color de letra sobre la superficie de la card.
  testWidgets(
    'los títulos de grupo llegan a 4,5:1 sobre la card (claro)',
    (tester) async {
      await _bombear(tester, await _viewModel());

      final fondo = GustaguaTheme.light.colorScheme.surface;
      for (final titulo in ['Atrasadas', 'Programadas para hoy']) {
        final color = tester.widget<Text>(find.text(titulo)).style!.color!;
        final a = color.computeLuminance();
        final b = fondo.computeLuminance();
        final contraste = a > b
            ? (a + 0.05) / (b + 0.05)
            : (b + 0.05) / (a + 0.05);
        expect(contraste, greaterThanOrEqualTo(4.5), reason: titulo);
      }
    },
    // QA #75: contraste de los títulos de grupo bajo 4,5:1 en tema claro.
    skip: true,
  );

  testWidgets('capturas: 411 claro y 360 oscuro', (tester) async {
    await _bombear(tester, await _viewModel(), size: const Size(411, 900));
    await _capturar(tester, '75_411_claro');
    await _bombear(tester, await _viewModel(), oscuro: true);
    await _capturar(tester, '75_360_oscuro');
    expect(tester.takeException(), isNull);
  });
}
