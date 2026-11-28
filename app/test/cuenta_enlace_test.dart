import 'package:flutter_test/flutter_test.dart';

import 'package:seguidor_precios/data/cuenta.dart';
import 'package:seguidor_precios/data/identidad.dart';
import 'package:seguidor_precios/data/local/base_de_datos.dart';

import 'cliente_remoto_falso.dart';
import 'sync_arranque_test.dart';

/// v0.3.18: segunda vía de vinculación — pegar el ENLACE del correo
/// mágico. Las plantillas por defecto de Supabase (sin SMTP propio) no
/// incluyen el código de 6 dígitos que espera el flujo original, pero el
/// enlace que llega contiene la sesión completa (access_token +
/// refresh_token en el fragmento): la app puede completar la vinculación
/// con ese enlace pegado a mano, sin configurar nada en Supabase.

/// Enlace real recibido en campo (forma del correo type=magiclink), con
/// los tokens recortados a trazos válidos para el test.
const String enlaceReal =
    'http://localhost:3000/#access_token=eyJhbGciOiJFUzI1NiJ9.trazo.sig'
    '&expires_at=1795910413&expires_in=3600'
    '&refresh_token=bvrwcmo5ddj2&sb=&token_type=bearer&type=magiclink';

void main() {
  group('extraerTokensDeEnlace (parser puro)', () {
    test('extrae access_token y refresh_token del enlace real', () {
      final tokens = extraerTokensDeEnlace(enlaceReal);
      expect(tokens, isNotNull);
      expect(tokens!.accessToken, 'eyJhbGciOiJFUzI1NiJ9.trazo.sig');
      expect(tokens.refreshToken, 'bvrwcmo5ddj2');
    });

    test('toma el enlace aunque venga con espacios alrededor', () {
      final tokens = extraerTokensDeEnlace('  $enlaceReal\n');
      expect(tokens, isNotNull);
      expect(tokens!.refreshToken, 'bvrwcmo5ddj2');
    });

    test('extrae los tokens aunque el texto venga con comillas o texto alrededor', () {
      final conComillas = extraerTokensDeEnlace('"<$enlaceReal>"');
      expect(conComillas, isNotNull);
      expect(conComillas!.refreshToken, 'bvrwcmo5ddj2');

      final enMedio = extraerTokensDeEnlace(
          'Hola, este es el enlace: $enlaceReal — saludos.');
      expect(enMedio, isNotNull);
      expect(enMedio!.accessToken, 'eyJhbGciOiJFUzI1NiJ9.trazo.sig');

      final cortado = extraerTokensDeEnlace(
          'access_token=abc.def.ghi\nrefresh_token=bvrwcmo5ddj2');
      expect(cortado, isNotNull);
      expect(cortado!.refreshToken, 'bvrwcmo5ddj2');
    });

    test('devuelve null para texto que no es un enlace con sesión', () {
      expect(extraerTokensDeEnlace('hola'), isNull);
      expect(extraerTokensDeEnlace('https://supabase.co/auth/v1/verify?token=x'),
          isNull);
      expect(extraerTokensDeEnlace(''), isNull);
    });

    test('devuelve null si falta el refresh_token (sesión incompleta)', () {
      const String incompleto =
          'http://localhost:3000/#access_token=abc&token_type=bearer';
      expect(extraerTokensDeEnlace(incompleto), isNull);
    });
  });

  group('AccountService.completeMagicLinkDesdeEnlace', () {
    late BaseDeDatos db;
    late ClienteRemotoFalso cliente;
    late AccountService servicio;

    setUp(() {
      db = BaseDeDatos.memoria();
      cliente = ClienteRemotoFalso();
      cliente.uidCuentaEmail = 'uid-enlace-7';
      servicio = AccountService(
        baseDeDatos: db,
        cliente: cliente,
        config: configDePrueba,
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('vincula con el enlace: sesión en el cliente + identidad local',
        () async {
      await crearUsuarioConEtiqueta(db, 'Nadia');

      await servicio.completeMagicLinkDesdeEnlace(enlaceReal);

      expect(cliente.uidSesion, 'uid-enlace-7');
      expect(cliente.enlacesConSesionUsados.length, 1);
      expect(cliente.enlacesConSesionUsados.single,
          contains('refresh=bvrwcmo5ddj2'));
      final usuario = (await leerUsuario(db))!;
      expect(usuario.authUid, 'uid-enlace-7');
    });

    test('rechaza un enlace sin tokens con mensaje humano, sin tocar la red',
        () async {
      await crearUsuarioConEtiqueta(db, 'Nadia');

      await expectLater(
        servicio.completeMagicLinkDesdeEnlace('no es un enlace'),
        throwsA(isA<AccountError>().having(
          (e) => e.message,
          'message',
          contains('enlace'),
        )),
      );
      expect(cliente.enlacesConSesionUsados, isEmpty);
      final usuario = (await leerUsuario(db))!;
      expect(usuario.authUid, isNull);
    });

    test('sin nube configurada muestra el mensaje de cuenta opcional',
        () async {
      final sinNube = AccountService(baseDeDatos: db, cliente: null);
      await expectLater(
        sinNube.completeMagicLinkDesdeEnlace(enlaceReal),
        throwsA(isA<AccountError>()),
      );
    });
  });
}
