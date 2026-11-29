import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:seguidor_precios/data/comercios.dart';
import 'package:seguidor_precios/data/identidad.dart';
import 'package:seguidor_precios/data/local/base_de_datos.dart';
import 'package:seguidor_precios/data/productos.dart';
import 'package:seguidor_precios/data/precios.dart';
import 'package:seguidor_precios/features/estadisticas/estadisticas.dart';
import 'package:seguidor_precios/features/estadisticas/estadisticas_screen.dart';

/// T4 (v0.3.21, S6): estadísticas por jerarquía categoria /
/// categoria+tipo / categoria+tipo+subtipo — cantidad de productos y
/// último precio conocido por grupo. Los productos sin tipo/subtipo
/// quedan agrupados bajo la categoria sola (S7: no inventar datos).
FilaProductoEstadistica fila(
  String id, {
  String? categoria,
  String? tipo,
  String? subtipo,
  double? precio,
  String? fecha,
}) =>
    FilaProductoEstadistica(
      id: id,
      categoria: categoria,
      tipo: tipo,
      subtipo: subtipo,
      ultimoPrecio: precio,
      ultimaFecha: fecha,
    );

GrupoEstadistica grupoDe(
  List<GrupoEstadistica> grupos,
  String etiqueta,
) =>
    grupos.firstWhere((g) => g.etiqueta == etiqueta);

