import 'package:flutter_test/flutter_test.dart';

import 'package:seguidor_precios/data/identidad.dart';
import 'package:seguidor_precios/data/local/base_de_datos.dart';
import 'package:seguidor_precios/data/productos.dart';
import 'package:seguidor_precios/data/sync/servicio_sync.dart';

import 'cliente_remoto_falso.dart';

/// T1 (v0.3.21, S2): la sync transporta `tipo` y `subtipo` de producto —
/// el push viaja con los valores y el pull los mapea (tolerando filas del
/// servidor aún sin el SQL 0007 aplicado). El SQL 0007 debe aplicarse
/// ANTES de que dos dispositivos sincronicen con jerarquía cargada.
void main() {
  late BaseDeDatos db;
  late ClienteRemotoFalso cliente;

  const t1 = '2026-01-01T10:00:00.000Z';

  setUp(() async {
    db = BaseDeDatos.memoria();
    cliente = ClienteRemotoFalso();
    // El usuario actual lo necesitan los hooks de encolado de altaProducto.
    await crearUsuarioConEtiqueta(db, 'Nadia');
  });

  tearDown(() async {
    await db.close();
  });

  test('el push incluye tipo y subtipo con los valores del producto',
      () async {
    await altaProducto(
      db,
      nombre: 'Mayonesa light',
      unidad: 'g',
      contenidoNeto: 500,
      categoria: 'mayonesa',
      tipo: 'light',
      subtipo: 'ológica',
      ahora: DateTime.parse(t1),
    );

    await sincronizarAhora(db, cliente);

    final producto = cliente.remoto['producto']!.single;
    expect(producto['tipo'], 'light');
    expect(producto['subtipo'], 'ológica');
  });

  test('el pull acepta filas del servidor con y sin tipo/subtipo', () async {
    cliente.sembrar('producto', <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'p-viejo-servidor',
        'codigo_barras': null,
        'articulo_id': null,
        'nombre': 'Vieja instalación',
        'marca': null,
        'categoria': null,
        'unidad': 'g',
        'contenido_neto': 500,
        'pack': 1,
        'notas': null,
        'creado_por': 'u2',
        'creado_en': t1,
        'actualizado_en': t1,
        'borrado_en': null,
        // Sin claves tipo/subtipo: servidor aún sin el SQL 0007 aplicado.
      },
      <String, dynamic>{
        'id': 'p-jerarquia-servidor',
        'codigo_barras': null,
        'articulo_id': null,
        'nombre': 'Mayonesa · light ·ológica',
        'marca': null,
        'categoria': 'mayonesa',
        'unidad': 'g',
        'contenido_neto': 500,
        'pack': 1,
        'tipo': 'light',
        'subtipo': 'ológica',
        'notas': null,
        'creado_por': 'u2',
        'creado_en': t1,
        'actualizado_en': t1,
        'borrado_en': null,
      },
    ]);

    await sincronizarAhora(db, cliente);

    final viejo = await (db.select(db.productos)
          ..where((p) => p.id.equals('p-viejo-servidor')))
        .getSingle();
    expect(viejo.tipo, isNull);
    expect(viejo.subtipo, isNull);
    final conJerarquia = await (db.select(db.productos)
          ..where((p) => p.id.equals('p-jerarquia-servidor')))
        .getSingle();
    expect(conJerarquia.tipo, 'light');
    expect(conJerarquia.subtipo, 'ológica');
  });
}
