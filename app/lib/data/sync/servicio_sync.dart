import 'dart:math';

import 'package:drift/drift.dart';

import 'cliente_remoto.dart';
import 'cola_saliente.dart';
import '../identidad.dart';
import '../local/base_de_datos.dart';

/// Núcleo de sync offline-first (T2 de la fase): push por lotes en orden de
/// dependencias, pull incremental con merge última-escritura-gana, borrado
/// lógico, dedup por EAN con re-apunte local de precios e identidad
/// anónima. T4 (fase 3): la identidad del aportante también converge — si
/// el servidor ya tiene la fila de la cuenta (otra instalación), el local
/// adopta ese id en lugar de bifurcar la identidad (uq_usuario_auth_uid).
/// Sigue las reglas 1-9 de docs/arquitectura.md.
///
/// El servicio solo habla con [ClienteRemoto]: los tests corren contra un
/// cliente falso, sin red.

/// Resumen de una sesión de sync completa.
class ResultadoSync {
  const ResultadoSync({
    required this.filasSubidas,
    required this.bajasEnviadas,
    required this.filasDescargadas,
    required this.reApuntados,
  });

  final int filasSubidas;
  final int bajasEnviadas;
  final int filasDescargadas;
  final int reApuntados;

  @override
  String toString() =>
      'subidas=$filasSubidas bajas=$bajasEnviadas '
      'descargadas=$filasDescargadas reApuntados=$reApuntados';
}

/// Sesión completa de sync: identidad anónima → push → pull → marca global.
///
/// Lanza la primera excepción que encuentre; en ese caso no se marca la
/// sesión exitosa (R15) y los cursores quedan solo en las tablas cuyo pull
/// terminó (el próximo intento retoma desde ahí).
Future<ResultadoSync> sincronizarAhora(
  BaseDeDatos db,
  ClienteRemoto cliente, {
  int tamanoLote = 100,
}) async {
  await asegurarSesionAnonima(db, cliente);

  final (subidas, bajas, reApuntados) = await _pushTodo(db, cliente, tamanoLote);
  final descargadas = await _pullTodo(db, cliente, tamanoLote);

  await marcarSyncExitosa(db, DateTime.now().toUtc());
  return ResultadoSync(
    filasSubidas: subidas,
    bajasEnviadas: bajas,
    filasDescargadas: descargadas,
    reApuntados: reApuntados,
  );
}

/// Identidad anónima (AD-003, regla de sync 9): `signInAnonymously` una
/// sola vez por instalación y `auth_uid` persistido en el usuario local.
Future<String> asegurarSesionAnonima(
  BaseDeDatos db,
  ClienteRemoto cliente,
) async {
  final usuario = await usuarioActual(db);

  final uidSesion = await cliente.uidSesionActual();
  if (uidSesion != null) {
    if (usuario.authUid != uidSesion) {
      await _guardarAuthUid(db, usuario.id, uidSesion);
    }
    return uidSesion;
  }

  // Con identidad guardada nunca se inicia otra sesión anónima: crearía
  // un usuario nuevo y rompería la atribución de los aportes propios.
  final guardado = usuario.authUid;
  if (guardado != null) return guardado;

  final uid = await cliente.iniciarSesionAnonima();
  await _guardarAuthUid(db, usuario.id, uid);
  return uid;
}

Future<void> _guardarAuthUid(
  BaseDeDatos db,
  String usuarioId,
  String uid,
) async {
  await (db.update(db.usuarios)..where((t) => t.id.equals(usuarioId))).write(
    UsuariosCompanion(
      authUid: Value(uid),
      actualizadoEn: Value(DateTime.now().toUtc().toIso8601String()),
    ),
  );
  // El auth_uid viaja al servidor para resolver creado_por/cargado_por.
  await encolarUpsert(db, 'usuario', usuarioId);
}

/// S3 (R17/AD-003): vincula la identidad local a la cuenta real con la
/// que se entró por enlace mágico: `auth_uid` del usuario local pasa al
/// uid de la cuenta — MISMA fila, sin duplicar identidad — y el cambio
/// viaja en la próxima sync (regla de sync 9). Si el servidor ya tiene la
/// fila de esa cuenta (otra instalación), la próxima sync converge a esa
/// fila en lugar de subir un duplicado: [_convergerUsuarioPorAuthUid].
/// Idempotente: si ya está vinculado a esa cuenta no reescribe ni
/// re-encola nada.
Future<void> linkLocalIdentity(BaseDeDatos db, String uidCuenta) async {
  final usuario = await usuarioActual(db);
  if (usuario.authUid == uidCuenta) return;
  await _guardarAuthUid(db, usuario.id, uidCuenta);
}

// ---------------------------------------------------------------------------
// Push: outbox → lotes en orden de dependencias (reglas de sync 1, 2 y 6).
// ---------------------------------------------------------------------------

