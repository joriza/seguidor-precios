import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'identidad.dart';
import 'local/base_de_datos.dart';
import 'sync/cola_saliente.dart';

/// Repositorio de productos (hooks de encolado de T4, regla de sync 2):
/// la escritura es local primero (R3) y todo alta o cambio queda encolado
/// en el outbox para la próxima sync. El dedup de EAN es asunto del push
/// (regla de sync 6): acá solo se valida la unicidad local, que si falla
/// lanza y la pantalla muestra su error de siempre.

/// Sufijo «Pack ×N» (v0.3.8, S5): desambigua presentaciones cuando el
/// producto trae más de una unidad. N = 1 devuelve vacío: el producto sin
/// pack renderiza exactamente igual que antes (S6).
String sufijoPack(int pack) => pack > 1 ? ' · Pack ×$pack' : '';

/// T2 (v0.3.21, S3/S5): nombre visible del producto encadenando
/// categoria + tipo + subtipo con solo los valores presentes, separados
/// por ' · '. El nombre escrito a mano SIEMPRE gana (S5): si
/// [nombreManual] es no-nulo y no-vacío se devuelve tal cual. Sin
/// categoria (ni tipo ni subtipo) devuelve vacío.
String nombreEncadenado({
  String? categoria,
  String? tipo,
  String? subtipo,
  String? nombreManual,
}) {
  if (nombreManual != null && nombreManual.trim().isNotEmpty) {
    return nombreManual;
  }
  final String c = (categoria ?? '').trim();
  final String t = (tipo ?? '').trim();
  final String s = (subtipo ?? '').trim();
  final List<String> partes = [
    if (c.isNotEmpty) c,
    if (t.isNotEmpty) t,
    if (s.isNotEmpty) s,
  ];
  return partes.join(' · ');
}

/// Da de alta un producto y devuelve la fila guardada.
Future<Producto> altaProducto(
  BaseDeDatos db, {
  required String nombre,
  String? codigoBarras,
  String? marca,
  required String unidad,
  double? contenidoNeto,
  int pack = 1,
  String? categoria,
  String? tipo,
  String? subtipo,
  String? articuloId,
  String? id,
  DateTime? ahora,
}) async {
  final usuario = await usuarioActual(db);
  final String nuevoId = id ?? const Uuid().v4();
  final DateTime momento = ahora ?? DateTime.now();
  final String cuando = momento.toUtc().toIso8601String();
  // T2 (v0.3.21, S3/S5): el nombre guardado refleja la cadena
  // categoria · tipo · subtipo salvo que el dueño escribió uno a mano.
  final String nombreFinal = nombreEncadenado(
    categoria: categoria,
    tipo: tipo,
    subtipo: subtipo,
    nombreManual: nombre,
  );
  await db.into(db.productos).insert(
        ProductosCompanion.insert(
          id: nuevoId,
          codigoBarras: Value(codigoBarras),
          nombre: nombreFinal,
          marca: Value(marca),
          unidad: unidad,
          contenidoNeto: Value(contenidoNeto),
          pack: Value(pack),
          categoria: Value(categoria),
          tipo: Value(tipo),
          subtipo: Value(subtipo),
          articuloId: Value(articuloId),
          creadoPor: usuario.id,
          creadoEn: cuando,
          actualizadoEn: cuando,
        ),
      );
  await encolarUpsert(db, 'producto', nuevoId, ahora: momento);
  return await (db.select(db.productos)..where((t) => t.id.equals(nuevoId)))
      .getSingle();
}

/// Edita un producto existente y devuelve la fila actualizada.
Future<Producto> editarProducto(
  BaseDeDatos db,
  String id, {
  String? codigoBarras,
  required String nombre,
  String? marca,
  required String unidad,
  double? contenidoNeto,
  int pack = 1,
  String? categoria,
  String? tipo,
  String? subtipo,
  String? articuloId,
  DateTime? ahora,
}) async {
  final DateTime momento = ahora ?? DateTime.now();
  // T2 (v0.3.21, S3/S5): mismo contrato de nombre que en el alta.
  final String nombreFinal = nombreEncadenado(
    categoria: categoria,
    tipo: tipo,
    subtipo: subtipo,
    nombreManual: nombre,
  );
  await (db.update(db.productos)..where((t) => t.id.equals(id))).write(
        ProductosCompanion(
          codigoBarras: Value(codigoBarras),
          nombre: Value(nombreFinal),
          marca: Value(marca),
          unidad: Value(unidad),
          contenidoNeto: Value(contenidoNeto),
          pack: Value(pack),
          categoria: Value(categoria),
          tipo: Value(tipo),
          subtipo: Value(subtipo),
          articuloId: Value(articuloId),
          actualizadoEn: Value(momento.toUtc().toIso8601String()),
        ),
      );
  await encolarUpsert(db, 'producto', id, ahora: momento);
  return await (db.select(db.productos)..where((t) => t.id.equals(id)))
      .getSingle();
}

/// v0.3.9 (S2/S3): asigna el artículo a un producto — clasificación desde
/// la pantalla «Sin clasificar», individual o en lote (un llamado por
/// producto). Toca SOLO articulo_id (+ actualizadoEn, convención de sync
/// de toda escritura) y renueva la entrada del outbox (regla de sync 2:
/// misma clave tabla+fila, última intención gana). Devuelve la fila
/// actualizada.
Future<Producto> asignarArticulo(
  BaseDeDatos db,
  String id, {
  required String articuloId,
  DateTime? ahora,
}) async {
  final DateTime momento = ahora ?? DateTime.now();
  await (db.update(db.productos)..where((t) => t.id.equals(id))).write(
        ProductosCompanion(
          articuloId: Value(articuloId),
          actualizadoEn: Value(momento.toUtc().toIso8601String()),
        ),
      );
  await encolarUpsert(db, 'producto', id, ahora: momento);
  return await (db.select(db.productos)..where((t) => t.id.equals(id)))
      .getSingle();
}
