// T4 (v0.3.21, S6): motor de estadísticas por jerarquía categoria /
// categoria+tipo / categoria+tipo+subtipo. Función pura:
// recibe filas de producto (con su último precio conocido) y devuelve
// grupos con cantidad y última toma. Los productos sin tipo/subtipo
// quedan agrupados bajo la categoria sola (S7: no inventar datos).

library;

enum NivelJerarquia {
  /// Solo categoria.
  categoria,

  /// categoria + tipo (sin tipo: bajo la categoria sola).
  categoriaTipo,

  /// Jerarquía completa: categoria + tipo + subtipo.
  completo,
}

/// Una fila de producto ya enriquecida con su último precio conocido.
class FilaProductoEstadistica {
  const FilaProductoEstadistica({
    required this.id,
    this.categoria,
    this.tipo,
    this.subtipo,
    this.ultimoPrecio,
    this.ultimaFecha,
  });

  final String id;
  final String? categoria;
  final String? tipo;
  final String? subtipo;

  /// Último precio conocido del producto (null si nunca tuvo tomas).
  final double? ultimoPrecio;

  /// Fecha de esa última toma (ISO-8601, "YYYY-MM-DD").
  final String? ultimaFecha;
}

/// Un grupo de la jerarquía: etiqueta encadenada + cantidad + última toma.
class GrupoEstadistica {
  const GrupoEstadistica({
    required this.etiqueta,
    required this.cantidad,
    this.ultimoPrecio,
    this.ultimaFecha,
  });

  /// Etiqueta visible: campos presentes unidos con ' · '; «(sin categoría)»
  /// si el producto no tiene categoria.
  final String etiqueta;
  final int cantidad;

  /// Precio de la última toma del grupo (el más reciente entre sus
  /// productos; null si ninguno tiene tomas).
  final double? ultimoPrecio;
  final String? ultimaFecha;
}

String? _limpiar(String? v) {
  final String t = (v ?? '').trim();
  return t.isEmpty ? null : t;
}

/// Agrupa los productos según [nivel] y devuelve los grupos ordenados por
/// etiqueta. El último precio del grupo es el de la toma más reciente
/// (comparación lexicográfica de fechas ISO-8601, suficiente para el
/// formato "YYYY-MM-DD").
List<GrupoEstadistica> estadisticasJerarquia(
  List<FilaProductoEstadistica> productos,
  NivelJerarquia nivel,
) {
  final Map<String, List<FilaProductoEstadistica>> grupos =
      <String, List<FilaProductoEstadistica>>{};
  for (final FilaProductoEstadistica p in productos) {
    final String? c = _limpiar(p.categoria);
    final String? t =
        nivel == NivelJerarquia.categoria ? null : _limpiar(p.tipo);
    final String? s =
        nivel == NivelJerarquia.completo ? _limpiar(p.subtipo) : null;
    final List<String> partes = [
      ?c,
      ?t,
      ?s,
    ];
    final String clave = partes.isEmpty ? '(sin categoría)' : partes.join(' · ');
    grupos.putIfAbsent(clave, () => <FilaProductoEstadistica>[]).add(p);
  }

  final List<GrupoEstadistica> resultado = <GrupoEstadistica>[];
  for (final MapEntry<String, List<FilaProductoEstadistica>> e
      in grupos.entries) {
    FilaProductoEstadistica? ultima;
    for (final FilaProductoEstadistica p in e.value) {
      if (p.ultimaFecha == null) continue;
      if (ultima == null ||
          ultima.ultimaFecha!.compareTo(p.ultimaFecha!) < 0) {
        ultima = p;
      }
    }
    resultado.add(GrupoEstadistica(
      etiqueta: e.key,
      cantidad: e.value.length,
      ultimoPrecio: ultima?.ultimoPrecio,
      ultimaFecha: ultima?.ultimaFecha,
    ));
  }
  resultado.sort((a, b) => a.etiqueta.compareTo(b.etiqueta));
  return resultado;
}