Future<(int, int, int)> _pushTodo(
  BaseDeDatos db,
  ClienteRemoto cliente,
  int tamanoLote,
) async {
  var subidas = 0;
  var bajas = 0;
  var reApuntados = 0;

  for (final tabla in tablasEnOrden) {
    final entradas = await (db.select(db.outbox)
          ..where((e) => e.tabla.equals(tabla))
          ..orderBy([(e) => OrderingTerm(expression: e.encoladoEn)]))
        .get();
    if (entradas.isEmpty) continue;

    final altas = <EntradaOutbox>[];
    for (final entrada in entradas) {
      if (entrada.operacion == operacionBaja) {
        await cliente.borrarFila(tabla: tabla, id: entrada.filaId);
        bajas++;
        await _descartarEntrada(db, tabla, entrada.filaId);
      } else {
        altas.add(entrada);
      }
    }

    for (var desde = 0; desde < altas.length; desde += tamanoLote) {
      final grupo =
          altas.sublist(desde, min(desde + tamanoLote, altas.length));
      final pares = <({EntradaOutbox entrada, Map<String, dynamic> fila})>[];
      for (final entrada in grupo) {
        final fila = await _leerFilaLocal(db, tabla, entrada.filaId);
        if (fila == null) {
          // La fila ya no existe localmente (p. ej., valoración vuelta a
          // neutro): se propaga como borrado para que no quede en el server.
          await cliente.borrarFila(tabla: tabla, id: entrada.filaId);
          bajas++;
          await _descartarEntrada(db, tabla, entrada.filaId);
          continue;
        }
        if (tabla == 'producto') {
          final codigo = fila['codigo_barras'] as String?;
          if (codigo != null && codigo.isNotEmpty) {
            final canonicoId = await cliente.idCanonicoPorEan(codigo);
            if (canonicoId != null && canonicoId != entrada.filaId) {
              final canonica =
                  await cliente.traerFila(tabla: tabla, id: canonicoId);
              if (canonica != null) {
                reApuntados += await _reApuntarProducto(
                  db,
                  desdeId: entrada.filaId,
                  filaCanonica: canonica,
                );
                await _descartarEntrada(db, tabla, entrada.filaId);
                continue;
              }
              // El canónico debería estar; si no lo está (carrera remota
              // rara), la entrada queda pendiente para el próximo intento
              // sin romper la sesión.
              continue;
            }
          }
        }
        if (tabla == 'usuario') {
          // T4 (S3): la cuenta ya vive en el servidor bajo otro id (sincronó
          // desde otra instalación). Subir la fila local chocaría con
          // uq_usuario_auth_uid (23505) y bifurcaría la identidad: primero
          // converge a la fila del servidor.
          final uid = fila['auth_uid'] as String?;
          if (uid != null && uid.isNotEmpty) {
            final idRemoto = await cliente.idUsuarioPorAuthUid(uid);
            if (idRemoto != null && idRemoto != entrada.filaId) {
              final remota = await cliente.traerFila(tabla: tabla, id: idRemoto);
              if (remota != null) {
                reApuntados += await _convergerUsuarioPorAuthUid(
                  db,
                  desdeId: entrada.filaId,
                  filaRemota: remota,
                );
                await _descartarEntrada(db, tabla, entrada.filaId);
                continue;
              }
              // La fila remota debería estar; si no lo está (carrera
              // remota rara), la entrada queda pendiente para el próximo
              // intento sin romper la sesión.
              continue;
            }
          }
        }
        pares.add((entrada: entrada, fila: fila));
      }
      if (pares.isEmpty) continue;

      await cliente.subirLote(
        tabla: tabla,
        filas: pares.map((p) => p.fila).toList(),
      );
      subidas += pares.length;
      for (final par in pares) {
        await _descartarEntrada(db, tabla, par.entrada.filaId);
      }
    }
  }

  return (subidas, bajas, reApuntados);
}

/// Re-apunte local tras dedup (regla de sync 6), en una transacción: la
/// fila canónica se copia al dispositivo (si no estaba), los precios y
/// valoraciones se re-apuntan al id canónico — solo el puntero, nunca el
/// dato del precio — y el duplicado local desaparece.
Future<int> _reApuntarProducto(
  BaseDeDatos db, {
  required String desdeId,
  required Map<String, dynamic> filaCanonica,
}) {
  final canonicoId = filaCanonica['id'] as String;
  return db.transaction(() async {
    // El duplicado libera su EAN primero: el índice único parcial es sobre
    // codigo_barras, y el canónico llega con el mismo código (todo dentro
    // de la misma transacción, regla de sync 6).
    await (db.update(db.productos)..where((t) => t.id.equals(desdeId)))
        .write(const ProductosCompanion(codigoBarras: Value(null)));

    final existente = await (db.select(db.productos)
          ..where((t) => t.id.equals(canonicoId)))
        .getSingleOrNull();
    if (existente == null) {
      await db.into(db.productos).insert(_companionProductoDesdeRemota(filaCanonica));
    } else if (_servidorGana(filaCanonica, existente.actualizadoEn)) {
      await (db.update(db.productos)..where((t) => t.id.equals(canonicoId)))
          .write(_companionProductoParaActualizar(filaCanonica));
    }

    var apuntados = 0;
    apuntados += await (db.update(db.precios)
          ..where((t) => t.productoId.equals(desdeId)))
        .write(PreciosCompanion(productoId: Value(canonicoId)));
    apuntados += await (db.update(db.valoraciones)
          ..where((t) => t.productoId.equals(desdeId)))
        .write(ValoracionesCompanion(productoId: Value(canonicoId)));

    await (db.delete(db.productos)..where((t) => t.id.equals(desdeId))).go();
    return apuntados;
  });
}

