/// Puerto del núcleo de sync hacia el backend colaborativo.
///
/// Minimal y Sin dependencias: el servicio de sync solo conoce esta
/// interfaz, de modo que los tests corren con un cliente falso (sin red) y
/// el adapter real ([ClienteSupabase]) encapsula el paquete `supabase`.
library;

///
/// Formato de filas: mapas con los nombres de columna del esquema remoto
/// (snake_case, según docs/modelo-de-datos.md), igual que devuelve PostgREST.

/// v0.3.18: tokens de sesión contenidos en el fragmento del enlace
/// mágico que Supabase envía por email (implicit flow, AD-003).
class TokensEnlace {
  const TokensEnlace({required this.accessToken, required this.refreshToken});

  final String accessToken;
  final String refreshToken;
}

/// Extrae access_token y refresh_token del ENLACE del correo mágico
/// (ej.: `http://localhost:3000/#access_token=...&refresh_token=...`),
/// que es la forma en que Supabase entrega la sesión sin deep links.
/// Devuelve null si el texto no trae ambos tokens: la sesión incompleta
/// no sirve para restaurar.
TokensEnlace? extraerTokensDeEnlace(String enlace) {
  final texto = enlace.trim();
  if (texto.isEmpty) return null;
  final Uri uri;
  try {
    uri = Uri.parse(texto);
  } on FormatException {
    return null;
  }
  final fragmento = uri.fragment;
  if (fragmento.isEmpty) return null;
  final parametros = Uri(query: fragmento).queryParameters;
  final accessToken = parametros['access_token'];
  final refreshToken = parametros['refresh_token'];
  if (accessToken == null ||
      refreshToken == null ||
      accessToken.isEmpty ||
      refreshToken.isEmpty) {
    return null;
  }
  return TokensEnlace(accessToken: accessToken, refreshToken: refreshToken);
}

abstract class ClienteRemoto {
  /// uid del usuario anónimo de la sesión activa, o null si no hay sesión.
  Future<String?> uidSesionActual();

  /// Inicia sesión anónima (AD-003) y devuelve el uid nuevo.
  Future<String> iniciarSesionAnonima();

  /// Pide el enlace mágico (S3, R17/AD-003): Supabase envía al email el
  /// enlace y el código de 6 dígitos. No abre sesión todavía; la sesión
  /// llega con [completeMagicLink].
  Future<void> requestMagicLink(String email);

  /// Completa el login con el código del email (OTP de email) y devuelve
  /// el uid de la cuenta (nueva o existente). Deja la sesión guardada para
  /// que sobreviva al cierre de la app, igual que la anónima.
  Future<String> completeMagicLink({
    required String email,
    required String code,
  });

  /// v0.3.18: completa el login restaurando la sesión contenida en el
  /// ENLACE del correo mágico (access_token + refresh_token en el
  /// fragmento), para las plantillas de Supabase sin SMTP propio que no
  /// incluyen el código de 6 dígitos. Deja la sesión guardada igual que
  /// [completeMagicLink] y devuelve el uid de la cuenta.
  Future<String> completeMagicLinkDesdeEnlace(TokensEnlace tokens);

  /// Email de la cuenta de la sesión activa, o null si la sesión es
  /// anónima o no hay sesión. Alimenta el estado visible en la UI.
  Future<String?> accountEmail();

  /// Ping mínimo anti-pausa (R14): RPC `ping`, no sincroniza datos.
  Future<void> ping();

  /// Sube un lote de filas por upsert (por id, regla de sync 1) y devuelve
  /// las filas resultantes, también por id. El dedup de EAN es una llamada
  /// explícita aparte: [idCanonicoPorEan] ANTES de subir un producto con
  /// `codigo_barras` (regla de sync 6; el índice único parcial del servidor
  /// rechazaría el duplicado con 23505 si se subiera directo).
  Future<List<Map<String, dynamic>>> subirLote({
    required String tabla,
    required List<Map<String, dynamic>> filas,
  });

  /// Id del producto canónico para un EAN ya existente en el servidor
  /// (RPC `dedup_ean`, regla de sync 6), o null si el EAN aún no existe.
  /// Al ejecutarse, el servidor re-apunta sus precios y da de baja lógica
  /// los duplicados; la fila canónica conserva sus propios datos.
  Future<String?> idCanonicoPorEan(String codigoBarras);

  /// Id de la fila de usuario que ya lleva ese `auth_uid` en el servidor
  /// (T4, multi-dispositivo), o null si ninguna fila remota lo lleva.
  /// Es el espejo de [idCanonicoPorEan] para la identidad: el servidor
  /// garantiza a lo sumo una fila por `auth_uid` (uq_usuario_auth_uid),
  /// así que subir la identidad de una cuenta ya conocida chocaría con
  /// 23505 — primero hay que converger a ESA fila.
  Future<String?> idUsuarioPorAuthUid(String authUid);

  /// Trae una fila remota por id; null si no existe. Se usa para copiar
  /// localmente la fila canónica tras un dedup antes de re-apuntar.
  Future<Map<String, dynamic>?> traerFila({
    required String tabla,
    required String id,
  });

  /// Borra físicamente una fila remota por id (solo `valoracion`: su baja
  /// es física por diseño — “quedan cero datos”). Las bajas de articulo,
  /// producto y comercio son lógicas y viajan como upsert con `borrado_en`.
  Future<void> borrarFila({required String tabla, required String id});

  /// Descarga filas con `columnaCursor >= desde`, ordenadas por
  /// (columnaCursor, id), hasta [limite]. `actualizado_en` para todas las
  /// tablas salvo precio (append-only: su cursor es `cargado_en`, regla de
  /// sync 3).
  ///
  /// Con [desdeId] la ventana avanza más allá de (desde, desdeId) — keyset
  /// (C1 del juicio fase-2): devuelve solo filas con cursor mayor, o igual
  /// con id mayor, siempre en ese orden. Un lote lleno de timestamps
  /// idénticos (el `now()` común de un cargador masivo) así no repite la
  /// misma página para nunca.
  Future<List<Map<String, dynamic>>> descargarCambios({
    required String tabla,
    required String columnaCursor,
    required String desde,
    String? desdeId,
    required int limite,
  });
}
