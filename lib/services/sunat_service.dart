import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/utils/cotizacion_pdf_generator.dart';

class SunatService {
  final _supabase = Supabase.instance.client;

  // ─── CONFIGURACIÓN DE APISUNAT (PRODUCCIÓN NOVACONCRET S.A.C.) ────────
  static const String baseUrl = 'https://back.apisunat.com';
  static const String personaId = '6ac039056db37e0021e9abed';
  static const String personaToken = 'PRD_d3VmlCGcXzOuNtqIK0F391q0bxROJqVe1cBa7XfCITh7yi5AWvWAZ4Bgud352Y8t';
  static const String rucEmisor = '20616487141';
  static const String razonSocialEmisor = 'NOVACONCRET S.A.C.';
  static const String direccionEmisor = 'AV. ATAHUALPA NRO. 204 URB. ALTO SELVA ALEGRE AREQUIPA';

  // ────────────────────────────────────────────────────────────────────────
  // HELPERS DE FORMATO Y BÚSQUEDA DE VÍNCULOS (COTIZACIÓN <-> FACTURA <-> GRE)
  // ────────────────────────────────────────────────────────────────────────
  static String formatearComprobante(Map<String, dynamic>? factura, {bool conEspacios = false}) {
    if (factura == null) return '';
    final serie = (factura['serie'] ?? 'F001').toString().trim();
    final corr = (factura['correlativo'] ?? 0).toString().padLeft(8, '0');
    return conEspacios ? '$serie - $corr' : '$serie-$corr';
  }

  static String formatearGuia(Map<String, dynamic>? guia, {bool conEspacios = false}) {
    if (guia == null) return '';
    final serie = (guia['serie'] ?? 'T001').toString().trim();
    final corr = (guia['correlativo'] ?? 0).toString().padLeft(8, '0');
    return conEspacios ? '$serie - $corr' : '$serie-$corr';
  }

  static double calcularTotalCotizacion(Map<String, dynamic> cot, List<dynamic> items) {
    final modoDec = extraerModoDecimales(items);
    final cantSinDec = modoDec == ModoDecimalesCotizacion.sinDecimalesTodo;
    final montosSinDec = modoDec == ModoDecimalesCotizacion.sinDecimalesTodo ||
        modoDec == ModoDecimalesCotizacion.sinDecimalesSoloMontos;
    double itemsTotal = 0;
    for (final i in items) {
      if (i is Map) {
        final cRaw = extraerCantidadItem(i);
        final pRaw = extraerPrecioItem(i);
        final c = cantSinDec ? cRaw.roundToDouble() : cRaw;
        final p = montosSinDec ? pRaw.roundToDouble() : pRaw;
        itemsTotal += montosSinDec ? (c * p).roundToDouble() : (c * p);
      }
    }
    double total = double.tryParse(cot['total']?.toString() ?? '0') ?? 0;
    if (itemsTotal > 0 && (total == 0 || (total - itemsTotal).abs() > 0.05)) {
      total = itemsTotal;
    }
    return montosSinDec
        ? total.roundToDouble()
        : ((total * 100).roundToDouble() / 100.0);
  }

  /// Busca si ya existe una factura/boleta vinculada a cualquiera de los IDs candidatos
  /// (por ejemplo: cotizaciones.id, ventas_programacion.id o guias_remision.id)
  /// para bloquear doble facturación y vincular automáticamente.
  Future<Map<String, dynamic>?> buscarFacturaVinculada(List<String> candidateIds) async {
    final ids = candidateIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return null;
    try {
      final rows = await _supabase
          .from('facturacion_sunat')
          .select()
          .inFilter('cotizacion_id', ids)
          .order('created_at', ascending: false);
      if (rows.isNotEmpty) {
        for (final r in rows) {
          if ((r['estado_sunat'] ?? '').toString().toUpperCase() == 'ACEPTADO') {
            return Map<String, dynamic>.from(r);
          }
        }
        return Map<String, dynamic>.from(rows.first);
      }
    } catch (e) {
      debugPrint('Error buscando factura vinculada: $e');
    }
    return null;
  }

