import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:seguidor_precios/data/local/base_de_datos.dart';
import 'package:seguidor_precios/features/productos/producto_form_screen.dart';

/// T3 (v0.3.21, S4): campos tipo/subtipo en el formulario de producto con
/// sugerencias de valores ya usados y dedup de combinación exacta
/// categoria+tipo+subtipo (mismo patrón del aviso EAN duplicado de
/// v0.3.10, S7 intacto: sin datos de OFF no hay tipo/subtipo).
void main() {
  late BaseDeDatos db;

  setUp(() {
    db = BaseDeDatos.memoria();
  });

  tearDown(() async {
    await db.close();
  });

  void superficieGrande(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Widget envolver(ProductoFormScreen pantalla) => MaterialApp(
        key: UniqueKey(),
        home: Scaffold(body: pantalla),
      );

  // El alta sin código asigna uno interno; en pruebas se inyecta el TOK
  // (patrón de producto_form_test.dart) para no leer el archivo real.
  Future<String> tokDePrueba() async => 'QT';

  Future<void> insertarProducto({
    required String id,
    String? codigoBarras,
    required String nombre,
    String? categoria,
    String? tipo,
    String? subtipo,
  }) {
    return db.into(db.productos).insert(
          ProductosCompanion.insert(
            id: id,
            codigoBarras: Value(codigoBarras),
            nombre: nombre,
            categoria: Value(categoria),
            tipo: Value(tipo),
            subtipo: Value(subtipo),
            unidad: 'g',
            contenidoNeto: const Value(500),
            creadoPor: 'u1',
            creadoEn: '2026-01-01T00:00:00',
            actualizadoEn: '2026-01-01T00:00:00',
          ),
        );
  }

  testWidgets(
      'dedup de combinación: misma categoria+tipo+subtipo con EAN distinto '
      'avisa y ofrece ir al producto existente / cargar de todos modos',
      (tester) async {
    superficieGrande(tester);
    await insertarProducto(
      id: 'p1',
      codigoBarras: '7790001001001',
      nombre: 'Mayonesa · light · clásica',
      categoria: 'Mayonesa',
      tipo: 'light',
      subtipo: 'Clásica',
    );

    await tester.pumpWidget(envolver(ProductoFormScreen(baseDeDatos: db)));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const ValueKey('campo-categoria')), 'Mayonesa');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('campo-tipo')), 'light');
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('campo-subtipo')), 'Clásica');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey('aviso-duplicado-combinacion')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('btn-ir-producto-combinacion')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('btn-cargar-combinacion')), findsOneWidget);

    // «Cargar de todos modos» cierra el aviso.
    await tester.tap(find.byKey(const ValueKey('btn-cargar-combinacion')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('aviso-duplicado-combinacion')),
        findsNothing);
  });

  testWidgets(
      'combinación distinta (u otros campos vacíos) no muestra el aviso',
      (tester) async {
    superficieGrande(tester);
    await insertarProducto(
      id: 'p1',
      nombre: 'Mayonesa · light · clásica',
      categoria: 'Mayonesa',
      tipo: 'light',
      subtipo: 'Clásica',
    );

    await tester.pumpWidget(envolver(ProductoFormScreen(baseDeDatos: db)));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const ValueKey('campo-categoria')), 'Mayonesa');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('campo-tipo')), 'light');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('aviso-duplicado-combinacion')),
        findsNothing);
  });

  testWidgets('sugerencias: ofrece los valores ya usados en la BD',
      (tester) async {
    superficieGrande(tester);
    await insertarProducto(
      id: 'p1',
      nombre: 'Yogur light',
      categoria: 'Yogur',
      tipo: 'light',
      subtipo: 'Vainilla',
    );

    await tester.pumpWidget(envolver(ProductoFormScreen(baseDeDatos: db)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('campo-tipo')), 'lig');
    await tester.pumpAndSettle();

    expect(find.text('light'), findsOneWidget);
  });

  testWidgets(
      'guardar con tipo/subtipo persiste los campos y encadena el nombre '
      '(integración con T2)', (tester) async {
    superficieGrande(tester);
    await tester.pumpWidget(envolver(ProductoFormScreen(
      baseDeDatos: db,
      tokInterno: tokDePrueba,
    )));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const ValueKey('campo-categoria')), 'Mayonesa');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('campo-tipo')), 'light');
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('campo-subtipo')), 'Clásica');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Guardar producto'));
    await tester.pumpAndSettle();

    final filas = await db.select(db.productos).get();
    expect(filas, hasLength(1));
    expect(filas.single.categoria, 'Mayonesa');
    expect(filas.single.tipo, 'light');
    expect(filas.single.subtipo, 'Clásica');
    expect(filas.single.nombre, 'Mayonesa · light · Clásica');
  });

  testWidgets(
      'guardar solo con categoria: sin aviso y nombre = categoria (flujo '
      'actual intacto)', (tester) async {
    superficieGrande(tester);
    await insertarProducto(
      id: 'p1',
      nombre: 'Otro',
      categoria: 'Mayonesa',
      tipo: 'light',
    );

    await tester.pumpWidget(envolver(ProductoFormScreen(
      baseDeDatos: db,
      tokInterno: tokDePrueba,
    )));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const ValueKey('campo-categoria')), 'Mayonesa');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('aviso-duplicado-combinacion')),
        findsNothing);

    await tester.tap(find.text('Guardar producto'));
    await tester.pumpAndSettle();

    final filas = await db.select(db.productos).get();
    expect(filas, hasLength(2));
    final nuevo = filas.firstWhere((p) => p.id != 'p1');
    expect(nuevo.tipo, isNull);
    expect(nuevo.subtipo, isNull);
    expect(nuevo.nombre, 'Mayonesa');
  });
}
