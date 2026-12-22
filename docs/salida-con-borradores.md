# Salida del hotel con borradores sin enviar

HU-M-08 (mobile#90, decisión de Cristian del 21/12/2026). Antes, al registrar la salida con borradores sin enviar, la app los borraba sin decir nada.

## Qué hace ahora

Al tocar «Registrar Salida» (o Atrás en la lista de piscinas) con piscinas sin iniciar o borradores, sale el aviso «Salida con pendientes» (`CheckOutBottomSheet`, `lib/presentation/features/pools/views/`; los pasos están en `widgets/check_out_steps.dart`).

| Situación | Qué ofrece |
|---|---|
| Hay borradores sin enviar | «Seguir con los reportes» y «Borrarlos». No hay un «registrar igual» que los borre sin aviso. |
| Solo hay piscinas sin iniciar (sin borradores) | «Sí, registrar salida» y «Volver a las piscinas», como antes. |
| No hay nada pendiente | Va directo al formulario de salida. |

- **«Borrarlos»** pasa a un segundo aviso: «Vas a borrar N borradores sin enviar. Se pierden y no se pueden recuperar.» con «Sí, borrar y registrar salida» y «No, volver». Solo después de confirmar se llega al formulario de hora; los borradores se borran **recién cuando la salida quedó registrada** (`PoolsListViewModel.clearAllDrafts`). Si la salida falla, no se borra nada. Cerrar el aviso sin elegir tampoco borra ni registra.
- **«Seguir con los reportes»** vuelve a la lista de piscinas. Si hay un solo borrador, abre directamente ese reporte. Si hay varios, resalta esas piscinas (borde de color y el texto «Falta terminar este reporte», para que no dependa solo del color) y muestra arriba «Te faltan terminar N reportes». La marca se va sola cuando el borrador se termina o se descarta. No borra nada.
- `CheckOutBottomSheet.show` devuelve `CheckOutResult` (`registered`, `keepWorking`, `cancelled`).

## Casos límite cubiertos con test

Doble toque en «Borrarlos» y en «Confirmar Salida» (se registra una vez), falla a mitad del registro (el botón vuelve a estar disponible y no se borra nada), un segundo toque en «Registrar Salida» o Atrás con el aviso abierto (no abre otro encima), volver al primer aviso y reentrar al de borrado, un borrador y muchos, lista larga y texto al 200 % (el aviso scrollea; ningún botón queda fuera de alcance).

Tests: `test/presentation/features/pools/check_out_flow_test.dart` y `pools_list_exit_test.dart`.
