# Hoja de ruta

## Fase 0 — Fundaciones

*Estado: **completada** (v0.1.0).*

| # | Tarea |
| --- | --- |
| 0.1 | Repo Git + `.gitignore` estándar (Flutter/Dart) |
| 0.2 | Proyecto Flutter + estructura de carpetas (feature-first) |
| 0.3 | Esqueleto de navegación con pantallas placeholder (inicio, escanear, artículos, historial, comercios) |
| 0.4 | CI básica: `flutter analyze` + `flutter test` en GitHub Actions |
| 0.5 | Validar el mínimo soportado (objetivo: API 24) en emulador/dispositivo real |

**Criterio de salida:** la app corre en un dispositivo/emulador y navega entre pantallas vacías; CI en verde.

## Fase 1 — MVP 100% local (R1, R2, R3, R5, R6, R7, R8, R9, R10, R11, R12, R13, R17)

*Estado: **completada** (v0.1.5).*

| # | Tarea | Cubre |
| --- | --- | --- |
| 1.1 | Esquema local (drift): artículo, producto, comercio, precio, usuario + índices y vista `resumen_articulo` | modelo de datos |
| 1.2 | Script `tools/seed`: dump de Open Food Facts / Open Products Facts → pack JSON filtrado por Argentina (EAN-13, nombre, marca, contenido neto) | R10 |
| 1.3 | Import del pack semilla en el primer inicio (en segundo plano, origen `semilla`) | R10 |
| 1.4 | Escáner con cámara + campo manual de código | R6 |
| 1.5 | Alta/edición de producto: con/sin EAN, marca, unidad, contenido neto, artículo sugerido | R1, R7, R11 |
| 1.6 | Administración de artículos: alta, renombre, asignar producto ↔ artículo | R11 |
| 1.7 | Alta de comercio en el momento desde el registro de precio | R9 |
| 1.8 | Registro de precio con fecha de toma (hoy por defecto, editable) | R8, R1 |
| 1.9 | Precio por unidad de medida + comparador con jerarquía: producto por EAN primero, artículo después (orden por $/unidad, mínimo resaltado) | R11, R13 |
| 1.10 | Historial por producto y por comercio, con variación % | R8 |
| 1.11 | Mínimo, promedio y máximo por artículo (30 días por defecto / histórico, filtro por comercio) | R12 |
| 1.12 | Búsqueda y listado por producto y por artículo | R1 |
| 1.13 | Backup/export JSON + CSV, e importación | R3, R5 |
| 1.14 | Etiqueta de aportante en el primer inicio (guardada en el dispositivo, viaja con cada dato) | R17 |
| 1.15 | Primer APK de pruebas publicado en GitHub Releases | R2, AD-006 |

**Criterio de salida:** con modo avión: escanear un EAN del catálogo semilla → registrar su precio
en un comercio nuevo → abrir el comparador del artículo y ver el precio por unidad con mínimo y
promedio; el backup restaura en otra instalación.

## Fase 2 — Colaborativo (R4, R5, R10, R14, R15, R18)

*Estado: **cerrada y validada** — implementada, probada en el dispositivo del dueño con sync real
verificada en servidor, releases v0.2.0/v0.2.1/v0.2.2 publicados y mergeada a `main`. Correctivos de
campo aplicados en caliente: migraciones 0002-0004 y backfill v4. El juicio dual previo a Fase 3
confirmó 2 críticos del pull (C1 paginación con timestamps iguales, C2 colisión de EAN local vs
servidor) que pasaron a Fase 3 con prioridad máxima — ver Log L20 del ODD — y quedaron corregidos
en `fase-3` (d04dea1: pull keyset por (actualizado_en, id) + convergencia de ids de semilla).*

