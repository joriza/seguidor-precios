import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/codigo_interno.dart';
import '../../data/enriquecimiento.dart';
import '../../data/local/base_de_datos.dart';
import '../../data/local/normalizacion.dart';
import '../../data/clasificacion.dart' show normalizarParaComparar;
import '../../data/productos.dart';
import '../../data/valoraciones.dart';
import '../precios/producto_comparacion_screen.dart';
import '../sync/red.dart';

/// S5 (R1/R7/R11): alta y edición de producto.
///
/// v0.3.5 (S1/S6): en el alta, código vacío = se asigna un código interno
/// `S-<TOK>-<NNNN>` único por construcción (TOK de la instalación).
///
/// Campos: código (opcional, editable), nombre (obligatorio), marca,
/// unidad de venta, contenido neto (vacío = 1 para granel, AD-014),
/// unidades por pack (v0.3.8, S5: default 1, entero ≥ 1), categoría,
/// tipo, subtipo (T3, v0.3.21: opcionales, con sugerencias y dedup de
/// combinación) y artículo (opcional).
class ProductoFormScreen extends StatefulWidget {
  const ProductoFormScreen({
    super.key,
    required this.baseDeDatos,
    this.producto,
    this.codigoBarrasInicial,
    this.datosIniciales,
    this.tokInterno,
    this.alGuardar,
    this.enriquecimiento,
  });

  final BaseDeDatos baseDeDatos;
  final Producto? producto;
  final String? codigoBarrasInicial;

  /// T5 (S3): datos precargados desde Open Food Facts al crear un producto
  /// nuevo. Solo aplican al alta (la edición manda) y el usuario siempre
  /// confirma antes de guardar.
  final DatosEnriquecidos? datosIniciales;

  /// S1 (v0.3.5): TOK del código interno inyectable (pruebas); null = el
  /// archivo real de la instalación (patrón del archivo de sesión).
  final Future<String> Function()? tokInterno;

  final void Function(Producto producto)? alGuardar;

  /// v0.3.11 (S3): servicio de enriquecimiento inyectable — el escáner pasa
  /// el SUYO al abrir «Editar datos». Si no viene, el estado crea el cliente
  /// OFF por defecto (con el gate de conectividad de red.dart) la primera
  /// vez que se necesita: el botón funciona desde cualquier punto de
  /// entrada. Las pruebas inyectan fakes (sin red real).
  final ServicioEnriquecimiento? enriquecimiento;

  @override
  State<ProductoFormScreen> createState() => _ProductoFormScreenState();
}

