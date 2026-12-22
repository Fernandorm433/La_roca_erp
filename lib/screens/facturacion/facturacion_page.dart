// Archivo: lib/screens/facturacion/facturacion_page.dart
import 'package:flutter/material.dart';
import '../tesoreria/facturacion_sunat_page.dart';

/// Vista unificada de Facturación Electrónica SUNAT (APISUNAT)
/// Accesible desde el menú lateral "Facturación" y desde "Tesorería > Facturación".
class FacturacionPage extends StatelessWidget {
  const FacturacionPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const FacturacionSunatPage();
  }
}