| # | Tarea | Cubre |
| --- | --- | --- |
| 2.1 | Proyecto Supabase + esquema espejo (incluida `valoracion`) + RLS + auth anónimo | AD-002, AD-003 |
| 2.2 | Outbox local + push/pull incremental por `actualizado_en` | arquitectura |
| 2.3 | Dedup por código de barras (RPC/trigger en Postgres) | R4 |
| 2.4 | Ping mínimo keep-alive al iniciar (con conectividad); cron de GitHub Actions como complemento opcional | R14, R5, AD-010 |
| 2.5 | Indicador de estado de sync + sync manual (pull-to-refresh) | UX |
| 2.6 | Carga inicial del catálogo semilla en Supabase (por lotes) | R10 |
| 2.7 | Enriquecimiento: EAN desconocido con red → precarga desde la API abierta, confirmada por el usuario | R10 |
| 2.8 | Aviso de sync al iniciar: solo WiFi + (cambios locales pendientes o >7 días), con confirmación del usuario | R15, AD-010 |
| 2.9 | Mantenimiento de datos vía Supabase Studio (procedimiento); web admin del dueño cuando el panel quede corto | R18, AD-013 |

**Criterio de salida:** dos instalaciones se ven los datos mutuamente; el mismo EAN de dos usuarios
converge en un solo producto; sin conexión todo sigue funcionando; un EAN desconocido se precarga
desde la fuente abierta. El aviso de sync respeta las condiciones de R15 y la app nunca
sincroniza sin confirmación. El dueño mantiene los datos (asignar artículos, corregir duplicados)
vía Supabase Studio (R18).

## Fase 3 — Valor agregado (post-MVP)