class _ProductoFormScreenState extends State<ProductoFormScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _codigo;
  late final TextEditingController _nombre;
  late final TextEditingController _marca;
  late final TextEditingController _contenido;
  late final TextEditingController _pack;
  late final TextEditingController _categoria;
  // T3 (v0.3.21, S4): tipo y subtipo — campos opcionales con sugerencias de
  // los valores ya usados en la base (mismo espíritu del diccionario
  // canónico de v0.3.17).
  late final TextEditingController _tipo;
  late final TextEditingController _subtipo;
  late String _unidad;
  String? _articuloId;
  List<Articulo> _articulos = <Articulo>[];
  bool _guardando = false;
  String? _error;

  /// v0.3.11 (S3): servicio de enriquecimiento; lazy, igual que el del
  /// escáner, para no construir el cliente OFF salvo que se use.
  late final ServicioEnriquecimiento _enriquecimiento =
      widget.enriquecimiento ??
          ServicioEnriquecimientoOFF(hayConexion: hayConexionParaConsulta);

  /// v0.3.11 (S2): estado del botón «Completar desde OFF».
  bool _consultandoOFF = false;
  String? _mensajeOFF;

  /// v0.3.11 (S2): la unidad se aplica también al dropdown visible (el
  /// DropdownButtonFormField guarda su propio estado tras el initialValue;
  /// su State concreto es privado, así que se usa el FormFieldState público
  /// y su didChange).
  final GlobalKey<FormFieldState<String>> _unidadKey =
      GlobalKey<FormFieldState<String>>();

  /// v0.3.10 (S1/S2): detección temprana de EAN duplicado — sólo modo
  /// alta. La edición nunca muestra el aviso (S3).
  Producto? _duplicado;
  Timer? _debounceCodigo;

  /// T3 (v0.3.21, S4): valores distintos ya usados de tipo/subtipo en la
  /// base local, para el autocompletado de los campos nuevos.
  List<String> _tiposSugeridos = <String>[];
  List<String> _subtiposSugeridos = <String>[];

  /// T3 (v0.3.21, S4): dedup de combinación EXACTA categoria+tipo+subtipo
  /// (mismo patrón del aviso EAN duplicado de v0.3.10). Sólo se verifica
  /// cuando los 3 campos están completos.
  Producto? _duplicadoCombinacion;
  Timer? _debounceCombinacion;
  bool _ignorarDuplicadoCombinacion = false;
  String? _combinacionVerificada;

  /// T3: nodos de foco para los RawAutocomplete de tipo/subtipo.
  final FocusNode _focoTipo = FocusNode();
  final FocusNode _focoSubtipo = FocusNode();

  /// «Cargar de todos modos»: cierra el aviso; cambiar el código lo
  /// re-activa. El error UNIQUE de guardado sigue de red de seguridad.
  bool _ignorarDuplicado = false;

  /// Último código cuyo lookup ya se hizo (evita re-consultas del mismo
  /// contenido); cambiar el texto vuelve a disparar el lookup.
  String? _codigoVerificado;

  /// v0.1.5: valoración personal — neutro por defecto.
  String _gusto = 'neutro';
  final TextEditingController _observacion = TextEditingController();

  bool get _esEdicion => widget.producto != null;

  /// v0.3.11 (S1): el botón «Completar desde OFF» sólo aparece en EDICIÓN
  /// con código no vacío que no sea interno `S-*` (los internos nunca
  /// consultan OFF, S3 de v0.3.5). En el alta no aparece (ya existe la
  /// precarga del escáner).
  bool get _puedeCompletarOFF {
    if (!_esEdicion) return false;
    final String codigo = _codigo.text.trim();
    if (codigo.isEmpty) return false;
    return !codigo.startsWith('S-');
  }

  @override
  void initState() {
    super.initState();
    _codigo = TextEditingController(
      text: widget.producto?.codigoBarras ?? widget.codigoBarrasInicial ?? '',
    );
    _nombre = TextEditingController(
      text: widget.producto?.nombre ?? widget.datosIniciales?.nombre ?? '',
    );
    _marca = TextEditingController(
      text: widget.producto?.marca ?? widget.datosIniciales?.marca ?? '',
    );
    _contenido = TextEditingController(
      text: widget.producto?.contenidoNeto?.toString() ??
          widget.datosIniciales?.contenidoNeto?.toString() ??
          '',
    );
    // S5 (v0.3.8): default 1. v0.3.15 (S7): un multipack de OFF
    // («2 x 475 ml») precarga el pack sólo en el alta, cuando el campo
    // arranca en su default 1 — regla fill-only-empty v0.3.11; en la
    // edición manda el producto guardado.
    _pack = TextEditingController(
      text: widget.producto?.pack.toString() ??
          (widget.datosIniciales?.pack?.toString() ?? '1'),
    );
    // S1 (v0.3.9): la categoría cruda de OFF precarga el campo en el alta;
    // en la edición manda el producto guardado. El usuario confirma antes
    // de guardar (S3): la fila se crea/recién se cambia al guardar.
    _categoria = TextEditingController(
      text: widget.producto?.categoria ??
          widget.datosIniciales?.categorias ??
          '',
    );
    // T3 (v0.3.21, S4/S7): el tipo/subtipo vienen del producto guardado;
    // OFF no trae fuente para estos campos (S7: no inventar datos).
    _tipo = TextEditingController(text: widget.producto?.tipo ?? '');
    _subtipo = TextEditingController(text: widget.producto?.subtipo ?? '');
    _unidad =
        widget.producto?.unidad ?? widget.datosIniciales?.unidad ?? 'unidad';
    _articuloId = widget.producto?.articuloId;
    _cargarArticulos();
    _cargarSugerencias();
    if (_esEdicion) {
      _cargarValoracion();
    } else if ((widget.producto?.codigoBarras ??
                widget.codigoBarrasInicial ??
                '')
            .isNotEmpty) {
      // v0.3.10 (S1): al abrir el formulario en alta con un código (del
      // escáner o del ingreso manual), se verifica temprano contra la base
      // local. postFrame: el setState necesita el árbol montado.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _verificarDuplicado();
      });
    }
  }

  @override
  void dispose() {
    _debounceCodigo?.cancel();
    _debounceCombinacion?.cancel();
    _codigo.dispose();
    _nombre.dispose();
    _marca.dispose();
    _contenido.dispose();
    _pack.dispose();
    _categoria.dispose();
    _tipo.dispose();
    _subtipo.dispose();
    _focoTipo.dispose();
    _focoSubtipo.dispose();
    _observacion.dispose();
    super.dispose();
  }

  /// Carga la valoración personal existente del producto (solo edición).
  Future<void> _cargarValoracion() async {
    final valoracion =
        await valoracionDe(widget.baseDeDatos, widget.producto!.id);
    if (!mounted || valoracion == null) return;
    setState(() {
      _gusto = valoracion.gusto ?? 'neutro';
      _observacion.text = valoracion.observacion ?? '';
    });
  }

  Future<void> _cargarArticulos() async {
    final lista = await (widget.baseDeDatos.select(widget.baseDeDatos.articulos)
          ..where((t) => t.borradoEn.isNull()))
        .get();
    if (mounted) setState(() => _articulos = lista);
  }

  /// v0.3.10 (S1): re-chequeo con debounce al editar el campo código (sólo
  /// modo alta). Cambiar el código re-activa el aviso.
  void _onCodigoCambio(String texto) {
    if (_esEdicion) {
      // v0.3.11 (S1): refresca la visibilidad del botón OFF al editar el
      // código (el aviso de duplicado sigue siendo sólo del alta).
      setState(() {});
      return;
    }
    _ignorarDuplicado = false;
    _debounceCodigo?.cancel();
    _debounceCodigo =
        Timer(const Duration(milliseconds: 500), _verificarDuplicado);
  }

  /// v0.3.10 (S1/S3): lookup local (milisegundos, sin red) —
  /// codigoBarras == codigo AND borradoEn IS NULL AND id != fila propia.
  /// Sólo modo alta; sin coincidencia no aparece nada.
  Future<void> _verificarDuplicado() async {
    final String codigo = _codigo.text.trim();
    if (_esEdicion || codigo.isEmpty) {
      if (mounted && _duplicado != null) {
        setState(() => _duplicado = null);
      }
      return;
    }
    if (codigo == _codigoVerificado) return; // ya verificado
    final Producto? existente = await (widget.baseDeDatos
            .select(widget.baseDeDatos.productos)
          ..where((t) => t.codigoBarras.equals(codigo))
          ..where((t) => t.borradoEn.isNull())
          ..where((t) => t.id.isNotIn(<String>[
              if (widget.producto != null) widget.producto!.id,
            ])))
        .getSingleOrNull();
    if (!mounted || codigo != _codigo.text.trim()) return;
    _codigoVerificado = codigo;
    setState(() => _duplicado = existente);
  }

  Future<void> _cargarSugerencias() async {
    // T3 (v0.3.21, S4): valores distinct ya usados (no borrados, no vacíos)
    // para alimentar el autocompletado de tipo y subtipo.
    final filas = await (widget.baseDeDatos.select(widget.baseDeDatos.productos)
          ..where((t) => t.borradoEn.isNull()))
        .get();
    final Set<String> tipos = <String>{
      for (final p in filas)
        if (p.tipo != null && p.tipo!.trim().isNotEmpty) p.tipo!.trim(),
    };
    final Set<String> subtipos = <String>{
      for (final p in filas)
        if (p.subtipo != null && p.subtipo!.trim().isNotEmpty)
          p.subtipo!.trim(),
    };
    if (!mounted) return;
    setState(() {
      _tiposSugeridos = tipos.toList()..sort();
      _subtiposSugeridos = subtipos.toList()..sort();
    });
  }

  /// T3 (v0.3.21, S4): re-chequeo con debounce al editar cualquiera de los
  /// 3 campos de la jerarquía. Cambiar el texto re-activa el aviso.
  void _onJerarquiaCambio() {
    _ignorarDuplicadoCombinacion = false;
    _debounceCombinacion?.cancel();
    _debounceCombinacion =
        Timer(const Duration(milliseconds: 500), _verificarDuplicadoCombinacion);
  }

  /// T3 (v0.3.21, S4): dedup de combinación EXACTA categoria+tipo+subtipo,
  /// insensible a mayúsculas/acentos (mismo criterio del resto del repo).
  /// Sólo avisa cuando los 3 campos están completos y el coincidente tiene
  /// un EAN distinto (o el form no tiene EAN): si el EAN coincide, el
  /// aviso de EAN duplicado de v0.3.10 ya cubre el caso.
  Future<void> _verificarDuplicadoCombinacion() async {
    final String categoria = _categoria.text.trim();
    final String tipo = _tipo.text.trim();
    final String subtipo = _subtipo.text.trim();
    final String codigo = _codigo.text.trim();
    final String clave = '$categoria|$tipo|$subtipo|$codigo';
    if (categoria.isEmpty || tipo.isEmpty || subtipo.isEmpty) {
      if (mounted && _duplicadoCombinacion != null) {
        setState(() => _duplicadoCombinacion = null);
      }
      return;
    }
    if (clave == _combinacionVerificada) return; // ya verificado
    final candidatos = await (widget.baseDeDatos
            .select(widget.baseDeDatos.productos)
          ..where((t) => t.borradoEn.isNull())
          ..where((t) => t.id.isNotIn(<String>[
              if (widget.producto != null) widget.producto!.id,
            ])))
        .get();
    if (!mounted) return;
    if (clave !=
        '${_categoria.text.trim()}|${_tipo.text.trim()}|'
        '${_subtipo.text.trim()}|${_codigo.text.trim()}') {
      return; // el texto cambió mientras se consultaba
    }
    _combinacionVerificada = clave;
    Producto? coincidente;
    for (final p in candidatos) {
      final bool misma =
          normalizarParaComparar(p.categoria) == normalizarParaComparar(categoria) &&
              normalizarParaComparar(p.tipo) == normalizarParaComparar(tipo) &&
              normalizarParaComparar(p.subtipo) ==
                  normalizarParaComparar(subtipo);
      if (!misma) continue;
      // EAN igual → ya avisa el dedup de EAN (v0.3.10); no duplicar aviso.
      if (codigo.isNotEmpty && p.codigoBarras == codigo) continue;
      coincidente = p;
      break;
    }
    setState(() => _duplicadoCombinacion = coincidente);
  }

  /// T3 (v0.3.21, S4): abre la comparación del producto coincidente por
  /// combinación (mismo patrón que el EAN duplicado de v0.3.10).
  void _irAlProductoCombinacion() {
    final Producto existente = _duplicadoCombinacion!;
    final NavigatorState nav = Navigator.of(context);
    nav.pop();
    nav.push(MaterialPageRoute<void>(
      builder: (BuildContext contexto) => ProductoComparacionScreen(
        baseDeDatos: widget.baseDeDatos,
        producto: existente,
      ),
    ));
  }

  /// v0.3.10 (S2): cierra el formulario y abre la comparación del producto
  /// existente. El navigator se captura antes del pop (el context del
  /// formulario queda desmontado).
  void _irAlProductoExistente() {
    final Producto existente = _duplicado!;
    final NavigatorState nav = Navigator.of(context);
    nav.pop();
    nav.push(MaterialPageRoute<void>(
      builder: (BuildContext contexto) => ProductoComparacionScreen(
        baseDeDatos: widget.baseDeDatos,
        producto: existente,
      ),
    ));
  }

  /// v0.3.11 (S2): consulta OFF para el código del producto y completa
  /// SOLO los campos vacíos. Nunca guarda solo: el usuario confirma con
  /// «Guardar cambios». Error o sin datos → mensaje en español sin
  /// bloquear (v0.3.14: el resultado del puerto es honesto — la conducta
  /// del formulario no cambia); el botón queda disponible para reintentar.
  Future<void> _completarDesdeOFF() async {
    if (_consultandoOFF || !_puedeCompletarOFF) return;
    final String codigo = _codigo.text.trim();
    setState(() {
      _consultandoOFF = true;
      _mensajeOFF = null;
    });
    final ResultadoEnriquecimiento resultado;
    try {
      resultado = await _enriquecimiento.consultarConResultado(codigo);
    } catch (_) {
      // El puerto no lanza; defensa extra ante fakes defectuosos:
      // mensaje sin bloquear.
      if (!mounted) return;
      setState(() {
        _consultandoOFF = false;
        _mensajeOFF = 'Sin conexión: no se pudo consultar Open Food Facts.';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _consultandoOFF = false;
      switch (resultado) {
        case ResultadoDatos(:final datos):
          _aplicarEnriquecimiento(datos);
        case ResultadoNoEncontrado():
          _mensajeOFF = 'Open Food Facts no trajo datos para este código.';
        case ResultadoErrorConectividad():
          _mensajeOFF = 'Sin conexión: no se pudo consultar Open Food Facts.';
        case ResultadoErrorServidor():
          // v0.3.15 (S6): OFF no respondió ≠ falta de conexión — mensaje
          // propio, alineado con el advisory del verificador v0.3.14.
          _mensajeOFF = 'Open Food no respondió. Reintentá más tarde.';
      }
    });
  }

  /// v0.3.11 (S2): nunca pisa datos cargados — sólo controladores vacíos.
  /// La unidad entra sólo si el valor de OFF es una unidad de venta
  /// aceptada y el campo sigue en el default «unidad» (el equivalente de
  /// vacío en el dropdown). El pack (v0.3.15 S7, multipack de OFF) sólo
  /// completa el campo si sigue en su default 1 — fill-only-empty
  /// v0.3.11; nunca pisa lo que cargó el usuario. Nada escribe en la
  /// base: el usuario confirma con «Guardar cambios».
  void _aplicarEnriquecimiento(DatosEnriquecidos datos) {
    if (_nombre.text.trim().isEmpty) {
      _nombre.text = datos.nombre;
    }
    if (_marca.text.trim().isEmpty && datos.marca != null) {
      _marca.text = datos.marca!;
    }
    if (_contenido.text.trim().isEmpty && datos.contenidoNeto != null) {
      _contenido.text = datos.contenidoNeto.toString();
    }
    if (datos.unidad != null &&
        unidadesDeVenta.contains(datos.unidad) &&
        _unidad == 'unidad') {
      _unidad = datos.unidad!;
      _unidadKey.currentState?.didChange(_unidad);
    }
    if (datos.categorias != null && _categoria.text.trim().isEmpty) {
      _categoria.text = datos.categorias!;
    }
    // v0.3.15 (S7): el pack de OFF (multipack) sólo completa el campo si
    // sigue en su default 1 (vacío cuenta como 1); nunca pisa al usuario.
    final int packActual = int.tryParse(_pack.text.trim()) ?? 1;
    if (datos.pack != null && packActual == 1) {
      _pack.text = datos.pack.toString();
    }
  }

  double? _contenidoNetoNormalizado() {
    final texto = _contenido.text.trim();
    if (texto.isEmpty) return null;
    final valor = double.tryParse(texto.replaceAll(',', '.'));
    if (valor == null || valor <= 0) return null;
    return (valor * 100).roundToDouble() / 100;
  }

  /// S5 (v0.3.8): unidades por pack — vacío = 1 (el validador garantiza
  /// que lo ingresado sea un entero ≥ 1).
  int _packNormalizado() {
    final texto = _pack.text.trim();
    if (texto.isEmpty) return 1;
    return int.parse(texto);
  }

  Future<void> _guardar() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _guardando = true;
      _error = null;
    });

    final codigo = _codigo.text.trim();
    final nombre = _nombre.text.trim();
    final marca = _marca.text.trim();
    final categoria = _categoria.text.trim();
    final tipo = _tipo.text.trim();
    final subtipo = _subtipo.text.trim();
    final neto = _contenidoNetoNormalizado();
    final pack = _packNormalizado();

    try {
      // S1 (v0.3.5): alta sin código → se asigna el próximo código interno
      // S-<TOK>-<NNNN> de esta instalación. La edición mantiene su contrato
      // de siempre: vacío = quita el código.
      String? codigoBarras = codigo.isEmpty ? null : codigo;
      if (!_esEdicion && codigo.isEmpty) {
        final String tok = await (widget.tokInterno ?? tokDeInstalacion)();
        codigoBarras =
            await proximoCodigoInterno(widget.baseDeDatos, tok: tok);
      }

      // T4: la escritura es local y queda encolada para la sync (regla de
      // sync 2). Si el código de barras ya existe localmente, el insert
      // lanza y se muestra el error de siempre.
      final Producto guardado = _esEdicion
          ? await editarProducto(
              widget.baseDeDatos,
              widget.producto!.id,
              codigoBarras: codigoBarras,
              nombre: nombre,
              marca: marca.isEmpty ? null : marca,
              unidad: _unidad,
              contenidoNeto: neto,
              pack: pack,
              categoria: categoria.isEmpty ? null : categoria,
              tipo: tipo.isEmpty ? null : tipo,
              subtipo: subtipo.isEmpty ? null : subtipo,
              articuloId: _articuloId,
            )
          : await altaProducto(
              widget.baseDeDatos,
              nombre: nombre,
              codigoBarras: codigoBarras,
              marca: marca.isEmpty ? null : marca,
              unidad: _unidad,
              contenidoNeto: neto,
              pack: pack,
              categoria: categoria.isEmpty ? null : categoria,
              tipo: tipo.isEmpty ? null : tipo,
              subtipo: subtipo.isEmpty ? null : subtipo,
              articuloId: _articuloId,
            );
      await guardarValoracion(
        widget.baseDeDatos,
        guardado.id,
        gusto: _gusto == 'neutro' ? null : _gusto,
        observacion: _observacion.text.trim().isEmpty
            ? null
            : _observacion.text.trim(),
      );
      widget.alGuardar?.call(guardado);
      if (mounted) Navigator.of(context).pop(guardado);
    } catch (_) {
      if (mounted) {
        setState(() {
          _guardando = false;
          _error =
              'No se pudo guardar. ¿El código de barras ya existe en otro producto?';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_esEdicion ? 'Editar producto' : 'Nuevo producto'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
        children: <Widget>[
          // v0.3.10 (S1/S2/S3): aviso temprano de EAN duplicado. Sólo alta;
          // «Cargar de todos modos» lo cierra y el error UNIQUE del guardado
          // sigue de red de seguridad.
          if (_duplicado != null &&
              !_ignorarDuplicado &&
              !_esEdicion) ...<Widget>[
            Card(
              key: const ValueKey('aviso-duplicado'),
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Ese código ya existe: «${_duplicado!.nombre}». '
                          '¿Seguro que querés cargar otro igual?',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        TextButton(
                          key: const ValueKey('btn-ir-producto'),
                          onPressed: _irAlProductoExistente,
                          child: const Text('Ir al producto existente'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          key: const ValueKey('btn-cargar-igual'),
                          onPressed: () =>
                              setState(() => _ignorarDuplicado = true),
                          child: const Text('Cargar de todos modos'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_duplicadoCombinacion != null &&
              !_ignorarDuplicadoCombinacion) ...<Widget>[
            Card(
              key: const ValueKey('aviso-duplicado-combinacion'),
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Ya existe un producto con la misma categoría, tipo y '
                          'subtipo: «${_duplicadoCombinacion!.nombre}». '
                          '¿Seguro que querés cargar otro igual?',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        TextButton(
                          key: const ValueKey('btn-ir-producto-combinacion'),
                          onPressed: _irAlProductoCombinacion,
                          child: const Text('Ir al producto existente'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          key: const ValueKey('btn-cargar-combinacion'),
                          onPressed: () => setState(
                              () => _ignorarDuplicadoCombinacion = true),
                          child: const Text('Cargar de todos modos'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (widget.datosIniciales != null) ...<Widget>[
            Text(
              'Datos precargados desde Open Food Facts — revisalos y confirmá antes de guardar.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
          ],
          TextFormField(
              key: const ValueKey('campo-codigo'),
              controller: _codigo,
              keyboardType: TextInputType.number,
              // v0.3.10 (S1): re-chequeo con debounce al editar el código.
              onChanged: _onCodigoCambio,
              decoration: InputDecoration(
                labelText: 'Código de barras (opcional)',
                hintText: 'Ej.: 7790001001001',
                helperText: _esEdicion
                    ? null
                    : 'Vacío = se asigna un código interno (S-AB-0001)',
              ),
              validator: (String? v) {
                final t = v?.trim() ?? '';
                if (t.isEmpty) return null;
                return RegExp(r'^\d{8,13}$').hasMatch(t)
                    ? null
                    : 'Solo dígitos (8 a 13)';
              },
            ),
            // v0.3.11 (S1/S2): «Completar desde OFF» — sólo edición con
            // código no interno. Completa SOLO los vacíos y nunca guarda
            // solo: el usuario confirma con «Guardar cambios» (S2).
            if (_puedeCompletarOFF) ...<Widget>[
              const SizedBox(height: 8),
              FilledButton.tonal(
                key: const ValueKey('btn-completar-off'),
                onPressed: _consultandoOFF ? null : _completarDesdeOFF,
                child: Text(_consultandoOFF
                    ? 'Consultando Open Food Facts…'
                    : 'Completar desde OFF'),
              ),
              if (_mensajeOFF != null) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  _mensajeOFF!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _nombre,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nombre del producto *',
                helperText: 'Vacío = se arma con categoría · tipo · subtipo',
              ),
              // T3 (v0.3.21, S4/S3): con jerarquía cargada el nombre puede
              // quedar vacío — se encadena solo (T2). Sin jerarquía sigue
              // siendo obligatorio.
              validator: (String? v) {
                if (v != null && v.trim().isNotEmpty) return null;
                final bool hayJerarquia = _categoria.text.trim().isNotEmpty ||
                    _tipo.text.trim().isNotEmpty ||
                    _subtipo.text.trim().isNotEmpty;
                return hayJerarquia
                    ? null
                    : 'Ingresá el nombre';
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _marca,
              textCapitalization: TextCapitalization.words,
              decoration:
                  const InputDecoration(labelText: 'Marca (opcional)'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: _unidadKey,
              initialValue: _unidad,
              decoration:
                  const InputDecoration(labelText: 'Unidad de venta *'),
              items: <DropdownMenuItem<String>>[
                for (final String u in unidadesDeVenta)
                  DropdownMenuItem<String>(value: u, child: Text(u)),
              ],
              onChanged: (String? u) => setState(() => _unidad = u ?? 'unidad'),
              validator: (String? u) =>
                  (u == null || u.isEmpty) ? 'Elegí la unidad' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _contenido,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Contenido neto (opcional)',
                helperText: 'Vacío = 1 si es a granel (kg/L/m/unidad) — AD-014',
              ),
              validator: (String? v) {
                final t = v?.trim() ?? '';
                if (t.isEmpty) return null;
                final n = double.tryParse(t.replaceAll(',', '.'));
                if (n == null) return 'Número inválido';
                if (n <= 0) return 'Debe ser mayor a 0';
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _pack,
              keyboardType: TextInputType.number,
              // S5 (v0.3.8): el pack es cuántas unidades del contenido neto
              // trae la presentación; solo sirve para normalizar el precio.
              decoration: const InputDecoration(
                labelText: 'Unidades por pack',
                helperText:
                    'Cuántas unidades trae la presentación. Precio '
                    'normalizado = precio ÷ (pack × contenido por unidad). '
                    'Default: 1.',
              ),
              validator: (String? v) {
                final t = v?.trim() ?? '';
                if (t.isEmpty) return null; // vacío = 1
                final n = int.tryParse(t);
                if (n == null) return 'Ingresá un número entero';
                if (n < 1) return 'Debe ser 1 o más';
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('campo-categoria'),
              controller: _categoria,
              textCapitalization: TextCapitalization.words,
              decoration:
                  const InputDecoration(labelText: 'Categoría (opcional)'),
              onChanged: (_) => _onJerarquiaCambio(),
            ),
            const SizedBox(height: 12),
            // T3 (v0.3.21, S4): tipo y subtipo con autocompletado de los
            // valores ya usados en la base (mismo espíritu del diccionario
            // canónico de v0.3.17). Opcionales: vacíos quedan null.
            RawAutocomplete<String>(
              key: const ValueKey('autocomplete-tipo'),
              textEditingController: _tipo,
              focusNode: _focoTipo,
              displayStringForOption: (String o) => o,
              optionsBuilder: (TextEditingValue valor) {
                final String t =
                    normalizarParaComparar(valor.text).trim();
                if (t.isEmpty) return const Iterable<String>.empty();
                return _tiposSugeridos.where((String o) =>
                    normalizarParaComparar(o).contains(t));
              },
              fieldViewBuilder: (
                BuildContext contexto,
                TextEditingController controlador,
                FocusNode foco,
                VoidCallback onFieldSubmitted,
              ) =>
                  TextFormField(
                key: const ValueKey('campo-tipo'),
                controller: controlador,
                focusNode: foco,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Tipo (opcional)',
                  helperText: 'Ej.: light — con sugerencias de los ya usados',
                ),
                onChanged: (_) => _onJerarquiaCambio(),
                onFieldSubmitted: (_) => onFieldSubmitted(),
              ),
              optionsViewBuilder: (
                BuildContext contexto,
                AutocompleteOnSelected<String> onSelected,
                Iterable<String> opciones,
              ) =>
                  Align(
                alignment: Alignment.topLeft,
                child: Material(
                  elevation: 4,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: ListView(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final String opcion in opciones)
                          ListTile(
                            dense: true,
                            title: Text(opcion),
                            onTap: () => onSelected(opcion),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            RawAutocomplete<String>(
              key: const ValueKey('autocomplete-subtipo'),
              textEditingController: _subtipo,
              focusNode: _focoSubtipo,
              displayStringForOption: (String o) => o,
              optionsBuilder: (TextEditingValue valor) {
                final String t =
                    normalizarParaComparar(valor.text).trim();
                if (t.isEmpty) return const Iterable<String>.empty();
                return _subtiposSugeridos.where((String o) =>
                    normalizarParaComparar(o).contains(t));
              },
              fieldViewBuilder: (
                BuildContext contexto,
                TextEditingController controlador,
                FocusNode foco,
                VoidCallback onFieldSubmitted,
              ) =>
                  TextFormField(
                key: const ValueKey('campo-subtipo'),
                controller: controlador,
                focusNode: foco,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Subtipo (opcional)',
                  helperText: 'Ej.: clásica — con sugerencias de los ya usados',
                ),
                onChanged: (_) => _onJerarquiaCambio(),
                onFieldSubmitted: (_) => onFieldSubmitted(),
              ),
              optionsViewBuilder: (
                BuildContext contexto,
                AutocompleteOnSelected<String> onSelected,
                Iterable<String> opciones,
              ) =>
                  Align(
                alignment: Alignment.topLeft,
                child: Material(
                  elevation: 4,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: ListView(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final String opcion in opciones)
                          ListTile(
                            dense: true,
                            title: Text(opcion),
                            onTap: () => onSelected(opcion),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _articuloId,
              decoration:
                  const InputDecoration(labelText: 'Artículo (opcional)'),
              items: <DropdownMenuItem<String>>[
                const DropdownMenuItem<String>(
                  value: null,
                  child: Text('Sin artículo'),
                ),
                for (final Articulo a in _articulos)
                  DropdownMenuItem<String>(value: a.id, child: Text(a.nombre)),
              ],
              onChanged: (String? a) => setState(() => _articuloId = a),
            ),
            const SizedBox(height: 20),
            Text('Mi valoración',
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'neutro', label: Text('Neutro')),
                ButtonSegment<String>(
                    value: 'si', label: Text('Me gusta 👍')),
                ButtonSegment<String>(
                    value: 'no', label: Text('No me gusta 👎')),
              ],
              selected: <String>{_gusto},
              onSelectionChanged: (Set<String> sel) =>
                  setState(() => _gusto = sel.first),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _observacion,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 140,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Mi observación (opcional)',
                hintText: 'Ej.: salió bueno, para repetir',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _guardando ? null : _guardar,
              icon: const Icon(Icons.save),
              label: Text(_esEdicion ? 'Guardar cambios' : 'Guardar producto'),
            ),
          ],
        ),
      ),
    );
  }
}