Future<void> _descartarEntrada(
  BaseDeDatos db,
  String tabla,
  String filaId,
) async {
  await (db.delete(db.outbox)
        ..where((e) => e.tabla.equals(tabla) & e.filaId.equals(filaId)))
      .go();
}

// ---------------------------------------------------------------------------
// Pull: incremental por tabla con merge LWW (reglas de sync 3, 4 y 5).
// ---------------------------------------------------------------------------

Future<int> _pullTodo(
  BaseDeDatos db,
  ClienteRemoto cliente,
  int tamanoLote,
) async {
  var descargadas = 0;

  for (final tabla in tablasEnOrden) {
    final columna = _columnaCursor(tabla);
    var cursor = await leerCursor(db, tabla) ?? cursorInicial;
    String? ultimoId;

    while (true) {
      final lote = await cliente.descargarCambios(
        tabla: tabla,
        columnaCursor: columna,
        desde: cursor,
        desdeId: ultimoId,
        limite: tamanoLote,
      );
      if (lote.isEmpty) break;

      for (final fila in lote) {
        await _aplicarFilaRemota(db, cliente, tabla, fila);
        descargadas++;
        final ts = fila[columna] as String?;
        if (ts != null && momentoMasReciente(ts, cursor)) cursor = ts;
        ultimoId = fila['id'] as String?;
      }
      // El cursor queda en el último dato efectivamente guardado; guardar
      // por lote permite retomar desde ahí si la sesión se corta (R15).
      await guardarCursor(db, tabla, cursor);

      // Keyset (C1 del juicio fase-2): la ventana (cursor, id) avanza
      // aunque todo el lote comparta el mismo `actualizado_en`, así que un
      // lote lleno ya no repite la misma página: solo un lote corto
      // (última página) termina la tabla.
      if (lote.length < tamanoLote) break;
    }
  }

  return descargadas;
}

/// `actualizado_en` para todas las tablas salvo precio (append-only): su
/// cursor de pull es `cargado_en`, normalizado por el servidor (regla 3).
String _columnaCursor(String tabla) =>
    tabla == 'precio' ? 'cargado_en' : 'actualizado_en';

