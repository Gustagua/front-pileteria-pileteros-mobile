// QA de la frecuencia programada por tarea en «Tareas realizadas»
// (front-pileteria-pileteros-mobile#54, PR #126). Sin diseño versionado: se
// contrasta contra la HU gpg-mobile («Tareas realizadas: agrupadas en
// «Atrasadas», «Programadas para hoy» y «Opcionales», con próxima fecha,
// frecuencia y descripción»), contra docs/frecuencia-de-tareas.md y contra las
// convenciones de accesibilidad (contraste, toque, solapes, texto 200 %).
//
// Con la variable QA_CAPTURAS=<carpeta> guarda además capturas PNG de cada
// estado (fuera del repo: `.dart_tool/` está ignorado).

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/reports/viewmodels/task_schedule_presenter.dart';
import 'package:gpg/presentation/features/reports/viewmodels/report_form_viewmodel.dart';
import 'package:gpg/presentation/features/reports/views/widgets/task_schedule_line.dart';
import 'package:gpg/presentation/features/reports/views/widgets/tareas_card.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:mocktail/mocktail.dart';

class _FakeViewModel extends Mock implements ReportFormViewModel {}

final _ts = DateTime(2026, 12, 21);

Tarea _tarea(int id, String nombre, {String? descripcion}) => Tarea(
  id: id,
  nombre: nombre,
  descripcion: descripcion,
  orden: 0,
  requiereFoto: false,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

/// Una diaria hecha ayer vence hoy: figura como «Hoy». (Una que nunca se hizo
/// figura como atrasada, «Nunca realizada»: #129.)
DateTime _ayer() => DateTime.now().subtract(const Duration(days: 1));

TareaPiscina _tp(
  int id, {
  TipoFrecuencia? tipo,
  List<int>? dias,
  int intervalo = 1,
  int? diaDelMes,
  DateTime? ultima,
}) => TareaPiscina(
  tareaId: id,
  piscinaId: 7,
  obligatorio: false,
  tipoFrecuencia: tipo,
  diasSemana: dias,
  intervalo: intervalo,
  diaDelMes: diaDelMes,
  ultimaEjecucion: ultima,
);

_FakeViewModel _vm({
  List<TareaPiscina> atrasadas = const [],
  List<TareaPiscina> hoy = const [],
  List<TareaPiscina> opcionales = const [],
  List<TareaPiscina> completadasHoy = const [],
  Map<int, Tarea> catalogo = const {},
}) {
  final vm = _FakeViewModel();
  when(() => vm.tareasAtrasadas).thenReturn(atrasadas);
  when(() => vm.tareasHoy).thenReturn(hoy);
  when(() => vm.tareasOpcionales).thenReturn(opcionales);
  when(() => vm.tareasCompletadasHoy).thenReturn(completadasHoy);
  when(() => vm.schedulePresenter).thenReturn(const TaskSchedulePresenter());
  when(
    () => vm.getTareaById(any()),
  ).thenAnswer((i) => catalogo[i.positionalArguments.first as int]);
  when(() => vm.isTareaCompletada(any())).thenReturn(false);
  when(() => vm.toggleTarea(any())).thenReturn(null);
  return vm;
}

final _capturaKey = GlobalKey();

Future<void> _bombear(
  WidgetTester tester,
  ReportFormViewModel vm, {
  double textScale = 1,
  Size size = const Size(360, 780),
  bool oscuro = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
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
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [TareasCard(viewModel: vm)],
          ),
        ),
      ),
    ),
  );
}

