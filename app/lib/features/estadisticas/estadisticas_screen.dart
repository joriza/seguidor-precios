import 'package:flutter/material.dart';

import '../../data/local/base_de_datos.dart';
import 'estadisticas.dart';

/// T4 (v0.3.21, S6): vista de resumen por jerarquía — agrupa los productos
/// por categoria / categoria+tipo / categoria+tipo+subtipo, con cantidad y
/// último precio conocido por grupo. Consulta con customSelect (sin
/// migraciones); los productos sin tipo/subtipo quedan bajo la categoria
/// sola (S7). Filas densas de 1 línea, patrón v0.3.16.

/// Trae los productos sin baja con su último precio conocido (la toma más
/// reciente por fecha; desempate por cargado_en).
Future<List<FilaProductoEstadistica>> filasJerarquia(BaseDeDatos db) async {
  final filas = await db.customSelect(
    'SELECT p.id AS id, p.categoria AS categoria, p.tipo AS tipo, '
    'p.subtipo AS subtipo, '
    '(SELECT pr.precio FROM precios pr WHERE pr.producto_id = p.id '
    ' ORDER BY pr.fecha_toma DESC, pr.cargado_en DESC LIMIT 1) '
    '   AS ultimo_precio, '
    '(SELECT pr.fecha_toma FROM precios pr WHERE pr.producto_id = p.id '
    ' ORDER BY pr.fecha_toma DESC, pr.cargado_en DESC LIMIT 1) '
    '   AS ultima_fecha '
    'FROM productos p WHERE p.borrado_en IS NULL',
    readsFrom: {db.productos, db.precios},
  ).get();
  return <FilaProductoEstadistica>[
    for (final fila in filas)
      FilaProductoEstadistica(
        id: fila.read<String>('id'),
        categoria: fila.readNullable<String>('categoria'),
        tipo: fila.readNullable<String>('tipo'),
        subtipo: fila.readNullable<String>('subtipo'),
        ultimoPrecio: fila.readNullable<double>('ultimo_precio'),
        ultimaFecha: fila.readNullable<String>('ultima_fecha'),
      ),
  ];
}

/// Subtítulo de una línea por grupo: cantidad + último precio + fecha.
String _subtitulo(GrupoEstadistica g) {
  final List<String> partes = <String>['${g.cantidad} producto(s)'];
  if (g.ultimoPrecio != null) {
    partes.add('\$${_formatoPrecio(g.ultimoPrecio!)}');
  }
  if (g.ultimaFecha != null) partes.add(g.ultimaFecha!);
  return partes.join(' · ');
}

String _formatoPrecio(double precio) {
  final String s = precio.toStringAsFixed(2);
  return s.endsWith('.00') ? precio.toStringAsFixed(0) : s;
}

class EstadisticasScreen extends StatefulWidget {
  const EstadisticasScreen({super.key, required this.baseDeDatos});

  final BaseDeDatos baseDeDatos;

  @override
  State<EstadisticasScreen> createState() => _EstadisticasScreenState();
}

class _EstadisticasScreenState extends State<EstadisticasScreen> {
  List<FilaProductoEstadistica> _filas = <FilaProductoEstadistica>[];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final filas = await filasJerarquia(widget.baseDeDatos);
    if (!mounted) return;
    setState(() {
      _filas = filas;
      _cargando = false;
    });
  }

  Widget _seccion(String titulo, NivelJerarquia nivel) {
    final grupos = estadisticasJerarquia(_filas, nivel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(titulo, style: Theme.of(context).textTheme.titleSmall),
        ),
        const Divider(height: 1),
        for (final GrupoEstadistica g in grupos)
          ListTile(
            dense: true,
            title: Text(g.etiqueta),
            subtitle: Text(_subtitulo(g)),
          ),
        if (grupos.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('Sin productos'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }
    return ListView(
      children: <Widget>[
        _seccion('Por categoría', NivelJerarquia.categoria),
        _seccion('Por categoría + tipo', NivelJerarquia.categoriaTipo),
        _seccion('Completa (categoría · tipo · subtipo)',
            NivelJerarquia.completo),
        const SizedBox(height: 16),
      ],
    );
  }
}