*Estado: **en curso** — arrancada con los críticos C1/C2 (corregidos en d04dea1) y la cuenta
multi-dispositivo 3.7 (magic link por email + convergencia de identidad, implementada en d84bf53/b7abaa7
con migración 0005). La validación de campo corrigió la vinculación de cuenta en v0.3.3: el flujo
PKCE por defecto de supabase-dart exige un storage que la app no provee y `signInWithOtp` rompía
con AssertionError antes de tocar la red; ahora usa flujo implícito (código de 6 dígitos in-app,
sin deep links). En v0.3.4 el pull se vuelve auto-reparante: los padres ausentes de un precio o
valoración (y el artículo de un producto) se traen por id desde el servidor antes de insertar —
un servidor que aterriza filas a mitad de sesión ya no rompe la FK (L15 del ODD). El resto de
las tareas (3.1-3.6, 3.8 y el backlog de mejoras #1-#8) se prioriza con datos de uso reales. La
vinculación de cuenta por email queda POSTERGADA por decisión del dueño (2026-10-30): el grupo de
confianza continúa con identidades anónimas; el código T3/T4 queda listo para activar cuando se
configure SMTP propio.*

| # | Tarea | Cubre |
| --- | --- | --- |
| 3.1 | Comparación de comercios lado a lado en la pantalla del artículo | R8, R12 |
| 3.2 | Inflación por artículo (variación % mensual) | R12 |
| 3.3 | Listas de compras | — |
| 3.4 | Alertas de subas | — |
| 3.5 | Coincidencia difusa para sugerir artículos (productos sin EAN) | R11 |
| 3.6 | Aviso de nueva versión dentro de la app | AD-006 |
| 3.7 | Cuenta opcional multi-dispositivo con enlace mágico (diferida de la etapa de pruebas) | R17, AD-003 |
| 3.8 | Web de administración del dueño (si Studio quedó corto) | R18, AD-013 |

**Criterio de salida:** se define al priorizar la fase con datos de uso reales.

## Fase 4 — Público e infraestructura propia (condicional, R16)

*Se ejecuta **solo si** el proyecto tiene aceptación real y se decide liberarlo al público. Estado: condicional.*

| # | Tarea | Cubre |
| --- | --- | --- |
| 4.1 | Decidir infraestructura propia: VPS/servidor del dueño; Supabase self-hosted (Docker) o Postgres + PostgREST | R16, AD-011 |
| 4.2 | Migración de datos: `pg_dump`/`restore` + verificación; cambio de URL del backend (config) | R16 |
| 4.3 | Anti-abuso para público: rate limiting, revisión de RLS, política de moderación | AD-011, decisión abierta |
| 4.4 | Operación: backups automáticos, monitoreo, actualizaciones de seguridad | AD-011 |
| 4.5 | Distribución pública: APK + aviso de actualización, o Play Store (decisión abierta) | AD-006 |
| 4.6 | Política de privacidad y atribuciones visibles (ODbL, Open Food Facts) | AD-008 |

**Criterio de salida:** la app pública funciona contra infraestructura propia con los mismos datos
migrados; backups y monitoreo activos.

## Backlog de mejoras de producto (propuestas, pendientes de priorizar)

*Propuestas del 2026-10-28 (más #9-#10 del 2026-10-30 y #11-#14 del 2026-11-06), pendientes de priorizar. Fuera de este
backlog quedan los 2 críticos del pull confirmados por el juicio (C1/C2, Log L20 del ODD), ya
corregidos y validados en campo (v0.3.4, L17 fase-3).*

***Orden acordado (2026-10-30, el dueño delega la priorización):**
1. #8 búsqueda ≥3 caracteres — **HECHA (v0.3.5)**;
2. #9 escáner como pantalla por defecto + #4 texto del escáner — **HECHA (v0.3.5)**;
3. #7 producto sin EAN con código interno `S-<TOK>-<NNNN>` — **HECHA (v0.3.5)**;
4. #10 packs/combos — evaluación del padre (2026-10-30): el problema real es la corrección del
   precio normalizado cuando el precio se carga por un pack. Recomendación en dos pasos:
   **(a) liviano y correcto** — calculadora de pack en el formulario (pack de 10 × 500 g →
   completa `contenido_neto = 5000`), sin migraciones; **(b) completo después** — campo
   `unidades_por_pack` en producto (migración local v5 + servidor 0006) para registrar la
   presentación explícitamente. El artículo ya agrupa presentaciones de un mismo producto;
5. #1 clasificación en lote + sugerencia de artículo desde OFF — **HECHA (v0.3.9)**;
6. #5 verificar EAN al abrir el formulario — **HECHA (v0.3.10)**;
7. #3 «Completar desde OFF» — **HECHA (v0.3.11)**;
8. #2 catálogo vivo (gran parte ya cubierta por el fix C1: la instalación nueva baja el
catálogo completo; resta achicar la semilla offline);
9. #6 foto del producto.
10. **Modo conectado permanente** (C1 sync silenciosa — requiere relajar R15/AD-010 — y/o C2
consulta remota en vivo): evaluar cerca de la Fase 4 público; la base ya está (v0.3.10).
Después: tareas Fase 3 (3.1-3.6, 3.8).*

***Orden de las nuevas propuestas #11-#14 (2026-11-06, el dueño delega la priorización):**
1. **#11 cámara con pausa tras lectura** — fricción del flujo diario (batería + lecturas falsas
de un segundo código) con un cambio contenido en el escáner — **HECHA (v0.3.12)** (la cámara
se pausa al leer y reanuda con «Escanear de nuevo»; el flujo manual no cambia);
2. **#12 comercio preseleccionado** — misma fricción diaria al registrar precios; hoy solo se
preselecciona cuando existe exactamente un comercio — **HECHA (v0.3.13)** (preselección del
comercio del último precio registrado; sin precios rige la regla del comercio único);
3. **#13 error con la base Open Food** — defecto: primero diagnóstico (reproducir y delimitar
el eslabón: semilla, precarga de EAN o «Completar desde OFF»); si el diagnóstico muestra datos
mal cargados, pasa al primer lugar — **HECHA (v0.3.14 + v0.3.15)**: el síntoma reportado
(fallos silenciosos de OFF en vivo) arreglado en v0.3.14 (resultado honesto por causa +
«Reintentar» + gate tolerante a excepciones de detección) y las trampas de parsers confirmadas
por el diagnóstico corregidas en v0.3.15 (multipacks → modelo pack, cl→mL, semilla sin
descartes). Pendiente operativa aparte: regenerar el pack semilla con los parsers nuevos +
recarga de Supabase, con validación previa;
4. **#14 datos históricos más compactos** — requiere un análisis/diseño de presentación antes
de implementar — **HECHA (v0.3.16, diseño B elegido por el dueño)**: fechas cortas en todas
las pantallas, filas densas de 1 línea con detalle a un tap, encabezado de tendencia (mín/
prom/máx + Δ% + sparkline de las últimas ~10 tomas) y ficha con último precio por comercio
con el mínimo destacado;
Detrás siguen los pendientes del orden anterior: #2 catálogo vivo (restante), #6 foto del
producto, modo conectado permanente y las tareas de Fase 3 (3.1-3.6, 3.8).