void main() {
  group('motor de agrupación (función pura)', () {
    test('nivel categoria: cuenta y último precio por categoria', () {
      final productos = <FilaProductoEstadistica>[
        fila('p1', categoria: 'mayonesa', tipo: 'light', precio: 100, fecha: '2026-01-01'),
        fila('p2', categoria: 'mayonesa', precio: 200, fecha: '2026-02-01'),
        fila('p3', categoria: 'fideos', precio: 50, fecha: '2026-01-15'),
      ];
      final grupos = estadisticasJerarquia(productos, NivelJerarquia.categoria);
      expect(grupos, hasLength(2));
      final mayonesa = grupoDe(grupos, 'mayonesa');
      expect(mayonesa.cantidad, 2);
      expect(mayonesa.ultimoPrecio, 200); // la toma más reciente del grupo
      expect(mayonesa.ultimaFecha, '2026-02-01');
      expect(grupoDe(grupos, 'fideos').cantidad, 1);
    });

    test('nivel categoria+tipo: sin tipo queda bajo la categoria sola', () {
      final productos = <FilaProductoEstadistica>[
        fila('p1', categoria: 'mayonesa', tipo: 'light', precio: 100, fecha: '2026-01-01'),
        fila('p2', categoria: 'mayonesa', tipo: 'light', precio: 120, fecha: '2026-03-01'),
        fila('p3', categoria: 'mayonesa', precio: 200, fecha: '2026-02-01'),
      ];
      final grupos =
          estadisticasJerarquia(productos, NivelJerarquia.categoriaTipo);
      expect(grupos, hasLength(2));
      final light = grupoDe(grupos, 'mayonesa · light');
      expect(light.cantidad, 2);
      expect(light.ultimoPrecio, 120);
      final sola = grupoDe(grupos, 'mayonesa');
      expect(sola.cantidad, 1);
      expect(sola.ultimoPrecio, 200);
    });

    test('nivel completo: categoria+tipo+subtipo', () {
      final productos = <FilaProductoEstadistica>[
        fila('p1', categoria: 'mayonesa', tipo: 'light', subtipo: 'ológica', precio: 99, fecha: '2026-01-05'),
        fila('p2', categoria: 'mayonesa', tipo: 'light', subtipo: 'casera', precio: 150, fecha: '2026-01-09'),
        fila('p3', categoria: 'mayonesa', tipo: 'light', precio: 80, fecha: '2026-02-02'),
      ];
      final grupos = estadisticasJerarquia(productos, NivelJerarquia.completo);
      expect(grupos, hasLength(3));
      expect(grupoDe(grupos, 'mayonesa · light · ológica').cantidad, 1);
      expect(grupoDe(grupos, 'mayonesa · light · ológica').ultimoPrecio, 99);
      expect(grupoDe(grupos, 'mayonesa · light · casera').cantidad, 1);
      expect(grupoDe(grupos, 'mayonesa · light').cantidad, 1);
    });

    test('producto sin precio igual cuenta, pero sin último precio', () {
      final productos = <FilaProductoEstadistica>[
        fila('p1', categoria: 'yerbas', precio: 900, fecha: '2026-01-01'),
        fila('p2', categoria: 'yerbas'),
      ];
      final grupos = estadisticasJerarquia(productos, NivelJerarquia.categoria);
      final g = grupoDe(grupos, 'yerbas');
      expect(g.cantidad, 2);
      expect(g.ultimoPrecio, 900);
    });

    test('productos sin categoria van al grupo «sin categoría»', () {
      final productos = <FilaProductoEstadistica>[
        fila('p1'),
        fila('p2'),
        fila('p3', categoria: 'sal', precio: 10, fecha: '2026-01-01'),
      ];
      final grupos = estadisticasJerarquia(productos, NivelJerarquia.categoria);
      expect(grupoDe(grupos, '(sin categoría)').cantidad, 2);
    });

    test('los valores vacíos o con espacios cuentan como ausentes', () {
      final productos = <FilaProductoEstadistica>[
        fila('p1', categoria: 'mayonesa', tipo: '  ', subtipo: ''),
      ];
      final grupos =
          estadisticasJerarquia(productos, NivelJerarquia.categoriaTipo);
      expect(grupos.single.etiqueta, 'mayonesa');
    });

    test('la lista queda ordenada por etiqueta', () {
      final productos = <FilaProductoEstadistica>[
        fila('p1', categoria: 'yerbas'),
        fila('p2', categoria: 'fideos'),
        fila('p3', categoria: 'mayonesa'),
      ];
      final grupos = estadisticasJerarquia(productos, NivelJerarquia.categoria);
      expect(
        grupos.map((g) => g.etiqueta).toList(),
        <String>['fideos', 'mayonesa', 'yerbas'],
      );
    });
  });

  group('consulta + pantalla', () {
    late BaseDeDatos db;

    setUp(() async {
      db = BaseDeDatos.memoria();
      await crearUsuarioConEtiqueta(db, 'Nadia');
      final comercio = await altaComercio(db, nombre: 'Super');
      final p1 = await altaProducto(
        db,
        nombre: 'Mayonesa light',
        unidad: 'g',
        categoria: 'mayonesa',
        tipo: 'light',
      );
      await altaProducto(
        db,
        nombre: 'Mayonesa',
        unidad: 'g',
        categoria: 'mayonesa',
      );
      await altaProducto(
        db,
        nombre: 'Fideos',
        unidad: 'g',
        categoria: 'fideos',
      );
      await registrarPrecio(
        db,
        productoId: p1.id,
        comercioId: comercio.id,
        precio: 100,
        fechaToma: '2026-01-01',
      );
      await registrarPrecio(
        db,
        productoId: p1.id,
        comercioId: comercio.id,
        precio: 120,
        fechaToma: '2026-03-01',
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('filasJerarquia trae producto + su último precio conocido',
        () async {
      final filas = await filasJerarquia(db);
      expect(filas, hasLength(3));
      final conPrecio =
          filas.singleWhere((f) => f.id == filas.where((f) => f.ultimoPrecio != null).single.id);
      expect(conPrecio.categoria, 'mayonesa');
      expect(conPrecio.tipo, 'light');
      expect(conPrecio.ultimoPrecio, 120); // la toma más reciente, no la primera
      expect(conPrecio.ultimaFecha, '2026-03-01');
    });

    testWidgets('la pantalla renderiza los tres niveles con cantidades',
        (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: EstadisticasScreen(baseDeDatos: db)),
      ));
      await tester.pumpAndSettle();

      // Nivel categoria (la etiqueta «mayonesa» aparece en los 3 niveles).
      expect(find.text('mayonesa'), findsNWidgets(3));
      expect(find.text('fideos'), findsNWidgets(3));
      // Nivel categoria+tipo (también aparece en el nivel completo).
      expect(find.text('mayonesa · light'), findsNWidgets(2));
      // Cantidades visibles: mayonesa tiene 2 productos en total.
      expect(find.textContaining('2 producto(s)'), findsWidgets);
      // Último precio del grupo mayonesa · light.
      expect(find.textContaining('\$120'), findsWidgets);
    });
  });
}
