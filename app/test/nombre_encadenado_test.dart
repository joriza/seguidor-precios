import 'package:flutter_test/flutter_test.dart';

import 'package:seguidor_precios/data/productos.dart';

/// T2 (v0.3.21, S3/S5): el nombre visible del producto se conforma
/// encadenando categoria · tipo · subtipo con solo los valores presentes,
/// separados por ' · '; el nombre escrito a mano SIEMPRE gana (S5).
void main() {
  test('cadena completa: categoria · tipo · subtipo', () {
    expect(
      nombreEncadenado(
        categoria: 'mayonesa',
        tipo: 'light',
        subtipo: 'ológica',
        nombreManual: null,
      ),
      'mayonesa · light · ológica',
    );
  });

  test('sin subtipo queda categoria · tipo', () {
    expect(
      nombreEncadenado(
        categoria: 'mayonesa',
        tipo: 'light',
        nombreManual: null,
      ),
      'mayonesa · light',
    );
  });

  test('sin tipo ni subtipo queda solo la categoria', () {
    expect(
      nombreEncadenado(categoria: 'mayonesa', nombreManual: null),
      'mayonesa',
    );
  });

  test('sin ninguno (categoria vacía) devuelve vacío', () {
    expect(
      nombreEncadenado(
        categoria: '',
        tipo: '',
        subtipo: null,
        nombreManual: null,
      ),
      '',
    );
  });

  test('los valores vacíos cuentan como ausentes', () {
    expect(
      nombreEncadenado(
        categoria: 'mayonesa',
        tipo: '  ',
        subtipo: '',
        nombreManual: null,
      ),
      'mayonesa',
    );
  });

  test('el override manual SIEMPRE gana (S5)', () {
    expect(
      nombreEncadenado(
        categoria: 'mayonesa',
        tipo: 'light',
        subtipo: 'ológica',
        nombreManual: 'Mi Mayonesa',
      ),
      'Mi Mayonesa',
    );
    expect(
      nombreEncadenado(categoria: 'mayonesa', nombreManual: 'Hecha en casa'),
      'Hecha en casa',
    );
  });
}