**Plan jerarquía + categorías (aprobado por el dueño, 2026-11-08):** Fase A categorías canónicas
**HECHA (v0.3.17)** — diccionario curado (guisantes/chícharos→arvejas) en los 3 puntos de entrada
+ pass retroactivo local + sugerencias mejoradas; Fase B jerarquía categoría+tipo+subtipo
(v0.3.18, specs finos pendientes del OK del dueño): 2 columnas nuevas, nombre encadenado de los
3 campos con dedup y override manual, estadísticas por categoría / categoría+tipo / completa.*

| # | Fricción | Mejora propuesta |
| --- | --- | --- |
| 1 | Clasificación manual: los productos semilla nacen sin artículo y asignarlos es tarea individual. OFF ya trae categorías que hoy se descartan | Enriquecimiento sugiere artículo (mapeo categoría OFF → artículos propios); pantalla de clasificación en lote — **HECHA en v0.3.9** (pantalla «Sin clasificar (N)» con sugerencias por tokens y lote) |
| 2 | Semilla congelada: la instalación nueva recibe el pack de v0.1.1 por APK y nunca se actualiza | Con nube activa: instalación nueva = seed mínimo offline + pull del catálogo real del servidor (la semilla queda como plan B sin conexión) |
| 3 | Enriquecimiento solo al crear: productos viejos o mal cargados nunca se completan desde OFF | Botón “Completar desde OFF” en la ficha de producto (para productos con EAN y datos flojos) — **HECHA en v0.3.11** (completa solo campos vacíos; nunca guarda solo) |
| 4 | Mensaje desactualizado del escáner: dice “crealo desde la sección Artículos (Fase 1.5)” pero el escáner ya abre el formulario con precarga | Corregir el texto (trivial) — **HECHA en v0.3.5** |
| 5 | EAN duplicado se descubre tarde: el aviso llega recién al guardar | Verificar el EAN al abrir el formulario y ofrecer “ir al producto existente” — **HECHA en v0.3.10** (lookup local al abrir + re-chequeo con debounce al tipear; aviso con «Ir al producto existente» / «Cargar de todos modos») |
| 6 | OFF trae más datos útiles que se descartan (imagen del producto, nutrición) | Fase 3+: foto del producto en la ficha |
| 7 | Artículos sin código de barras (verdulería de barrio): hoy no entran al sistema los productos a granel | Alta de producto sin EAN con código interno secuencial asignado por la app; buscable por ese código o descripción (propuesta del dueño, 2026-10-30) — **HECHA en v0.3.5 con diseño v2 `S-<TOK>-<NNNN>` sin colisiones** |
| 8 | Búsqueda solo por escaneo de EAN: no hay búsqueda manual de producto | Búsqueda combinada por número de EAN o descripción, que arranca a partir de 3 caracteres (propuesta del dueño, 2026-10-30) — **HECHA en v0.3.5** |
| 9 | El uso principal es escanear para consultar/agregar, pero la app abre en Inicio | Que el escáner sea la pantalla por defecto al abrir la app (propuesta del dueño, 2026-10-30) — **HECHA en v0.3.5** |
| 10 | Packs y combos: galletitas sueltas o pack x3/x5; yerba o fideos en pack x10 — el precio publicado es por pack y el precio normalizado sale mal si no se carga el contenido TOTAL del pack. Casos extra del debate (2026-10-30): packs SIN código propio (escanear el unitario y querer registrar el precio del pack) y papel higiénico (packs de 2/4/6/12 con rollos de distinta longitud → normalizar en METROS) | **DISEÑO CERRADO (2026-10-30):** `pack` (unidades por pack, default 1) como atributo del producto; precio normalizado = precio ÷ (pack × contenido_neto); identificación por EAN propio de cada presentación; packs ocasionales y oferta temporal fuera del modelo (decisión del dueño); papel higiénico/metros queda como extensión de unidades independiente — **HECHA en v0.3.8** (migración v5 local + SQL 0006 servidor aplicado y verificado) |
| 11 | El escáner queda leyendo: tras reconocer un código la cámara sigue activa y, con un pequeño movimiento de la mano, lee otro código que esté a la vista; además gasta batería mientras sigue apuntando (propuesta del dueño, 2026-11-06) | Al reconocer un código, desactivar automáticamente el cuadro de la cámara (pausar preview y detección); el escaneo se reactiva solo al pulsar el botón «Escanear». Al abrir la app el escaneo sigue activo por defecto (pantalla inicial desde v0.3.5) |
| 12 | El negocio suele ser siempre el mismo, pero el registro de precio pide elegir el comercio cada vez: hoy solo queda preseleccionado cuando existe exactamente uno (propuesta del dueño, 2026-11-06) | Recordar el último comercio usado y preseleccionarlo en el próximo registro; cambiarlo sigue siendo fácil con un toque desde el selector. Que «siempre el mismo» sea el default sin volverlo rígido |
| 13 | «Error en el cableado con la base Open Food» (propuesta textual del dueño, 2026-11-06): falta delimitar dónde falla la integración — import del pack semilla, precarga de EAN desconocido con red o «Completar desde OFF» | Diagnóstico primero: reproducir el error y aislar el eslabón culpable; luego corrección puntual. Pendiente: que el dueño pase el mensaje/síntoma exacto y dónde lo vio |
| 14 | La ficha del producto muestra poco de un vistazo: al encontrarlo no se ven más datos ni más comercios de forma compacta («datos históricos más compactos… mostrar más datos y más contactos», propuesta del dueño, 2026-11-06) | Análisis/diseño primero: qué presentar al encontrar el producto (más historial, más comercios con su precio actual, variación %, precio por unidad) y en qué formato compacto; validar la propuesta con el dueño y después implementar — **HECHA en v0.3.16 (diseño B)** |
| 15 | Optimizar el espacio de pantalla: «Buscar producto» y «Escanear de nuevo» ocupan cada uno su propia línea; ídem los 3 botones de producto (Registrar precio / Editar datos / Comparar precios) tras encontrar el producto (propuesta del dueño, 2026-11-28) | Dos filas compactas en el escáner: fila 1 «Buscar producto» + «Escanear de nuevo»; fila 2 los 3 botones de producto en una misma línea — **HECHA en v0.3.18** (escaner_screen.dart, test en escaner_pausa_test.dart) |
| 16 | Supabase sin SMTP propio: las plantillas de email por defecto no incluyen el código de 6 dígitos que la app espera para vincular la cuenta (bloqueante documentado desde v0.3.5); el enlace del correo tampoco sirve por sí solo (redirige a `localhost`) | Segunda vía de vinculación sin tocar Supabase (v0.3.18): el enlace del correo trae la sesión completa (access_token + refresh_token, flujo implícito), así que el diálogo de cuenta acepta PEGAR el enlace y restaura la sesión en el cliente; el código de 6 dígitos sigue funcionando si algún día hay SMTP propio — **HECHA en v0.3.18** (cuenta.dart, cliente_supabase.dart, dialogo_cuenta.dart) |