Future<void> _cargarFuentes() async {
  final raiz = Platform.environment['FLUTTER_ROOT'] ?? '/sdks/flutter';
  final fuentes = {
    'Roboto': 'Roboto-Regular.ttf',
    'MaterialIcons': 'MaterialIcons-Regular.otf',
  };
  for (final e in fuentes.entries) {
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

double _luminancia(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contraste(Color a, Color b) {
  final la = _luminancia(a);
  final lb = _luminancia(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Un escenario completo: una tarea de cada grupo, con frecuencias distintas.
_FakeViewModel _escenarioCompleto() {
  final hace5 = DateTime.now().subtract(const Duration(days: 5));
  final hecha = _tp(
    3,
    tipo: TipoFrecuencia.semanal,
    dias: [1, 3, 5],
    ultima: DateTime.now(),
  );
  return _vm(
    atrasadas: [
      _tp(1, tipo: TipoFrecuencia.cadaXDias, intervalo: 2, ultima: hace5),
    ],
    hoy: [_tp(2, tipo: TipoFrecuencia.diaria, ultima: _ayer())],
    opcionales: [hecha, _tp(4)],
    completadasHoy: [hecha],
    catalogo: {
      1: _tarea(1, 'Barrefondo', descripcion: 'Pasar el barrefondo'),
      2: _tarea(2, 'Skimmers'),
      3: _tarea(3, 'Retrolavado'),
      4: _tarea(4, 'Limpiar borde'),
    },
  );
}

/// (grupo, oscuro) cuyo contraste de la línea queda bajo 4,5:1 (ninguno).
final _contrasteBajo = <(String, bool)>{};

void main() {
  setUpAll(_cargarFuentes);

  group('criterios de la HU (agrupación, frecuencia y descripción)', () {
    testWidgets(
      'los tres grupos llevan sus títulos literales y cada tarea su frecuencia',
      (tester) async {
        await _bombear(tester, _escenarioCompleto());

        expect(find.text('Tareas realizadas'), findsOneWidget);
        expect(find.text('Atrasadas'), findsOneWidget);
        expect(find.text('Programadas para hoy'), findsOneWidget);
        expect(find.text('Opcionales'), findsOneWidget);
        expect(find.text('Atrasada 3 días · Cada 2 días'), findsOneWidget);
        expect(find.text('Hoy · Diaria'), findsOneWidget);
        expect(
          find.text('✓ Realizada hoy · Semanal (Lun-Mié-Vie)'),
          findsOneWidget,
        );
        await _capturar(tester, 'tareas_360_claro');
      },
    );

    testWidgets('la descripción sigue accesible junto a la frecuencia', (
      tester,
    ) async {
      await _bombear(tester, _escenarioCompleto());
      await tester.tap(find.byTooltip('Ver descripcion'));
      await tester.pumpAndSettle();
      expect(find.text('Pasar el barrefondo'), findsOneWidget);
      await tester.tap(find.text('Cerrar'));
      await tester.pumpAndSettle();
      expect(find.text('Pasar el barrefondo'), findsNothing);
    });

    testWidgets('tocar la línea de frecuencia tilda la tarea', (tester) async {
      final vm = _escenarioCompleto();
      await _bombear(tester, vm);
      await tester.tap(find.text('Hoy · Diaria'));
      await tester.pump();
      verify(() => vm.toggleTarea('2')).called(1);
    });

    testWidgets('tarea sin nombre en el catálogo conserva su frecuencia', (
      tester,
    ) async {
      final vm = _vm(
        hoy: [_tp(99, tipo: TipoFrecuencia.diaria, ultima: _ayer())],
      );
      await _bombear(tester, vm);
      expect(find.text('Tarea #99'), findsOneWidget);
      expect(find.text('Hoy · Diaria'), findsOneWidget);
    });
  });

  group('datos límite de la frecuencia', () {
    testWidgets('60 tareas con frecuencia: todas visibles y sin desborde', (
      tester,
    ) async {
      final vm = _vm(
        opcionales: [
          for (var i = 1; i <= 60; i++)
            _tp(
              i,
              tipo: TipoFrecuencia.cadaXMeses,
              intervalo: i,
              diaDelMes: 31,
            ),
        ],
        catalogo: {for (var i = 1; i <= 60; i++) i: _tarea(i, 'Tarea $i')},
      );
      await _bombear(tester, vm, size: const Size(360, 40000));
      expect(find.byType(TaskScheduleLine), findsNWidgets(60));
      expect(find.textContaining('Cada mes (día 31)'), findsOneWidget);
      expect(find.textContaining('Cada 60 meses (día 31)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'intervalos 1, 0 y negativo no muestran «1 días» ni números raros',
      (tester) async {
        final vm = _vm(
          hoy: [
            _tp(1, tipo: TipoFrecuencia.cadaXDias),
            _tp(2, tipo: TipoFrecuencia.cadaXDias, intervalo: 0),
            _tp(3, tipo: TipoFrecuencia.cadaXDias, intervalo: -4),
          ],
          catalogo: {for (var i = 1; i <= 3; i++) i: _tarea(i, 'T$i')},
        );
        await _bombear(tester, vm);
        expect(find.textContaining('1 días'), findsNothing);
        expect(find.textContaining('0 días'), findsNothing);
        expect(find.textContaining('-4'), findsNothing);
        expect(find.textContaining('· Cada día'), findsNWidgets(3));
      },
    );

    test(
      'QA #54: días de la semana repetidos no se repiten en el texto',
      () {
        final texto = const TaskSchedulePresenter().describeFrequency(
          _tp(1, tipo: TipoFrecuencia.semanal, dias: [1, 1, 3]),
        );
        expect(texto, 'Semanal (Lun-Mié)');
      },
      skip:
          'QA #54: describeFrequency no deduplica días: [1,1,3] da «Semanal (Lun-Lun-Mié)»',
    );

    test('semanal sin días y mensual sin día: solo el tipo', () {
      const s = TaskSchedulePresenter();
      expect(
        s.describeFrequency(_tp(1, tipo: TipoFrecuencia.semanal)),
        'Semanal',
      );
      expect(
        s.describeFrequency(_tp(1, tipo: TipoFrecuencia.semanal, dias: [])),
        'Semanal',
      );
      expect(
        s.describeFrequency(_tp(1, tipo: TipoFrecuencia.mensual)),
        'Mensual',
      );
    });

    test('el texto del widget ignora partes vacías', () {
      const linea = TaskScheduleLine(
        schedulingInfo: '',
        frequencyInfo: 'Diaria',
      );
      expect(linea.text, 'Diaria');
      const sola = TaskScheduleLine(schedulingInfo: '', frequencyInfo: '');
      expect(sola.text, isNull);
    });
  });

  group('tamaños y texto grande (sin DOM: cajas de widgets)', () {
    const titulo =
        'Limpieza profunda del filtro de arena y revisión de la bomba';
    for (final ancho in [320.0, 360.0, 411.0]) {
      for (final escala in [1.0, 1.5, 2.0]) {
        // QA #54: a 320 px con texto al 200 % los títulos de la card y de
        // cada grupo (Row sin Expanded, código previo al PR) desbordan.
        final falla = ancho == 320.0 && escala == 2.0;
        testWidgets(
          '${falla ? 'QA #54: ' : ''}sin desborde ni solape entre título y línea (ancho $ancho, texto ${(escala * 100).round()} %)',
          (tester) async {
            final vm = _vm(
              atrasadas: [
                _tp(
                  1,
                  tipo: TipoFrecuencia.cadaXSemanas,
                  intervalo: 2,
                  dias: [0, 1, 2, 3, 4, 5, 6],
                  ultima: DateTime.now().subtract(const Duration(days: 40)),
                ),
              ],
              catalogo: {1: _tarea(1, titulo, descripcion: 'x')},
            );
            await _bombear(
              tester,
              vm,
              textScale: escala,
              size: Size(ancho, 900),
            );

            final excepcion = tester.takeException();
            expect(
              excepcion,
              isNull,
              reason: excepcion is FlutterError
                  ? excepcion.toStringDeep()
                  : '$excepcion',
            );
            final t = tester.getRect(find.text(titulo));
            final linea = tester.getRect(find.byType(TaskScheduleLine));
            expect(
              t.bottom,
              lessThanOrEqualTo(linea.top + 0.5),
              reason: 'título $t pisa la línea $linea',
            );
            expect(linea.right, lessThanOrEqualTo(ancho));
            expect(linea.left, greaterThanOrEqualTo(0));
          },
          skip:
              falla, // QA #54: a 320 px y texto al 200 % desbordan los Row de los títulos de la card y de los grupos
        );
      }
    }

    testWidgets('capturas: 360 oscuro y 411 claro', (tester) async {
      await _bombear(tester, _escenarioCompleto(), oscuro: true);
      await _capturar(tester, 'tareas_360_oscuro');
      expect(tester.takeException(), isNull);
      await _bombear(tester, _escenarioCompleto(), size: const Size(411, 900));
      await _capturar(tester, 'tareas_411_claro');
    });
  });

  group('accesibilidad', () {
    for (final oscuro in [false, true]) {
      for (final titulo in [
        'Atrasadas',
        'Programadas para hoy',
        'Opcionales',
      ]) {
        // Los encabezados de grupo usan el color del estado (código previo al
        // PR). Se mide el texto contra la tarjeta.
        final falla =
            !oscuro &&
            (titulo == 'Atrasadas' || titulo == 'Programadas para hoy');
        testWidgets(
          '${falla ? 'QA #54: ' : ''}contraste del encabezado «$titulo», tema ${oscuro ? 'oscuro' : 'claro'}: al menos 4,5:1',
          (tester) async {
            await _bombear(tester, _escenarioCompleto(), oscuro: oscuro);
            final texto = tester.widget<Text>(find.text(titulo));
            final tarjeta = Theme.of(
              tester.element(find.byType(TareasCard)),
            ).colorScheme.surfaceContainerLow;
            final ratio = _contraste(texto.style!.color!, tarjeta);
            expect(
              ratio,
              greaterThanOrEqualTo(4.5),
              reason: '${texto.style!.color} sobre $tarjeta = $ratio',
            );
          },
          skip:
              falla, // QA #54: encabezados de grupo en tema claro: «Atrasadas» 3,3:1 y «Programadas para hoy» 2,5:1 (código previo al PR)
        );
      }
    }

    testWidgets(
      'el lector de pantalla lee nombre, estado y frecuencia juntos',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _bombear(tester, _escenarioCompleto());
        final nodo = tester.getSemantics(find.text('Skimmers'));
        expect(nodo.label, contains('Skimmers'));
        expect(nodo.label, contains('Hoy · Diaria'));
        handle.dispose();
      },
    );

    testWidgets('la fila tilda con una altura de toque de al menos 48', (
      tester,
    ) async {
      await _bombear(tester, _escenarioCompleto());
      final fila = tester.getSize(
        find.ancestor(
          of: find.text('Skimmers'),
          matching: find.byType(CheckboxListTile),
        ),
      );
      expect(fila.height, greaterThanOrEqualTo(48));
    });

    testWidgets(
      'QA #54: el botón de descripción mide al menos 44 × 44 (40 × 40, preexistente)',
      (tester) async {
        await _bombear(tester, _escenarioCompleto());
        final b = tester.getSize(find.byTooltip('Ver descripcion'));
        expect(math.min(b.width, b.height), greaterThanOrEqualTo(44));
      },
      skip:
          true, // QA #54: el botón «Ver descripcion» mide 40 × 40, bajo el mínimo de toque (código previo al PR)
    );

    for (final oscuro in [false, true]) {
      final tema = oscuro ? 'oscuro' : 'claro';
      for (final grupo in ['atrasada', 'completada hoy', 'neutra']) {
        final falla = _contrasteBajo.contains((grupo, oscuro));
        testWidgets(
          '${falla ? 'QA #54: ' : ''}contraste de la línea de frecuencia, $grupo, tema $tema: al menos 4,5:1',
          (tester) async {
            final _FakeViewModel vm;
            switch (grupo) {
              case 'atrasada':
                vm = _vm(
                  atrasadas: [
                    _tp(
                      1,
                      tipo: TipoFrecuencia.diaria,
                      ultima: DateTime.now().subtract(const Duration(days: 4)),
                    ),
                  ],
                  catalogo: {1: _tarea(1, 'T')},
                );
              case 'completada hoy':
                final tp = _tp(
                  1,
                  tipo: TipoFrecuencia.diaria,
                  ultima: DateTime.now(),
                );
                vm = _vm(
                  opcionales: [tp],
                  completadasHoy: [tp],
                  catalogo: {1: _tarea(1, 'T')},
                );
              default:
                vm = _vm(
                  hoy: [_tp(1, tipo: TipoFrecuencia.diaria, ultima: _ayer())],
                  catalogo: {1: _tarea(1, 'T')},
                );
            }
            await _bombear(tester, vm, oscuro: oscuro);

            final texto = tester.widget<Text>(
              find.descendant(
                of: find.byType(TaskScheduleLine),
                matching: find.byType(Text),
              ),
            );
            final tarjeta = Theme.of(
              tester.element(find.byType(TareasCard)),
            ).colorScheme.surfaceContainerLow;
            final cont = tester.widget<Container>(
              find
                  .ancestor(
                    of: find.byType(CheckboxListTile),
                    matching: find.byType(Container),
                  )
                  .first,
            );
            final deco = cont.decoration as BoxDecoration?;
            final fondo = deco?.color == null
                ? tarjeta
                : Color.alphaBlend(deco!.color!, tarjeta);
            final color = texto.style!.color!;
            final ratio = _contraste(color, fondo);
            expect(
              ratio,
              greaterThanOrEqualTo(4.5),
              reason: 'texto $color sobre $fondo = $ratio ($grupo, $tema)',
            );
          },
          skip:
              falla, // QA #54: la línea de frecuencia (TaskScheduleLine) queda bajo 4,5:1 de contraste
        );
      }
    }
  });
}