  /// Busca todas las Guías de Remisión Electrónicas (T001) asociadas a una cotización o sus ventas.
  Future<List<Map<String, dynamic>>> buscarGuiasVinculadas({
    String? cotizacionId,
    String? numeroCotizacion,
    List<String>? ventaIdsExtra,
  }) async {
    try {
      final Set<String> candidateCotIds = {};
      final Set<String> ventaIds = {...?ventaIdsExtra};

      if (cotizacionId != null && cotizacionId.trim().isNotEmpty) {
        candidateCotIds.add(cotizacionId.trim());
      }

      if (numeroCotizacion != null && numeroCotizacion.trim().isNotEmpty) {
        final ventas = await _supabase
            .from('ventas_programacion')
            .select('id')
            .eq('orden_pedido', numeroCotizacion.trim());
        for (final v in ventas) {
          final vid = v['id']?.toString() ?? '';
          if (vid.isNotEmpty) {
            ventaIds.add(vid);
            candidateCotIds.add(vid);
          }
        }
      }

      final Set<String> carguioIds = {};
      if (ventaIds.isNotEmpty) {
        final carguios = await _supabase
            .from('carguios_mixers')
            .select('id')
            .inFilter('id_venta', ventaIds.toList());
        for (final c in carguios) {
          final cid = c['id']?.toString() ?? '';
          if (cid.isNotEmpty) carguioIds.add(cid);
        }
      }

      final Map<String, Map<String, dynamic>> encontradas = {};
      if (candidateCotIds.isNotEmpty) {
        final g1 = await _supabase
            .from('guias_remision')
            .select()
            .inFilter('cotizacion_id', candidateCotIds.toList());
        for (final g in g1) {
          encontradas[g['id'].toString()] = Map<String, dynamic>.from(g);
        }
      }
      if (carguioIds.isNotEmpty) {
        final g2 = await _supabase
            .from('guias_remision')
            .select()
            .inFilter('carguio_id', carguioIds.toList());
        for (final g in g2) {
          encontradas[g['id'].toString()] = Map<String, dynamic>.from(g);
        }
      }

      final lista = encontradas.values.toList();
      lista.sort((a, b) => ((a['correlativo'] ?? 0) as num).toInt().compareTo(((b['correlativo'] ?? 0) as num).toInt()));
      return lista;
    } catch (e) {
      debugPrint('Error buscando guías vinculadas: $e');
      return [];
    }
  }

  // ────────────────────────────────────────────────────────────────────────
  // 1. OBTENER PRÓXIMO CORRELATIVO DESDE APISUNAT + RESERVA LOCAL
  // ────────────────────────────────────────────────────────────────────────
  Future<int> obtenerSiguienteCorrelativo({
    required String tipoDoc, // '01' Factura, '03' Boleta, '09' Guía
    required String serie,   // 'F001', 'B001', 'T001'
  }) async {
    int apiNext = 1;
    try {
      final res = await http.post(
        Uri.parse('$baseUrl/personas/lastDocument'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'personaId': personaId,
          'personaToken': personaToken,
          'type': tipoDoc,
          'serie': serie,
        }),
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final suggested = data['suggestedNumber']?.toString() ?? '1';
        apiNext = int.tryParse(suggested) ?? 1;
      }
    } catch (e) {
      debugPrint('Error al consultar correlativo en APISUNAT: $e');
    }

    int localNext = 1;
    try {
      final tabla = (tipoDoc == '09') ? 'guias_remision' : 'facturacion_sunat';
      final rows = await _supabase
          .from(tabla)
          .select('correlativo')
          .eq('serie', serie)
          .order('correlativo', ascending: false)
          .limit(1);

      if (rows.isNotEmpty && rows.first['correlativo'] != null) {
        localNext = ((rows.first['correlativo'] as num).toInt()) + 1;
      }
    } catch (e) {
      debugPrint('Error en consulta local de correlativo: $e');
    }

