import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:seguidor_precios/data/local/base_de_datos.dart';
import 'package:seguidor_precios/features/escaner/escaner_screen.dart';
import 'package:seguidor_precios/features/precios/producto_comparacion_screen.dart';
import 'package:seguidor_precios/features/productos/producto_form_screen.dart';

void main() {
  late BaseDeDatos db;

  setUp(() {
    db = BaseDeDatos.memoria();
  });

  tearDown(() async {
    await db.close();
  });

  // En producción el shell (HomeShell) provee el Scaffold con el ancestro
  // Material que TextField necesita; el test replica esa estructura.
  Widget envolver(EscanerScreen pantalla) => MaterialApp(
        home: Scaffold(body: pantalla),
      );

  Future<void> insertarProductoMayonesa() {
    return db.into(db.productos).insert(
          ProductosCompanion.insert(
            id: 'p1',
            codigoBarras: const Value('7790001001001'),
            nombre: 'Mayonesa Marca A',
            unidad: 'g',
            contenidoNeto: const Value(500),
            creadoPor: 'u1',
            creadoEn: '2026-01-01T00:00:00',
            actualizadoEn: '2026-01-01T00:00:00',
          ),
        );
  }

  testWidgets('búsqueda manual: producto existente muestra su nombre', (tester) async {
    await insertarProductoMayonesa();
    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));

    await tester.enterText(find.byType(TextField), '7790001001001');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Mayonesa Marca A'), findsOneWidget);
  });

  testWidgets('búsqueda manual: producto inexistente lo informa', (tester) async {
    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));

    await tester.enterText(find.byType(TextField), '7790001001999');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    expect(find.textContaining('No existe un producto con ese código'), findsOneWidget);
  });

  testWidgets('código vacío no dispara búsqueda', (tester) async {
    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));

    await tester.tap(find.text('Buscar producto'));
    await tester.pump();

    expect(find.textContaining('No existe'), findsNothing);
    expect(find.textContaining('Producto encontrado'), findsNothing);
  });

  testWidgets('si el producto no existe, permite crearlo desde el escáner', (tester) async {
    // El formulario es más alto que el surface: ampliamos para que el
    // botón Guardar sea alcanzable (evita taps fuera de los límites).
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));

    await tester.enterText(find.byType(TextField), '7790001001999');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Crear producto'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(ProductoFormScreen),
        matching: find.text('7790001001999'),
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre del producto *'),
      'Nuevo desde escáner',
    );
    await tester.tap(find.text('Guardar producto'));
    await tester.pumpAndSettle();

    // El formulario se cerró (guardó) y el escáner re-buscó: ahora encuentra.
    expect(find.byType(ProductoFormScreen), findsNothing);
    expect(
      find.textContaining('Producto encontrado: Nuevo desde escáner'),
      findsOneWidget,
    );
  });

  testWidgets('producto existente permite comparar precios entre comercios', (tester) async {
    await db.into(db.productos).insert(ProductosCompanion.insert(
          id: 'p1',
          codigoBarras: const Value('7790001001001'),
          nombre: 'Mayonesa Marca A',
          unidad: 'g',
          contenidoNeto: const Value(500),
          creadoPor: 'u1',
          creadoEn: '2026-01-01T00:00:00',
          actualizadoEn: '2026-01-01T00:00:00',
        ));
    await db.into(db.comercios).insert(ComerciosCompanion.insert(
          id: 'c1',
          nombre: 'Almacén',
          creadoPor: 'u1',
          creadoEn: '2026-01-01T00:00:00',
          actualizadoEn: '2026-01-01T00:00:00',
        ));
    await db.into(db.comercios).insert(ComerciosCompanion.insert(
          id: 'c2',
          nombre: 'Kiosco',
          creadoPor: 'u1',
          creadoEn: '2026-01-01T00:00:00',
          actualizadoEn: '2026-01-01T00:00:00',
        ));
    await db.into(db.precios).insert(PreciosCompanion.insert(
          id: 'pr1',
          productoId: 'p1',
          comercioId: 'c1',
          precio: 1500,
          fechaToma: '2026-01-02',
          cargadoPor: 'u1',
          cargadoEn: '2026-01-02T10:00:00',
        ));
    await db.into(db.precios).insert(PreciosCompanion.insert(
          id: 'pr2',
          productoId: 'p1',
          comercioId: 'c2',
          precio: 1200,
          fechaToma: '2026-01-02',
          cargadoPor: 'u1',
          cargadoEn: '2026-01-02T10:00:00',
        ));

    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));

    await tester.enterText(find.byType(TextField), '7790001001001');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Comparar'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductoComparacionScreen), findsOneWidget);
    expect(find.text(r'$1200.00'), findsOneWidget);
    expect(find.text(r'$1500.00'), findsOneWidget);
    expect(find.text('MÍNIMO'), findsOneWidget);
  });

  testWidgets('S4 v0.1.2: producto con precios muestra el último conocido',
      (tester) async {
    await insertarProductoMayonesa();
    await db.into(db.comercios).insert(ComerciosCompanion.insert(
          id: 'c1',
          nombre: 'Almacén',
          creadoPor: 'u1',
          creadoEn: '2026-01-01T00:00:00',
          actualizadoEn: '2026-01-01T00:00:00',
        ));
    await db.into(db.precios).insert(PreciosCompanion.insert(
          id: 'pr1',
          productoId: 'p1',
          comercioId: 'c1',
          precio: 1500,
          fechaToma: '2026-01-02',
          cargadoPor: 'u1',
          cargadoEn: '2026-01-02T10:00:00',
        ));

    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));
    await tester.enterText(find.byType(TextField), '7790001001001');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    // v0.3.20 (S4): sin leyenda «Último precio: », formato compacto.
    expect(find.textContaining('\$1500.00 · Almacén ·'), findsOneWidget);
  });

  testWidgets('v0.3.20: dos precios, primero el del comercio actual',
      (tester) async {
    await insertarProductoMayonesa();
    await db.into(db.comercios).insert(ComerciosCompanion.insert(
          id: 'c1',
          nombre: 'Almacén',
          creadoPor: 'u1',
          creadoEn: '2026-01-01T00:00:00',
          actualizadoEn: '2026-01-01T00:00:00',
        ));
    await db.into(db.comercios).insert(ComerciosCompanion.insert(
          id: 'c2',
          nombre: 'Kiosco',
          creadoPor: 'u1',
          creadoEn: '2026-01-01T00:00:00',
          actualizadoEn: '2026-01-01T00:00:00',
        ));
    // El precio más reciente global es de Kiosco: define el comercio
    // actual, así que su precio va primero en la línea.
    await db.into(db.precios).insert(PreciosCompanion.insert(
          id: 'pr1',
          productoId: 'p1',
          comercioId: 'c2',
          precio: 1700,
          fechaToma: '2026-01-03',
          cargadoPor: 'u1',
          cargadoEn: '2026-01-03T10:00:00',
        ));
    await db.into(db.precios).insert(PreciosCompanion.insert(
          id: 'pr2',
          productoId: 'p1',
          comercioId: 'c1',
          precio: 1200,
          fechaToma: '2026-01-01',
          cargadoPor: 'u1',
          cargadoEn: '2026-01-01T10:00:00',
        ));
    await db.into(db.precios).insert(PreciosCompanion.insert(
          id: 'pr3',
          productoId: 'p1',
          comercioId: 'c1',
          precio: 1500,
          fechaToma: '2026-01-02',
          cargadoPor: 'u1',
          cargadoEn: '2026-01-02T10:00:00',
        ));

    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));
    await tester.enterText(find.byType(TextField), '7790001001001');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    // Una sola línea, dos precios separados por « · », sin leyenda:
    // primero el comercio actual (Kiosco) y después el otro (Almacén).
    expect(
      find.textContaining(
          '\$1700.00 · Kiosco · 03/01 · \$1500.00 · Almacén · 02/01'),
      findsOneWidget,
    );
  });

  testWidgets('S4 v0.1.2: producto sin precios lo informa', (tester) async {
    await insertarProductoMayonesa();

    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));
    await tester.enterText(find.byType(TextField), '7790001001001');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    expect(find.textContaining('todavía no tiene precios'), findsOneWidget);
  });

  testWidgets('v0.1.4: el último precio muestra la estandarización por unidad',
      (tester) async {
    await insertarProductoMayonesa(); // 500 g
    await db.into(db.comercios).insert(ComerciosCompanion.insert(
          id: 'c1',
          nombre: 'Almacén',
          creadoPor: 'u1',
          creadoEn: '2026-01-01T00:00:00',
          actualizadoEn: '2026-01-01T00:00:00',
        ));
    await db.into(db.precios).insert(PreciosCompanion.insert(
          id: 'pr1',
          productoId: 'p1',
          comercioId: 'c1',
          precio: 1500,
          fechaToma: '2026-01-02',
          cargadoPor: 'u1',
          cargadoEn: '2026-01-02T10:00:00',
        ));

    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));
    await tester.enterText(find.byType(TextField), '7790001001001');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    // 1500 por 500 g → 3000.00 / kg (R11/R12 estandarizado al escanear).
    expect(
      find.textContaining('(3000.00 / kg)'),
      findsOneWidget,
    );
  });

  testWidgets('v0.1.4: Editar datos abre el formulario en modo edición',
      (tester) async {
    await insertarProductoMayonesa();

    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));
    await tester.enterText(find.byType(TextField), '7790001001001');
    await tester.tap(find.text('Buscar producto'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductoFormScreen), findsOneWidget);
    // Precargado con los datos actuales del producto.
    expect(find.text('Mayonesa Marca A'), findsOneWidget);
    // El ListView del formulario es lazy: 'Guardar cambios' queda bajo el
    // pliegue (v0.1.5 agregó la sección Mi valoración) y no existe hasta
    // arrastrar. Scroll hasta construirlo y recién entonces verificarlo.
    final Finder scrollable = find
        .descendant(
            of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('Guardar cambios'), 200,
        scrollable: scrollable);
    await tester.ensureVisible(find.text('Guardar cambios'));
    await tester.pumpAndSettle();
    expect(find.text('Guardar cambios'), findsOneWidget);
  });

  testWidgets(
      'el ingreso manual alterna el teclado entre numérico y alfabético '
      '(propuesta del dueño, v0.3.6)', (tester) async {
    await tester.pumpWidget(envolver(
      EscanerScreen(baseDeDatos: db, mostrarCamara: false),
    ));

    // Por defecto es numérico: es un campo de código de barras.
    TextField campo = tester.widget<TextField>(find.byType(TextField));
    expect(campo.keyboardType, TextInputType.number);

    // El dueño puede pasarlo a alfabético para otra búsqueda.
    await tester.tap(find.byKey(const ValueKey('btn-teclado')));
    await tester.pumpAndSettle();
    campo = tester.widget<TextField>(find.byType(TextField));
    expect(campo.keyboardType, TextInputType.text);
    // El ciclo de foco re-enfoca el campo: el usuario sigue escribiendo
    // sin retocar (y el IME se reconstruye con el teclado nuevo).
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);

    // Y volver a numérico.
    await tester.tap(find.byKey(const ValueKey('btn-teclado')));
    await tester.pump();
    campo = tester.widget<TextField>(find.byType(TextField));
    expect(campo.keyboardType, TextInputType.number);
  });
}
