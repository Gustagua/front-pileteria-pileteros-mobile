# Procedencia de las skills de este repo

Todas son las skills `dart-*` y `flutter-*` que publica el equipo de Flutter en [flutter/agent-plugins](https://github.com/flutter/agent-plugins) (upstream de las `dart-*`: [dart-lang/skills](https://github.com/dart-lang/skills)).

| Skill | Fuente oficial | Commit / versión al instalar | Licencia |
|---|---|---|---|
| `dart-add-unit-test` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-add-unit-test` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-collect-coverage` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-collect-coverage` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-fix-runtime-errors` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-fix-runtime-errors` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-generate-test-mocks` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-generate-test-mocks` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-migrate-to-checks-package` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-migrate-to-checks-package` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-resolve-package-conflicts` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-resolve-package-conflicts` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-run-static-analysis` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-run-static-analysis` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-use-doc-examples` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-use-doc-examples` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-use-path-package` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-use-path-package` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-use-pattern-matching` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-use-pattern-matching` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-use-primary-constructors` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-use-primary-constructors` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `dart-write-documentation` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/dart-write-documentation` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-add-integration-test` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-add-integration-test` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-add-widget-preview` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-add-widget-preview` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-add-widget-test` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-add-widget-test` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-apply-architecture-best-practices` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-apply-architecture-best-practices` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-build-responsive-layout` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-build-responsive-layout` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-fix-layout-issues` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-fix-layout-issues` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-implement-json-serialization` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-implement-json-serialization` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-setup-declarative-routing` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-setup-declarative-routing` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-setup-localization` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-setup-localization` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |
| `flutter-use-http-package` | [flutter/agent-plugins](https://github.com/flutter/agent-plugins) · `skills/flutter-use-http-package` | `e5558ea` (2026-12-17), instalada el 2026-12-18 | BSD-3-Clause (The Flutter Authors) |

## Por qué estas y no otras

- Este repo es un app móvil Flutter (Android/iOS), offline-first: se instalaron las guías de Dart y Flutter de una sola tarea (tests, mocks, análisis estático, arquitectura, layout, localización, routing, JSON).
- **No** se instalaron `dart-use-ffigen`, `dart-setup-ffi-assets` ni `dart-build-cli-app`: el repo no usa FFI ni es una CLI.
- **No** se agregó el `.mcp.json` del repo fuente (`dart-mcp-server`): corre con el binario `dart` del **host** y este repo se desarrolla 100 % en Docker, sin Flutter en el host.

## Cómo refrescarlas

```sh
git clone --depth 1 https://github.com/flutter/agent-plugins /tmp/agent-plugins
for s in $(ls .claude/skills | grep -E '^(dart|flutter)-'); do
  diff -rq /tmp/agent-plugins/skills/$s .claude/skills/$s --exclude=LICENSE
done
# con diffs: rm -rf .claude/skills/<s> && cp -r /tmp/agent-plugins/skills/<s> .claude/skills/<s> && cp /tmp/agent-plugins/LICENSE .claude/skills/<s>/
```