    return apiNext > localNext ? apiNext : localNext;
  }

  // ────────────────────────────────────────────────────────────────────────
  // 2. ETAPA 1: REGISTRAR COMPROBANTE LOCALMENTE (BLOQUEA DOBLE FACTURACIÓN)
  // ────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> registrarFacturaLocal({
    required String cotizacionId,
    required String tipoDoc, // '01' o '03'
    required String serie,
    int? correlativo,
    required double montoTotal,
    bool anticipada = false,
    List<String>? idsAlternativosVinculo,
  }) async {
    try {
      final existente = await buscarFacturaVinculada([
        cotizacionId,
        ...?idsAlternativosVinculo,
      ]);

      if (existente != null) {
        final estadoActual = (existente['estado_sunat'] ?? '').toString().toUpperCase();
        if (estadoActual != 'ACEPTADO') {
          final serieActual = existente['serie']?.toString() ?? serie;
          final tipoActual = existente['tipo_comprobante']?.toString() ?? tipoDoc;
          int corrActual = (existente['correlativo'] as num?)?.toInt() ?? 1;

          if (serieActual != serie || tipoActual != tipoDoc) {
            corrActual = await obtenerSiguienteCorrelativo(tipoDoc: tipoDoc, serie: serie);
          }

          final actualizado = await _supabase
              .from('facturacion_sunat')
              .update({
                'tipo_comprobante': tipoDoc,
                'serie': serie,
                'correlativo': corrActual,
                'monto_total': montoTotal,
                'anticipada': anticipada,
              })
              .eq('id', existente['id'])
              .select()
              .single();
          return actualizado;
        }
        return existente;
      }

      int corrFinal = correlativo ?? await obtenerSiguienteCorrelativo(tipoDoc: tipoDoc, serie: serie);
      final colision = await _supabase
          .from('facturacion_sunat')
          .select('id')
          .eq('serie', serie)
          .eq('correlativo', corrFinal)
          .maybeSingle();
      if (colision != null) {
        corrFinal = await obtenerSiguienteCorrelativo(tipoDoc: tipoDoc, serie: serie);
      }

      final insertData = {
        'cotizacion_id': cotizacionId,
        'tipo_comprobante': tipoDoc,
        'serie': serie,
        'correlativo': corrFinal,
        'monto_total': montoTotal,
        'anticipada': anticipada,
        'estado_sunat': 'PENDIENTE',
        'mensaje_sunat': 'Pendiente de envío a SUNAT',
      };

      final res = await _supabase
          .from('facturacion_sunat')
          .insert(insertData)
          .select()
          .single();

      try {
        await _supabase.from('cotizaciones').update({
          'estado_facturacion': anticipada ? 'POR_FACTURAR_ANTICIPADO' : 'POR_FACTURAR',
        }).eq('id', cotizacionId);
      } catch (_) {}

      return res;
    } catch (e) {
      debugPrint('Error registrando factura local: $e');
      return null;
    }
  }

  // ────────────────────────────────────────────────────────────────────────
  // 3. ETAPA 2: ENVIAR FACTURA / BOLETA A SUNAT (AL CIERRE O A DEMANDA)
  // ────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> enviarFacturaASunat(String facturaId) async {
    try {
      // 1. Obtener datos completos de la factura y de la cotización
      final factura = await _supabase
          .from('facturacion_sunat')
          .select()
          .eq('id', facturaId)
          .single();

      if ((factura['estado_sunat'] ?? '').toString().toUpperCase() == 'ACEPTADO') {
        return {
          'exito': true,
          'estado': 'ACEPTADO',
          'mensaje': 'Este comprobante ya fue aceptado previamente por SUNAT.',
          'pdf_url': factura['pdf_url'],
          'xml_url': factura['xml_url'],
          'cdr_url': factura['cdr_url'],
        };
      }

      final cotizacionId = factura['cotizacion_id']?.toString();
      Map<String, dynamic> cotizacion = {};
      List<dynamic> items = [];
      Map<String, dynamic> ventaFallback = {};

      if (cotizacionId != null && cotizacionId.isNotEmpty) {
        final cotRes = await _supabase
            .from('cotizaciones')
            .select()
            .eq('id', cotizacionId)
            .maybeSingle();
        if (cotRes != null) {
          cotizacion = cotRes;
          items = await _supabase
              .from('cotizacion_items')
              .select()
              .eq('cotizacion_id', cotizacionId)
              .order('orden', ascending: true);
        } else {
          final vRes = await _supabase
              .from('ventas_programacion')
              .select()
              .eq('id', cotizacionId)
              .maybeSingle();
          if (vRes != null) {
            ventaFallback = vRes;
          } else {
            final gRes = await _supabase
                .from('guias_remision')
                .select()
                .eq('id', cotizacionId)
                .maybeSingle();
            if (gRes != null) {
              ventaFallback = {
                'nombre_razon_social': gRes['cliente_nombre'],
                'dni_ruc': gRes['cliente_documento'],
                'direccion': 'AREQUIPA',
              };
            }
          }
        }
      }

      final tipoDoc = (factura['tipo_comprobante'] ?? '01').toString();
      final serie = (factura['serie'] ?? (tipoDoc == '01' ? 'F001' : 'B001')).toString();
      final correlativo = (factura['correlativo'] as num).toInt();
      final correlativoStr = correlativo.toString().padLeft(8, '0');
      final fileName = '$rucEmisor-$tipoDoc-$serie-$correlativoStr';

      final double montoFactura = ((factura['monto_total'] ?? 0) as num).toDouble();
      final double totalCot = cotizacion.isNotEmpty
          ? calcularTotalCotizacion(cotizacion, items)
          : montoFactura;
      final double totalObjetivo = montoFactura > 0 ? montoFactura : totalCot;

      final clienteDoc = (cotizacion['cliente_documento'] ??
              ventaFallback['dni_ruc'] ??
              '')
          .toString()
          .trim();
      final clienteNombre = (cotizacion['cliente_nombre'] ??
              ventaFallback['nombre_razon_social'] ??
              'CLIENTE GENERAL')
          .toString()
          .trim();
      final clienteDireccion = (cotizacion['cliente_direccion'] ??
              cotizacion['obra_direccion'] ??
              ventaFallback['direccion'] ??
              'AREQUIPA')
          .toString()
          .trim();

      if (tipoDoc == '01' && clienteDoc.length != 11) {
        const msgRuc = 'Para emitir Factura Electrónica (F001), el cliente debe tener un RUC válido de 11 dígitos. Verifique el RUC o cambie a Boleta (B001).';
        await _supabase.from('facturacion_sunat').update({
          'estado_sunat': 'ERROR',
          'mensaje_sunat': msgRuc,
        }).eq('id', facturaId);
        return {
          'exito': false,
          'estado': 'ERROR',
          'mensaje': msgRuc,
        };
      }

      final docFinal = clienteDoc.isNotEmpty
          ? clienteDoc
          : (tipoDoc == '01' ? '20000000001' : '00000000');
      final tipoDocCliente = (docFinal.length == 11)
          ? '6'
          : (docFinal.length == 8 ? '1' : '0');

      final guiasVinculadas = await buscarGuiasVinculadas(
        cotizacionId: cotizacionId,
        numeroCotizacion: cotizacion['numero_cotizacion']?.toString(),
      );
      final guiasStr = guiasVinculadas.map((g) => formatearGuia(g)).where((s) => s.isNotEmpty).join(', ');

      List<Map<String, dynamic>> details = [];
      double sumaBaseSinIgv = 0.0;
      double sumaIgv = 0.0;

      double rawSumItems = 0.0;
      for (final item in items) {
        final cant = ((item['cantidad'] ?? 1.0) as num).toDouble();
        final pUnit = ((item['precio_unitario'] ?? 0.0) as num).toDouble();
        rawSumItems += cant * pUnit;
      }
      final bool usarItemsCot = items.isNotEmpty && rawSumItems > 0 && (rawSumItems - totalObjetivo).abs() < 0.50;

      if (usarItemsCot) {
        for (int idx = 0; idx < items.length; idx++) {
          final item = items[idx];
          final cant = ((item['cantidad'] ?? 1.0) as num).toDouble();
          final precioUnitConIgv = ((item['precio_unitario'] ?? 0.0) as num).toDouble();
          final totalItemConIgv = double.parse((cant * precioUnitConIgv).toStringAsFixed(2));
          final totalItemSinIgv = double.parse((totalItemConIgv / 1.18).toStringAsFixed(2));
          final igvItem = double.parse((totalItemConIgv - totalItemSinIgv).toStringAsFixed(2));
          final valorUnitSinIgv = cant > 0 ? (totalItemSinIgv / cant) : totalItemSinIgv;

          final tipoItem = (item['tipo'] ?? '').toString().toLowerCase();
          final unidadRaw = (item['unidad'] ?? 'M³').toString().toUpperCase();
          final unidadUbl = (tipoItem.contains('bomba') || tipoItem.contains('servicio') || unidadRaw.contains('SERV') || unidadRaw.contains('GLB'))
              ? 'ZZ'
              : (unidadRaw.contains('M') ? 'MTQ' : 'NIU');

          String desc = (item['descripcion'] ?? 'CONCRETO PREMEZCLADO').toString().trim();
          final elem = (item['elemento'] ?? '').toString().trim();
          if (elem.isNotEmpty && !desc.toUpperCase().contains(elem.toUpperCase())) {
            desc = '$desc - $elem';
          }
          if (idx == 0 && guiasStr.isNotEmpty) {
            desc = '$desc (GRE: $guiasStr)';
          }

          sumaBaseSinIgv += totalItemSinIgv;
          sumaIgv += igvItem;

          details.add({
            'codProducto': (item['codigo'] ?? 'CONC0${idx + 1}').toString(),
            'unidad': unidadUbl,
            'cantidad': cant,
            'mtoValorUnitario': double.parse(valorUnitSinIgv.toStringAsFixed(6)),
            'descripcion': desc,
            'mtoBaseIgv': totalItemSinIgv,
            'porcentajeIgv': 18,
            'igv': igvItem,
            'tipAfeIgv': '10',
            'totalImpuestos': igvItem,
            'mtoValorVenta': totalItemSinIgv,
            'mtoPrecioUnitario': double.parse(precioUnitConIgv.toStringAsFixed(6)),
          });
        }
      } else {
        final totalRedondeado = double.parse(totalObjetivo.toStringAsFixed(2));
        final subSinIgv = double.parse((totalRedondeado / 1.18).toStringAsFixed(2));
        final igvCalc = double.parse((totalRedondeado - subSinIgv).toStringAsFixed(2));
        final cantVol = double.tryParse((ventaFallback['volumen'] ?? '1').toString()) ?? 1.0;
        final cantFinal = cantVol > 0 ? cantVol : 1.0;
        final valorUnitSinIgv = subSinIgv / cantFinal;
        final precioUnitConIgv = totalRedondeado / cantFinal;

        String desc = 'CONCRETO PREMEZCLADO';
        if (ventaFallback['diseno'] != null && ventaFallback['diseno'].toString().isNotEmpty) {
          desc = 'CONCRETO PREMEZCLADO ${ventaFallback['diseno']}';
        } else if (items.isNotEmpty) {
          desc = items.map((e) => (e['descripcion'] ?? '').toString()).where((s) => s.isNotEmpty).join(' / ');
        }
        if (guiasStr.isNotEmpty) {
          desc = '$desc (GRE: $guiasStr)';
        }

        sumaBaseSinIgv = subSinIgv;
        sumaIgv = igvCalc;

        details.add({
          'codProducto': 'CONC01',
          'unidad': 'MTQ',
          'cantidad': cantFinal,
          'mtoValorUnitario': double.parse(valorUnitSinIgv.toStringAsFixed(6)),
          'descripcion': desc,
          'mtoBaseIgv': subSinIgv,
          'porcentajeIgv': 18,
          'igv': igvCalc,
          'tipAfeIgv': '10',
          'totalImpuestos': igvCalc,
          'mtoValorVenta': subSinIgv,
          'mtoPrecioUnitario': double.parse(precioUnitConIgv.toStringAsFixed(6)),
        });
      }

      final subtotal = double.parse(sumaBaseSinIgv.toStringAsFixed(2));
      final igv = double.parse(sumaIgv.toStringAsFixed(2));
      final total = double.parse((subtotal + igv).toStringAsFixed(2));

      final fechaEmision = DateTime.now().toIso8601String().split('T').first;

      // 2. Estructura oficial del sendBill para APISUNAT
      final payload = {
        'personaId': personaId,
        'personaToken': personaToken,
        'fileName': fileName,
        'documentBody': {
          'ublVersion': '2.1',
          'tipoOperacion': '0101', // Venta interna
          'tipoDoc': tipoDoc,
          'serie': serie,
          'correlativo': correlativo.toString(),
          'fechaEmision': '${fechaEmision}T00:00:00-05:00',
          'formaPago': {
            'moneda': 'PEN',
            'tipo': 'Contado',
          },
          'mtoOperGravadas': double.parse(subtotal.toStringAsFixed(2)),
          'mtoIGV': double.parse(igv.toStringAsFixed(2)),
          'totalImpuestos': double.parse(igv.toStringAsFixed(2)),
          'valorVenta': double.parse(subtotal.toStringAsFixed(2)),
          'mtoImpVenta': double.parse(total.toStringAsFixed(2)),
          'client': {
            'tipoDoc': tipoDocCliente,
            'numDoc': clienteDoc,
            'rznSocial': clienteNombre,
            'address': {
              'direccion': clienteDireccion,
              'departamento': 'Arequipa',
              'provincia': 'Arequipa',
              'distrito': 'Alto Selva Alegre',
              'ubigeo': '040101',
            },
          },
          'details': details,
        },
      };

      final response = await http.post(
        Uri.parse('$baseUrl/personas/v1/sendBill'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 30));

      final resBody = jsonDecode(response.body);

      // 3. Analizar respuesta de SUNAT
      if (response.statusCode == 200 && (resBody['status'] == 'ACEPTADO' || resBody['status'] == 'OBSERVADO')) {
        final apisunatId = resBody['id'] ?? '';
        final xmlUrl = resBody['xml'] ?? '';
        final cdrUrl = resBody['cdr'] ?? '';
        final pdfUrl = '$baseUrl/documents/$apisunatId/getPDF/A4/$fileName.PDF';

        // Actualizar tabla facturacion_sunat
        await _supabase.from('facturacion_sunat').update({
          'estado_sunat': 'ACEPTADO',
          'apisunat_id': apisunatId,
          'xml_url': xmlUrl,
          'cdr_url': cdrUrl,
          'pdf_url': pdfUrl,
          'mensaje_sunat': 'Comprobante aceptado por SUNAT',
        }).eq('id', facturaId);

        if (cotizacionId != null && cotizacion.isNotEmpty) {
          final esAnticipo = factura['anticipada'] == true;
          try {
            await _supabase.from('cotizaciones').update({
              'estado_facturacion': esAnticipo ? 'FACTURADO_ANTICIPADO' : 'FACTURADO_FINAL',
            }).eq('id', cotizacionId);
          } catch (_) {}
        }

        return {
          'exito': true,
          'estado': 'ACEPTADO',
          'mensaje': 'El comprobante $fileName ha sido ACEPTADO por SUNAT',
          'pdf_url': pdfUrl,
          'xml_url': xmlUrl,
          'cdr_url': cdrUrl,
        };
      } else {
        // Extraer mensaje detallado de error
        String detalleError = 'Error desconocido al conectar con SUNAT';
        if (resBody['faults'] != null && (resBody['faults'] as List).isNotEmpty) {
          final fault = resBody['faults'][0];
          detalleError = 'Código ${fault['code'] ?? ''}: ${fault['message'] ?? 'Rechazado por SUNAT'}';
        } else if (resBody['error'] != null) {
          detalleError = resBody['error']['message'] ?? resBody['error'].toString();
        } else if (resBody['message'] != null) {
          detalleError = resBody['message'].toString();
        }

        // Registrar estado de ERROR con su especificación exacta
        await _supabase.from('facturacion_sunat').update({
          'estado_sunat': 'ERROR',
          'mensaje_sunat': detalleError,
        }).eq('id', facturaId);

        return {
          'exito': false,
          'estado': 'ERROR',
          'mensaje': detalleError,
        };
      }
    } catch (e) {
      final err = 'Error al enviar comprobante a SUNAT: $e';
      await _supabase.from('facturacion_sunat').update({
        'estado_sunat': 'ERROR',
        'mensaje_sunat': err,
      }).eq('id', facturaId);

      return {
        'exito': false,
        'estado': 'ERROR',
        'mensaje': err,
      };
    }
  }

  // ────────────────────────────────────────────────────────────────────────
  // 4. ETAPA 1: REGISTRAR GUÍA LOCALMENTE (PENDIENTE DE ENVÍO)
  // ────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> registrarGuiaLocal({
    required String cotizacionId,
    required String carguioId,
    required String serie,
    required int correlativo,
    required String clienteDocumento,
    required String clienteNombre,
  }) async {
    try {
      final existentes = await _supabase
          .from('guias_remision')
          .select()
          .eq('serie', serie)
          .eq('correlativo', correlativo)
          .maybeSingle();

      if (existentes != null) return existentes;

      final insertData = {
        'cotizacion_id': cotizacionId,
        'carguio_id': carguioId,
        'serie': serie,
        'correlativo': correlativo,
        'cliente_documento': clienteDocumento,
        'cliente_nombre': clienteNombre,
        'estado_sunat': 'PENDIENTE',
        'mensaje_sunat': 'Pendiente de envío a SUNAT',
      };

      final res = await _supabase
          .from('guias_remision')
          .insert(insertData)
          .select()
          .single();

      return res;
    } catch (e) {
      debugPrint('Error registrando guía local: $e');
      return null;
    }
  }

  // ────────────────────────────────────────────────────────────────────────
  // 5. ETAPA 2: ENVIAR GUÍA DE REMISIÓN A SUNAT (AL CIERRE O A DEMANDA)
  // ────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> enviarGuiaASunat(String guiaId) async {
    try {
      final guia = await _supabase
          .from('guias_remision')
          .select()
          .eq('id', guiaId)
          .single();

      final carguioId = guia['carguio_id'] ?? guia['cotizacion_id'];
      Map<String, dynamic> carguio = {};
      Map<String, dynamic> despacho = {};

      if (carguioId != null) {
        carguio = await _supabase
            .from('carguios_mixers')
            .select()
            .eq('id', carguioId)
            .maybeSingle() ?? {};

        final idVenta = carguio['id_venta'];
        if (idVenta != null) {
          despacho = await _supabase
              .from('ventas_programacion')
              .select()
              .eq('id', idVenta)
              .maybeSingle() ?? {};
        }
      }

      if (despacho.isEmpty && guia['cotizacion_id'] != null) {
        try {
          despacho = await _supabase
              .from('cotizaciones')
              .select()
              .eq('id', guia['cotizacion_id'])
              .maybeSingle() ?? {};
        } catch (_) {}
      }

      final serie = guia['serie'] ?? 'T001';
      final correlativo = guia['correlativo'] as int;
      final correlativoStr = correlativo.toString().padLeft(8, '0');
      final fileName = '$rucEmisor-09-$serie-$correlativoStr';

      final clienteDoc = (guia['cliente_documento'] ?? despacho['dni_ruc'] ?? despacho['cliente_documento'] ?? '20000000001').toString().trim();
      final clienteNombre = (guia['cliente_nombre'] ?? despacho['nombre_razon_social'] ?? despacho['cliente_nombre'] ?? 'CLIENTE GENERAL').toString();
      final direccionLlegada = (despacho['direccion'] ?? despacho['obra_direccion'] ?? 'OBRA AREQUIPA').toString();
      final placaMixer = (carguio['codigo_mixer'] ?? 'V1A-850').toString().toUpperCase().replaceAll('-', '').replaceAll(' ', '');

      String choferDni = (carguio['chofer_dni'] ?? '').toString().trim();
      String choferLicencia = (carguio['chofer_licencia'] ?? '').toString().trim();
      final choferNombre = (carguio['operador_nombre'] ?? 'CONDUCTOR NOVACON').toString();

      if (choferLicencia.isEmpty || choferDni.isEmpty) {
        try {
          final condRes = await _supabase
              .from('conductores')
              .select()
              .ilike('nombre', '%$choferNombre%')
              .limit(1)
              .maybeSingle();

          if (condRes != null) {
            choferLicencia = condRes['licencia']?.toString() ?? choferLicencia;
            final matchDni = RegExp(r'\d{8}').firstMatch(choferLicencia);
            if (matchDni != null && choferDni.isEmpty) {
              choferDni = matchDni.group(0)!;
            }
          }
        } catch (_) {}
      }

      if (choferDni.isEmpty) choferDni = '47586932';
      if (choferLicencia.isEmpty) choferLicencia = 'Q$choferDni';

      final volumenM3 = ((carguio['volumen_carguio'] ?? carguio['volumen'] ?? despacho['volumen'] ?? 8.0) as num).toDouble();
      final pesoKilos = volumenM3 * 2400.0; // 2400 kg por m³ de concreto

      final fechaEmision = DateTime.now().toIso8601String().split('T').first;

      final payload = {
        'personaId': personaId,
        'personaToken': personaToken,
        'fileName': fileName,
        'documentBody': {
          'ublVersion': '2.0',
          'tipoDoc': '09',
          'serie': serie,
          'correlativo': correlativo.toString(),
          'fechaEmision': '${fechaEmision}T00:00:00-05:00',
          'fechaInicioTraslado': '${fechaEmision}T00:00:00-05:00',
          'motivoTraslado': '01', // Venta
          'descripcionMotivo': 'VENTA DE CONCRETO PREMEZCLADO',
          'modalidadTraslado': '02', // Transporte privado
          'pesoBrutoTotal': pesoKilos,
          'unidadMedidaPeso': 'KGM',
          'numBultos': 1,
          'remitente': {
            'tipoDoc': '6',
            'numDoc': rucEmisor,
            'rznSocial': razonSocialEmisor,
          },
          'destinatario': {
            'tipoDoc': clienteDoc.length == 11 ? '6' : '1',
            'numDoc': clienteDoc,
            'rznSocial': clienteNombre,
          },
          'envio': {
            'partida': {
              'ubigeo': '040101',
              'direccion': direccionEmisor,
            },
            'llegada': {
              'ubigeo': '040101',
              'direccion': direccionLlegada,
            },
            'vehiculo': {
              'placa': placaMixer,
            },
            'conductor': {
              'tipoDoc': '1',
              'numDoc': choferDni,
              'nombres': choferNombre,
              'licencia': choferLicencia,
            },
          },
          'details': [
            {
              'codigo': 'CONC-GRE',
              'descripcion': 'CONCRETO PREMEZCLADO',
              'unidad': 'MTQ',
              'cantidad': volumenM3,
            }
          ],
        },
      };

      final response = await http.post(
        Uri.parse('$baseUrl/personas/v1/sendBill'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 30));

      final resBody = jsonDecode(response.body);

      if (response.statusCode == 200 && (resBody['status'] == 'ACEPTADO' || resBody['status'] == 'OBSERVADO')) {
        final apisunatId = resBody['id'] ?? '';
        final xmlUrl = resBody['xml'] ?? '';
        final cdrUrl = resBody['cdr'] ?? '';
        final pdfUrl = '$baseUrl/documents/$apisunatId/getPDF/A4/$fileName.PDF';

        await _supabase.from('guias_remision').update({
          'estado_sunat': 'ACEPTADO',
          'apisunat_id': apisunatId,
          'xml_url': xmlUrl,
          'cdr_url': cdrUrl,
          'pdf_url': pdfUrl,
          'mensaje_sunat': 'Guía Aceptada por SUNAT',
        }).eq('id', guiaId);

        return {
          'exito': true,
          'estado': 'ACEPTADO',
          'mensaje': 'Guía Electrónica $fileName ACEPTADA por SUNAT',
          'pdf_url': pdfUrl,
          'xml_url': xmlUrl,
          'cdr_url': cdrUrl,
        };
      } else {
        String detalleError = 'Error al emitir GRE ante SUNAT';
        if (resBody['faults'] != null && (resBody['faults'] as List).isNotEmpty) {
          final fault = resBody['faults'][0];
          detalleError = 'Código ${fault['code'] ?? ''}: ${fault['message'] ?? 'Rechazado por SUNAT'}';
        } else if (resBody['error'] != null) {
          detalleError = resBody['error']['message'] ?? resBody['error'].toString();
        } else if (resBody['message'] != null) {
          detalleError = resBody['message'].toString();
        }

        await _supabase.from('guias_remision').update({
          'estado_sunat': 'ERROR',
          'mensaje_sunat': detalleError,
        }).eq('id', guiaId);

        return {
          'exito': false,
          'estado': 'ERROR',
          'mensaje': detalleError,
        };
      }
    } catch (e) {
      final err = 'Excepción al enviar GRE a SUNAT: $e';
      await _supabase.from('guias_remision').update({
        'estado_sunat': 'ERROR',
        'mensaje_sunat': err,
      }).eq('id', guiaId);

      return {
        'exito': false,
        'estado': 'ERROR',
        'mensaje': err,
      };
    }
  }

  // ────────────────────────────────────────────────────────────────────────
  // 6. CONSULTAR DETALLE Y URLS DE PDF OFICIALES
  // ────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> obtenerDetalleDocumento(String docId) async {
    try {
      final res = await http.get(
        Uri.parse('$baseUrl/documents/$docId/getById?personaId=$personaId&personaToken=$personaToken'),
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('Error al obtener documento de APISUNAT: $e');
    }
    return null;
  }

  // ────────────────────────────────────────────────────────────────────────
  // 7. CONSTRUIR PAYLOAD DE PDF DE FACTURA/BOLETA (MULTI-ÍTEM + GUÍAS)
  // ────────────────────────────────────────────────────────────────────────
  Map<String, dynamic> construirDatosPdfFactura({
    required Map<String, dynamic>? facturaData,
    Map<String, dynamic>? cotizacion,
    List<dynamic>? cotizacionItems,
    Map<String, dynamic>? ventaFallback,
    List<Map<String, dynamic>>? guiasAsociadas,
    double? volumenFallback,
  }) {
    final tipoDoc = (facturaData?['tipo_comprobante'] ?? '01').toString();
    final serie = (facturaData?['serie'] ?? (tipoDoc == '01' ? 'F001' : 'B001')).toString();
    final correlativo = (facturaData != null && facturaData['correlativo'] != null)
        ? facturaData['correlativo'].toString().padLeft(8, '0')
        : '00000000';

    final items = cotizacionItems ?? (cotizacion?['cotizacion_items'] as List?) ?? [];
    final montoFactura = ((facturaData?['monto_total'] ?? 0) as num).toDouble();
    final totalCot = cotizacion != null
        ? calcularTotalCotizacion(cotizacion, items)
        : montoFactura;
    final total = montoFactura > 0 ? montoFactura : totalCot;
    final subtotal = double.parse((total / 1.18).toStringAsFixed(2));
    final igv = double.parse((total - subtotal).toStringAsFixed(2));

    final fechaEmision = (facturaData?['created_at'] != null)
        ? facturaData!['created_at'].toString().split('T').first
        : DateTime.now().toIso8601String().split('T').first;

    final guiasStr = (guiasAsociadas ?? [])
        .map((g) => formatearGuia(g))
        .where((s) => s.isNotEmpty)
        .join(', ');

    final cotRef = (cotizacion?['numero_cotizacion'] ?? ventaFallback?['orden_pedido'] ?? '').toString().trim();

    double rawSumItems = 0.0;
    for (final it in items) {
      final m = it is Map ? it : <dynamic, dynamic>{};
      final c = extraerCantidadItem(m);
      final p = extraerPrecioItem(m);
      rawSumItems += c * p;
    }

    final List<Map<String, String>> pdfItems = [];
    if (items.isNotEmpty && rawSumItems > 0 && (rawSumItems - total).abs() < 0.50) {
      for (int i = 0; i < items.length; i++) {
        final it = items[i];
        final m = it is Map ? it : <dynamic, dynamic>{};
        final cant = extraerCantidadItem(m);
        final pConIgv = extraerPrecioItem(m);
        final itemTotalConIgv = cant * pConIgv;
        final itemSubSinIgv = itemTotalConIgv / 1.18;
        final vUnitSinIgv = cant > 0 ? (itemSubSinIgv / cant) : 0.0;

        String desc = (it['descripcion'] ?? 'CONCRETO PREMEZCLADO').toString().trim();
        final elem = (it['elemento'] ?? '').toString().trim();
        final slump = (it['slump'] ?? '').toString().trim();
        final cemento = (it['tipo_cemento'] ?? '').toString().trim();
        final extras = <String>[
          if (elem.isNotEmpty && !desc.toUpperCase().contains(elem.toUpperCase())) 'ELEM: $elem',
          if (slump.isNotEmpty) 'SLUMP: $slump',
          if (cemento.isNotEmpty) 'CEM: $cemento',
        ];
        if (extras.isNotEmpty) {
          desc = '$desc\n${extras.join('  |  ')}';
        }

        pdfItems.add({
          'codigo': (it['codigo'] ?? 'CONC0${i + 1}').toString(),
          'descripcion': desc,
          'cantidad': formatearCantidadCotizacion(cant),
          'unidad': (it['unidad'] ?? 'M3').toString().replaceAll('³', '3').toUpperCase(),
          'unitario': vUnitSinIgv.toStringAsFixed(2),
          'total_item': itemSubSinIgv.toStringAsFixed(2),
        });
      }
    } else {
      final vol = volumenFallback ??
          double.tryParse((ventaFallback?['volumen'] ?? '0').toString()) ??
          items.fold<double>(
            0.0,
            (s, it) => s + (it is Map ? extraerCantidadItem(it) : 0.0),
          );
      final cantFinal = vol > 0 ? vol : 1.0;
      final vUnitSinIgv = subtotal / cantFinal;

      String desc = 'CONCRETO PREMEZCLADO';
      if (items.isNotEmpty) {
        desc = items
            .map((it) => (it['descripcion'] ?? '').toString().trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .join(' / ');
      } else if (ventaFallback != null && (ventaFallback['diseno'] ?? '').toString().isNotEmpty) {
        desc = 'CONCRETO PREMEZCLADO ${ventaFallback['diseno']}';
        final elem = (ventaFallback['elemento'] ?? '').toString().trim();
        if (elem.isNotEmpty) desc = '$desc - $elem';
      }

      pdfItems.add({
        'codigo': 'CONC01',
        'descripcion': desc,
        'cantidad': cantFinal.toStringAsFixed(2),
        'unidad': 'M3',
        'unitario': vUnitSinIgv.toStringAsFixed(2),
        'total_item': subtotal.toStringAsFixed(2),
      });
    }

    return {
      'tipo_doc': tipoDoc,
      'serie_correlativo': '$serie - $correlativo',
      'fecha_emision': fechaEmision,
      'cliente_nombre': cotizacion?['cliente_nombre'] ?? ventaFallback?['nombre_razon_social'] ?? 'CLIENTE GENERAL',
      'cliente_documento': cotizacion?['cliente_documento'] ?? ventaFallback?['dni_ruc'] ?? '',
      'cliente_direccion': cotizacion?['cliente_direccion'] ?? cotizacion?['obra_direccion'] ?? ventaFallback?['direccion'] ?? 'AREQUIPA',
      'cotizacion_ref': cotRef,
      'guias_ref': guiasStr,
      'items': pdfItems,
      'subtotal': subtotal,
      'igv': igv,
      'total': total,
    };
  }
}