/// Merge última-escritura-gana por fila (regla 4), con la marca de tiempo
/// del servidor como árbitro. El borrado es lógico (regla 5): `borrado_en`
/// se copia, la fila nunca se quita. Precio es append-only: si existe, no
/// se toca. Si la fila local es más nueva, se conserva y queda encolada.
///
/// Los padres de precio/valoración (y el artículo de un producto) se
/// auto-reparan por id antes de insertar: ver [_asegurarPadreRemoto].
Future<void> _aplicarFilaRemota(
  BaseDeDatos db,
  ClienteRemoto cliente,
  String tabla,
  Map<String, dynamic> fila,
) async {
  final id = fila['id'] as String;
  final remota = fila['actualizado_en'] as String?;

  switch (tabla) {
    case 'usuario':
      // T4 (S3): si la fila remota lleva el auth_uid de OTRA fila local (la
      // cuenta ya sincronó desde otra instalación y baja con el pull),
      // converge a la identidad del servidor en lugar de insertar un
      // duplicado con el mismo auth_uid.
      final colisionUid = await _colisionAuthUidLocal(db, fila);
      if (colisionUid != null) {
        await _convergerUsuarioPorAuthUid(
          db,
          desdeId: colisionUid.id,
          filaRemota: fila,
        );
        return;
      }
      final local = await (db.select(db.usuarios)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (local == null) {
        await db.into(db.usuarios).insert(_companionUsuarioDesdeRemota(fila));
      } else if (_servidorGana(fila, local.actualizadoEn)) {
        await (db.update(db.usuarios)..where((t) => t.id.equals(id)))
            .write(_companionUsuarioParaActualizar(fila));
      } else if (_localGana(remota, local.actualizadoEn)) {
        await encolarUpsert(db, tabla, id);
      }
    case 'articulo':
      final local = await (db.select(db.articulos)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (local == null) {
        await db.into(db.articulos).insert(_companionArticuloDesdeRemota(fila));
      } else if (_servidorGana(fila, local.actualizadoEn)) {
        await (db.update(db.articulos)..where((t) => t.id.equals(id)))
            .write(_companionArticuloParaActualizar(fila));
      } else if (_localGana(remota, local.actualizadoEn)) {
        await encolarUpsert(db, tabla, id);
      }
    case 'producto':
      final local = await (db.select(db.productos)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (local == null) {
        await _asegurarPadreRemoto(db, cliente, 'articulo', fila['articulo_id']);
        // C2 del juicio fase-2: el servidor puede traer un EAN que ya vive
        // local bajo otro id (semilla sem-<ean> vs uuid5). Insertar directo
        // violaría el UNIQUE de codigo_barras: primero converge a la
        // identidad del servidor.
        final colision = await _colisionEanLocal(db, fila);
        if (colision != null) {
          await _convergerProductoPorEan(db, colision, fila);
        } else {
          await db.into(db.productos).insert(_companionProductoDesdeRemota(fila));
        }
      } else if (_servidorGana(fila, local.actualizadoEn)) {
        await _asegurarPadreRemoto(db, cliente, 'articulo', fila['articulo_id']);
        await (db.update(db.productos)..where((t) => t.id.equals(id)))
            .write(_companionProductoParaActualizar(fila));
      } else if (_localGana(remota, local.actualizadoEn)) {
        await encolarUpsert(db, tabla, id);
      }
    case 'comercio':
      final local = await (db.select(db.comercios)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (local == null) {
        await db.into(db.comercios).insert(_companionComercioDesdeRemota(fila));
      } else if (_servidorGana(fila, local.actualizadoEn)) {
        await (db.update(db.comercios)..where((t) => t.id.equals(id)))
            .write(_companionComercioParaActualizar(fila));
      } else if (_localGana(remota, local.actualizadoEn)) {
        await encolarUpsert(db, tabla, id);
      }
    case 'precio':
      final local = await (db.select(db.precios)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (local == null) {
        // Auto-reparación (FK 787 de campo, v0.3.4): el padre puede no estar
        // local aunque el pull de producto ya corrió en esta sesión — el
        // servidor lo aterrizó o re-apuntó a mitad de sesión, o el cursor de
        // producto quedó por encima de su ventana. Se trae por id y luego
        // inserta el precio.
        await _asegurarPadreRemoto(db, cliente, 'producto', fila['producto_id']);
        await _asegurarPadreRemoto(db, cliente, 'comercio', fila['comercio_id']);
        await db.into(db.precios).insert(_companionPrecioDesdeRemota(fila));
      }
      // Append-only: un precio existente nunca se modifica (regla 4).
    case 'valoracion':
      final local = await (db.select(db.valoraciones)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (local == null) {
        await _asegurarPadreRemoto(db, cliente, 'usuario', fila['usuario_id']);
        await _asegurarPadreRemoto(db, cliente, 'producto', fila['producto_id']);
        await db.into(db.valoraciones).insert(_companionValoracionDesdeRemota(fila));
      } else if (_servidorGana(fila, local.actualizadoEn)) {
        await (db.update(db.valoraciones)..where((t) => t.id.equals(id)))
            .write(_companionValoracionParaActualizar(fila));
      } else if (_localGana(remota, local.actualizadoEn)) {
        await encolarUpsert(db, tabla, id);
      }
    default:
      throw ArgumentError.value(tabla, 'tabla', 'tabla fuera del orden de sync');
  }
}

bool _servidorGana(Map<String, dynamic> fila, String localTs) {
  final remota = fila['actualizado_en'] as String?;
  return remota != null && momentoMasReciente(remota, localTs);
}

bool _localGana(String? remota, String localTs) =>
    remota == null || momentoMasReciente(localTs, remota);

/// Fila local que ya ocupa el EAN de la fila remota bajo OTRO id (semilla
/// `sem-<ean>` vs uuid5 del servidor, C2 del juicio fase-2), o null.
Future<Producto?> _colisionEanLocal(
  BaseDeDatos db,
  Map<String, dynamic> filaRemota,
) async {
  final ean = filaRemota['codigo_barras'] as String?;
  if (ean == null || ean.isEmpty) return null;
  return (db.select(db.productos)
        ..where((t) =>
            t.codigoBarras.equals(ean) &
            t.id.equals(filaRemota['id'] as String).not()))
      .getSingleOrNull();
}

/// Fila local que ya lleva el auth_uid de la fila remota bajo OTRO id (la
/// misma cuenta vista desde dos instalaciones, T4), o null.
Future<Usuario?> _colisionAuthUidLocal(
  BaseDeDatos db,
  Map<String, dynamic> filaRemota,
) async {
  final uid = filaRemota['auth_uid'] as String?;
  if (uid == null || uid.isEmpty) return null;
  return (db.select(db.usuarios)
        ..where((t) =>
            t.authUid.equals(uid) &
            t.id.equals(filaRemota['id'] as String).not()))
      .getSingleOrNull();
}

/// ¿Existe la fila local de [tabla] con ese id? (chequeo barato antes de
/// pedir el padre al servidor en la auto-reparación.)
Future<bool> _existeFilaLocal(
  BaseDeDatos db,
  String tabla,
  String id,
) async {
  switch (tabla) {
    case 'usuario':
      return await (db.select(db.usuarios)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull() !=
        null;
    case 'articulo':
      return await (db.select(db.articulos)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull() !=
        null;
    case 'producto':
      return await (db.select(db.productos)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull() !=
        null;
    case 'comercio':
      return await (db.select(db.comercios)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull() !=
        null;
  }
  return false;
}

/// Auto-reparación del pull (FK 787 de campo, v0.3.4): los padres de un
/// precio/valoración (o el artículo de un producto) pueden faltar localmente
/// aunque el pull de producto ya haya corrido en la sesión — el servidor
/// aterrizó o re-apuntó la fila a mitad de sesión (cargador/dedup del
/// dueño), o el cursor de producto quedó por encima de su ventana y los
/// reintentos con gte(cursor) ya no la bajan. El id es la identidad de la
/// regla de sync 1: se trae por id y se aplica por la MISMA ruta del pull
/// (merge LWW y convergencia por EAN/auth_uid incluidos). Si el servidor
/// tampoco lo tiene, no se toca nada: el insert del hijo fallará por FK y
/// la sesión abortará sin guardar el cursor (R15) — el reintento lo busca
/// de nuevo.
Future<void> _asegurarPadreRemoto(
  BaseDeDatos db,
  ClienteRemoto cliente,
  String tabla,
  Object? id,
) async {
  if (id is! String || id.isEmpty) return;
  if (await _existeFilaLocal(db, tabla, id)) return;
  final remota = await cliente.traerFila(tabla: tabla, id: id);
  if (remota == null) return;
  await _aplicarFilaRemota(db, cliente, tabla, remota);
}

/// Convergencia de un EAN semilla con el servidor (C2, regla de sync 6 y
/// 4): la identidad pasa a ser la del servidor —nunca inserta el EAN
/// mientras el duplicado lo ocupa—, el contenido gana por LWW, los precios
/// y valoraciones se re-apuntan al id canónico (solo el puntero) y el
/// duplicado desaparece con su entrada de outbox. Todo en una transacción:
/// si algo falla, no queda ni a medio converger ni se guarda el cursor.
///
/// A diferencia de [_reApuntarProducto] (push), acá sí aplica el merge LWW
/// completo: si la edición local es más nueva, se conserva bajo el id del
/// servidor y vuelve a subir para que el servidor también converja.
Future<void> _convergerProductoPorEan(
  BaseDeDatos db,
  Producto colision,
  Map<String, dynamic> filaRemota,
) {
  final canonicoId = filaRemota['id'] as String;
  return db.transaction(() async {
    final contenidoLocal = _localGana(
            filaRemota['actualizado_en'] as String?, colision.actualizadoEn)
        ? await _leerFilaLocal(db, 'producto', colision.id)
        : null;

    // El duplicado libera su EAN primero: el UNIQUE es sobre codigo_barras
    // y el canónico llega con el mismo código.
    await (db.update(db.productos)..where((t) => t.id.equals(colision.id)))
        .write(const ProductosCompanion(codigoBarras: Value(null)));

    final existente = await (db.select(db.productos)
          ..where((t) => t.id.equals(canonicoId)))
        .getSingleOrNull();
    if (existente == null) {
      await db.into(db.productos).insert(_companionProductoDesdeRemota(
          contenidoLocal != null
              ? {...contenidoLocal, 'id': canonicoId}
              : filaRemota));
    } else if (contenidoLocal != null) {
      await (db.update(db.productos)..where((t) => t.id.equals(canonicoId)))
          .write(_companionProductoParaActualizar(contenidoLocal));
    } else if (_servidorGana(filaRemota, existente.actualizadoEn)) {
      await (db.update(db.productos)..where((t) => t.id.equals(canonicoId)))
          .write(_companionProductoParaActualizar(filaRemota));
    }

    // Precios y valoraciones siguen a la identidad del servidor; el dato
    // del precio no cambia (inmutabilidad, regla de integridad 1).
    await (db.update(db.precios)
          ..where((t) => t.productoId.equals(colision.id)))
        .write(PreciosCompanion(productoId: Value(canonicoId)));
    await (db.update(db.valoraciones)
          ..where((t) => t.productoId.equals(colision.id)))
        .write(ValoracionesCompanion(productoId: Value(canonicoId)));

    await _descartarEntrada(db, 'producto', colision.id);
    await (db.delete(db.productos)..where((t) => t.id.equals(colision.id)))
        .go();
    if (contenidoLocal != null) {
      await encolarUpsert(db, 'producto', canonicoId);
    }
  });
}

/// Convergencia de identidad multi-dispositivo (T4, regla de sync 9): el
/// servidor ya tiene la fila de la cuenta —sincronó desde otra
/// instalación— y acá hay un duplicado local con el mismo auth_uid. Es la
/// misma situación que C2 resuelve por EAN para productos, pero para la
/// identidad del aportante: la identidad local pasa a ser la del servidor,
/// los aportes del dispositivo se re-apuntan (solo el puntero), la
/// etiqueta gana por LWW y, si ganó lo local, vuelve a subir bajo el id
/// del servidor. El duplicado desaparece con su entrada de outbox, así el
/// push nunca intenta el INSERT que el servidor rechazaría con 23505
/// contra uq_usuario_auth_uid. Todo en una transacción (regla de sync 6).
///
/// Devuelve la cantidad de filas re-apuntadas.
Future<int> _convergerUsuarioPorAuthUid(
  BaseDeDatos db, {
  required String desdeId,
  required Map<String, dynamic> filaRemota,
}) {
  final canonicoId = filaRemota['id'] as String;
  return db.transaction(() async {
    final duplicado = await (db.select(db.usuarios)
          ..where((t) => t.id.equals(desdeId)))
        .getSingleOrNull();
    if (duplicado == null) return 0; // ya convergió en un intento previo

    final contenidoLocal = _localGana(
            filaRemota['actualizado_en'] as String?, duplicado.actualizadoEn)
        ? await _leerFilaLocal(db, 'usuario', duplicado.id)
        : null;

    final existente = await (db.select(db.usuarios)
          ..where((t) => t.id.equals(canonicoId)))
        .getSingleOrNull();
    if (existente == null) {
      await db.into(db.usuarios).insert(_companionUsuarioDesdeRemota(
          contenidoLocal != null
              ? {...contenidoLocal, 'id': canonicoId}
              : filaRemota));
    } else if (contenidoLocal != null) {
      await (db.update(db.usuarios)..where((t) => t.id.equals(canonicoId)))
          .write(_companionUsuarioParaActualizar(contenidoLocal));
    } else if (_servidorGana(filaRemota, existente.actualizadoEn)) {
      await (db.update(db.usuarios)..where((t) => t.id.equals(canonicoId)))
          .write(_companionUsuarioParaActualizar(filaRemota));
    }

    // Los aportes del dispositivo siguen a la identidad adoptada: cambia
    // el puntero, nunca el dato del precio (inmutabilidad, regla 1).
    var apuntados = 0;
    apuntados += await (db.update(db.valoraciones)
          ..where((t) => t.usuarioId.equals(desdeId)))
        .write(ValoracionesCompanion(usuarioId: Value(canonicoId)));
    apuntados += await (db.update(db.precios)
          ..where((t) => t.cargadoPor.equals(desdeId)))
        .write(PreciosCompanion(cargadoPor: Value(canonicoId)));
    apuntados += await (db.update(db.articulos)
          ..where((t) => t.creadoPor.equals(desdeId)))
        .write(ArticulosCompanion(creadoPor: Value(canonicoId)));
    apuntados += await (db.update(db.productos)
          ..where((t) => t.creadoPor.equals(desdeId)))
        .write(ProductosCompanion(creadoPor: Value(canonicoId)));
    apuntados += await (db.update(db.comercios)
          ..where((t) => t.creadoPor.equals(desdeId)))
        .write(ComerciosCompanion(creadoPor: Value(canonicoId)));

    await _descartarEntrada(db, 'usuario', desdeId);
    await (db.delete(db.usuarios)..where((t) => t.id.equals(desdeId))).go();

    // usuarioActual y leerUsuario resuelven la identidad propia como la
    // PRIMERA fila de la tabla (orden de escaneo). Al borrar el duplicado
    // la adoptada podría quedar después de la fila de otro aportante: se
    // re-ancla al inicio, dentro de la misma transacción.
    final todas = await db.select(db.usuarios).get();
    if (todas.isNotEmpty && todas.first.id != canonicoId) {
      // Las FK de valoraciones hacia usuarios se re-verifican al commit:
      // los ids se restauran exactos, así que la ventana no deja huella.
      await db.customStatement('PRAGMA defer_foreign_keys = ON');
      final propia = todas.firstWhere((u) => u.id == canonicoId);
      final resto = todas.where((u) => u.id != canonicoId).toList();
      await (db.delete(db.usuarios)).go();
      for (final u in [propia, ...resto]) {
        await db.into(db.usuarios).insert(
              UsuariosCompanion.insert(
                id: u.id,
                etiqueta: u.etiqueta,
                authUid: Value(u.authUid),
                creadoEn: u.creadoEn,
                actualizadoEn: u.actualizadoEn,
              ),
            );
      }
    }

    if (contenidoLocal != null) {
      await encolarUpsert(db, 'usuario', canonicoId);
    }
    return apuntados;
  });
}

// ---------------------------------------------------------------------------
// Mapeo local → remoto (snake_case, docs/modelo-de-datos.md). El campo
// `origen` de producto es solo local: no viaja.
// ---------------------------------------------------------------------------

Future<Map<String, dynamic>?> _leerFilaLocal(
  BaseDeDatos db,
  String tabla,
  String id,
) async {
  switch (tabla) {
    case 'usuario':
      final u = await (db.select(db.usuarios)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (u == null) return null;
      return {
        'id': u.id,
        'etiqueta': u.etiqueta,
        'auth_uid': u.authUid,
        'creado_en': u.creadoEn,
        'actualizado_en': u.actualizadoEn,
      };
    case 'articulo':
      final a = await (db.select(db.articulos)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (a == null) return null;
      return {
        'id': a.id,
        'nombre': a.nombre,
        'categoria': a.categoria,
        'unidad_base': a.unidadBase,
        'creado_por': a.creadoPor,
        'creado_en': a.creadoEn,
        'actualizado_en': a.actualizadoEn,
        'borrado_en': a.borradoEn,
      };
    case 'producto':
      final p = await (db.select(db.productos)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (p == null) return null;
      return {
        'id': p.id,
        'codigo_barras': p.codigoBarras,
        'articulo_id': p.articuloId,
        'nombre': p.nombre,
        'marca': p.marca,
        'categoria': p.categoria,
        'tipo': p.tipo,
        'subtipo': p.subtipo,
        'unidad': p.unidad,
        'contenido_neto': p.contenidoNeto,
        'pack': p.pack,
        'notas': p.notas,
        'creado_por': p.creadoPor,
        'creado_en': p.creadoEn,
        'actualizado_en': p.actualizadoEn,
        'borrado_en': p.borradoEn,
      };
    case 'comercio':
      final c = await (db.select(db.comercios)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (c == null) return null;
      return {
        'id': c.id,
        'nombre': c.nombre,
        'tipo': c.tipo,
        'direccion': c.direccion,
        'creado_por': c.creadoPor,
        'creado_en': c.creadoEn,
        'actualizado_en': c.actualizadoEn,
        'borrado_en': c.borradoEn,
      };
    case 'precio':
      final p = await (db.select(db.precios)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (p == null) return null;
      return {
        'id': p.id,
        'producto_id': p.productoId,
        'comercio_id': p.comercioId,
        'precio': p.precio,
        'fecha_toma': p.fechaToma,
        'cargado_por': p.cargadoPor,
        'cargado_en': p.cargadoEn,
      };
    case 'valoracion':
      final v = await (db.select(db.valoraciones)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (v == null) return null;
      return {
        'id': v.id,
        'usuario_id': v.usuarioId,
        'producto_id': v.productoId,
        'gusto': v.gusto,
        'observacion': v.observacion,
        'creado_en': v.creadoEn,
        'actualizado_en': v.actualizadoEn,
      };
  }
  throw ArgumentError.value(tabla, 'tabla', 'tabla fuera del orden de sync');
}

// ---------------------------------------------------------------------------
// Mapeo remoto → companions de drift (con tolerancia a filas incompletas).
// ---------------------------------------------------------------------------

UsuariosCompanion _companionUsuarioDesdeRemota(Map<String, dynamic> fila) =>
    UsuariosCompanion.insert(
      id: fila['id'] as String,
      etiqueta: fila['etiqueta'] as String? ?? '',
      authUid: Value(fila['auth_uid'] as String?),
      creadoEn: fila['creado_en'] as String? ?? cursorInicial,
      actualizadoEn: fila['actualizado_en'] as String? ?? cursorInicial,
    );

UsuariosCompanion _companionUsuarioParaActualizar(Map<String, dynamic> fila) =>
    UsuariosCompanion(
      etiqueta: Value(fila['etiqueta'] as String? ?? ''),
      authUid: Value(fila['auth_uid'] as String?),
      actualizadoEn: Value(fila['actualizado_en'] as String? ?? cursorInicial),
    );

ArticulosCompanion _companionArticuloDesdeRemota(Map<String, dynamic> fila) =>
    ArticulosCompanion.insert(
      id: fila['id'] as String,
      nombre: fila['nombre'] as String? ?? '',
      categoria: Value(fila['categoria'] as String?),
      unidadBase: fila['unidad_base'] as String? ?? 'unidad',
      creadoPor: fila['creado_por'] as String? ?? '',
      creadoEn: fila['creado_en'] as String? ?? cursorInicial,
      actualizadoEn: fila['actualizado_en'] as String? ?? cursorInicial,
      borradoEn: Value(fila['borrado_en'] as String?),
    );

ArticulosCompanion _companionArticuloParaActualizar(Map<String, dynamic> fila) =>
    ArticulosCompanion(
      nombre: Value(fila['nombre'] as String? ?? ''),
      categoria: Value(fila['categoria'] as String?),
      unidadBase: Value(fila['unidad_base'] as String? ?? 'unidad'),
      actualizadoEn: Value(fila['actualizado_en'] as String? ?? cursorInicial),
      borradoEn: Value(fila['borrado_en'] as String?),
    );

ProductosCompanion _companionProductoDesdeRemota(Map<String, dynamic> fila) =>
    ProductosCompanion.insert(
      id: fila['id'] as String,
      codigoBarras: Value(fila['codigo_barras'] as String?),
      articuloId: Value(fila['articulo_id'] as String?),
      nombre: fila['nombre'] as String? ?? '',
      marca: Value(fila['marca'] as String?),
      categoria: Value(fila['categoria'] as String?),
      tipo: Value(fila['tipo'] as String?),
      subtipo: Value(fila['subtipo'] as String?),
      unidad: fila['unidad'] as String? ?? 'unidad',
      contenidoNeto: Value((fila['contenido_neto'] as num?)?.toDouble()),
      // S6 (v0.3.8): filas del servidor sin la clave pack (SQL 0006 aún no
      // aplicado) entran con el default 1.
      pack: Value((fila['pack'] as num?)?.toInt() ?? 1),
      notas: Value(fila['notas'] as String?),
      creadoPor: fila['creado_por'] as String? ?? '',
      creadoEn: fila['creado_en'] as String? ?? cursorInicial,
      actualizadoEn: fila['actualizado_en'] as String? ?? cursorInicial,
      borradoEn: Value(fila['borrado_en'] as String?),
    );

ProductosCompanion _companionProductoParaActualizar(Map<String, dynamic> fila) =>
    ProductosCompanion(
      codigoBarras: Value(fila['codigo_barras'] as String?),
      articuloId: Value(fila['articulo_id'] as String?),
      nombre: Value(fila['nombre'] as String? ?? ''),
      marca: Value(fila['marca'] as String?),
      categoria: Value(fila['categoria'] as String?),
      tipo: Value(fila['tipo'] as String?),
      subtipo: Value(fila['subtipo'] as String?),
      unidad: Value(fila['unidad'] as String? ?? 'unidad'),
      contenidoNeto: Value((fila['contenido_neto'] as num?)?.toDouble()),
      pack: Value((fila['pack'] as num?)?.toInt() ?? 1),
      notas: Value(fila['notas'] as String?),
      actualizadoEn: Value(fila['actualizado_en'] as String? ?? cursorInicial),
      borradoEn: Value(fila['borrado_en'] as String?),
    );

ComerciosCompanion _companionComercioDesdeRemota(Map<String, dynamic> fila) =>
    ComerciosCompanion.insert(
      id: fila['id'] as String,
      nombre: fila['nombre'] as String? ?? '',
      tipo: Value(fila['tipo'] as String?),
      direccion: Value(fila['direccion'] as String?),
      creadoPor: fila['creado_por'] as String? ?? '',
      creadoEn: fila['creado_en'] as String? ?? cursorInicial,
      actualizadoEn: fila['actualizado_en'] as String? ?? cursorInicial,
      borradoEn: Value(fila['borrado_en'] as String?),
    );

ComerciosCompanion _companionComercioParaActualizar(Map<String, dynamic> fila) =>
    ComerciosCompanion(
      nombre: Value(fila['nombre'] as String? ?? ''),
      tipo: Value(fila['tipo'] as String?),
      direccion: Value(fila['direccion'] as String?),
      actualizadoEn: Value(fila['actualizado_en'] as String? ?? cursorInicial),
      borradoEn: Value(fila['borrado_en'] as String?),
    );

PreciosCompanion _companionPrecioDesdeRemota(Map<String, dynamic> fila) =>
    PreciosCompanion.insert(
      id: fila['id'] as String,
      productoId: fila['producto_id'] as String,
      comercioId: fila['comercio_id'] as String,
      precio: (fila['precio'] as num).toDouble(),
      fechaToma: fila['fecha_toma'] as String,
      cargadoPor: fila['cargado_por'] as String? ?? '',
      cargadoEn: fila['cargado_en'] as String,
    );

ValoracionesCompanion _companionValoracionDesdeRemota(Map<String, dynamic> fila) =>
    ValoracionesCompanion.insert(
      id: fila['id'] as String,
      usuarioId: fila['usuario_id'] as String,
      productoId: fila['producto_id'] as String,
      gusto: Value(fila['gusto'] as String?),
      observacion: Value(fila['observacion'] as String?),
      creadoEn: fila['creado_en'] as String? ?? cursorInicial,
      actualizadoEn: fila['actualizado_en'] as String? ?? cursorInicial,
    );

ValoracionesCompanion _companionValoracionParaActualizar(
        Map<String, dynamic> fila) =>
    ValoracionesCompanion(
      gusto: Value(fila['gusto'] as String?),
      observacion: Value(fila['observacion'] as String?),
      actualizadoEn: Value(fila['actualizado_en'] as String? ?? cursorInicial),
    );