## Riesgos

| # | Riesgo | Mitigación |
| --- | --- | --- |
| 1 | Pausa del backend gratuito (Supabase, ~7 días sin uso) | Ping mínimo desde la app al iniciar (R14); cron como complemento; reactivación manual sin costo. Los datos viven en el teléfono (R3 nunca comprometida) |
| 2 | Productos duplicados entre usuarios (mismo producto, nombre distinto) | Dedup por EAN en Fase 2; coincidencia difusa en Fase 3 |
| 3 | Escáner con cámaras de baja calidad | ML Kit on-device es robusto; ingreso manual siempre disponible (R6) |
| 4 | Dependencia de paquetes de terceros de Flutter | Elegir paquetes muy adoptados; capa de datos aislada para poder reemplazarlos |
| 5 | Cobertura argentina parcial de Open Food Facts (no está todo el mercado) | Alta manual + colaborativa, enriquecimiento progresivo por API y datos.gob.ar (Precios Claros) como fuente complementaria |
| 6 | Productos sin contenido neto o sin artículo no comparables | Alta guiada que pide unidad y contenido; asignación de artículo sugerida por categoría/nombre |
| 7 | Liberación al público: abuso de escrituras anónimas y moderación | Rate limiting + RLS revisada; etapa planificada como condicional en Fase 4 (AD-011) |
| 8 | Atribución por etiqueta sin seguridad (alguien puede firmar como otro) | Aceptado en etapa de pruebas (grupo de confianza); la cuenta opcional de Fase 3 lo resuelve si hiciera falta |
