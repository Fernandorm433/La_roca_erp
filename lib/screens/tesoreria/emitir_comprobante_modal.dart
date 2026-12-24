import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/cotizacion_pdf_generator.dart';
import '../../core/utils/sunat_pdf_generator.dart';
import '../../services/sunat_service.dart';

/// Modal reutilizable para emitir, visualizar, descargar PDF y enviar a SUNAT
/// Facturas (F001) y Boletas (B001), tanto desde Cotizaciones como desde Guías de Remisión.
/// Bloquea doble facturación y vincula automáticamente el comprobante con las Guías de Remisión.
class EmitirComprobanteModal extends StatefulWidget {
  final Map<String, dynamic>? cotizacion;
  final Map<String, dynamic>? ventaFallback;
  final List<Map<String, dynamic>>? guiasIniciales;
  final double? volumenDespachadoGuias;
  final List<String>? idsAlternativosVinculo;
  final String origen; // 'COTIZACION' | 'GUIA'

  const EmitirComprobanteModal({
    super.key,
    this.cotizacion,
    this.ventaFallback,
    this.guiasIniciales,
    this.volumenDespachadoGuias,
    this.idsAlternativosVinculo,
    this.origen = 'COTIZACION',
  });

  static Future<bool?> show(
    BuildContext context, {
    Map<String, dynamic>? cotizacion,
    Map<String, dynamic>? ventaFallback,
    List<Map<String, dynamic>>? guiasIniciales,
    double? volumenDespachadoGuias,
    List<String>? idsAlternativosVinculo,
    String origen = 'COTIZACION',
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EmitirComprobanteModal(
        cotizacion: cotizacion,
        ventaFallback: ventaFallback,
        guiasIniciales: guiasIniciales,
        volumenDespachadoGuias: volumenDespachadoGuias,
        idsAlternativosVinculo: idsAlternativosVinculo,
        origen: origen,
      ),
    );
  }

  @override
  State<EmitirComprobanteModal> createState() => _EmitirComprobanteModalState();
}

class _EmitirComprobanteModalState extends State<EmitirComprobanteModal> {
  final _sb = Supabase.instance.client;
  final _sunat = SunatService();
  final _fmt = NumberFormat('#,##0.00', 'es_PE');

  bool _loading = true;
  bool _procesando = false;
  bool _huboCambios = false;

  Map<String, dynamic>? _cot;
  List<dynamic> _items = [];
  Map<String, dynamic>? _factura;
  List<Map<String, dynamic>> _guias = [];

  String _tipoDoc = '01'; // '01' Factura (F001) | '03' Boleta (B001)
  late TextEditingController _nombreCtrl;
  late TextEditingController _docCtrl;
  late TextEditingController _dirCtrl;
  late TextEditingController _totalCtrl;
  late TextEditingController _precioM3Ctrl;

  bool _usarVolumenGuias = false;

  @override
  void initState() {
    super.initState();
    _cot = widget.cotizacion != null ? Map<String, dynamic>.from(widget.cotizacion!) : null;
    _nombreCtrl = TextEditingController();
    _docCtrl = TextEditingController();
    _dirCtrl = TextEditingController();
    _totalCtrl = TextEditingController();
    _precioM3Ctrl = TextEditingController();
    _inicializar();
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _docCtrl.dispose();
    _dirCtrl.dispose();
    _totalCtrl.dispose();
    _precioM3Ctrl.dispose();
    super.dispose();
  }

  String get _serie => _tipoDoc == '01' ? 'F001' : 'B001';

  String get _targetId {
    if (_cot != null && _cot!['id'] != null) return _cot!['id'].toString();
    if (widget.ventaFallback != null && widget.ventaFallback!['id'] != null) {
      return widget.ventaFallback!['id'].toString();
    }
    if (_guias.isNotEmpty && _guias.first['id'] != null) {
      return _guias.first['id'].toString();
    }
    return '';
  }

  List<String> get _candidateIds {
    final ids = <String>[
      if (_cot?['id'] != null) _cot!['id'].toString(),
      if (widget.ventaFallback?['id'] != null) widget.ventaFallback!['id'].toString(),
      ...?widget.idsAlternativosVinculo,
      ..._guias.map((g) => g['id']?.toString() ?? ''),
      ..._guias.map((g) => g['cotizacion_id']?.toString() ?? ''),
    ];
    return ids.where((e) => e.trim().isNotEmpty).toSet().toList();
  }

  double get _volumenCotizado {
    double v = 0;
    for (final it in _items) {
      if ((it['tipo'] ?? 'concreto').toString().toLowerCase().contains('concreto')) {
        v += it is Map ? extraerCantidadItem(it) : (double.tryParse(it['cantidad']?.toString() ?? '0') ?? 0);
      }
    }
    if (v <= 0 && widget.ventaFallback != null) {
      v = double.tryParse(widget.ventaFallback!['volumen']?.toString() ?? '0') ?? 0;
    }
    return v;
  }

  double get _precioPromedioM3Cotizado {
    final concretoItems = _items
        .where((it) => (it['tipo'] ?? 'concreto').toString().toLowerCase().contains('concreto'))
        .toList();
    if (concretoItems.isEmpty) return 0;
    final first = concretoItems.first;
    return first is Map ? extraerPrecioItem(first) : (double.tryParse(first['precio_unitario']?.toString() ?? '0') ?? 0);
  }

  Future<void> _inicializar() async {
    setState(() => _loading = true);
    try {
      // 1. Si no vino cotización pero la venta tiene orden_pedido = COT-..., buscarla
      if (_cot == null && widget.ventaFallback != null) {
        final op = (widget.ventaFallback!['orden_pedido'] ?? '').toString().trim();
        if (op.toUpperCase().startsWith('COT-')) {
          final cotDb = await _sb
              .from('cotizaciones')
              .select('*, cotizacion_items(*)')
              .eq('numero_cotizacion', op)
              .maybeSingle();
          if (cotDb != null) {
            _cot = Map<String, dynamic>.from(cotDb);
          }
        }
      }

      // 2. Cargar ítems de cotización si faltan
      if (_cot != null) {
        if (_cot!['cotizacion_items'] is List && (_cot!['cotizacion_items'] as List).isNotEmpty) {
          _items = List<dynamic>.from(_cot!['cotizacion_items']);
        } else {
          final its = await _sb
              .from('cotizacion_items')
              .select()
              .eq('cotizacion_id', _cot!['id'])
              .order('orden', ascending: true);
          _items = List<dynamic>.from(its);
        }
      }

      // 3. Cargar guías vinculadas
      final guiasDb = await _sunat.buscarGuiasVinculadas(
        cotizacionId: _cot?['id']?.toString(),
        numeroCotizacion: _cot?['numero_cotizacion']?.toString(),
        ventaIdsExtra: [
          if (widget.ventaFallback?['id'] != null) widget.ventaFallback!['id'].toString(),
          ...?widget.idsAlternativosVinculo,
        ],
      );
      final Map<String, Map<String, dynamic>> mapGuias = {};
      for (final g in [...?widget.guiasIniciales, ...guiasDb]) {
        if (g['id'] != null) mapGuias[g['id'].toString()] = g;
      }
      _guias = mapGuias.values.toList();

      // 4. Buscar factura existente (bloqueo de doble facturación)
      _factura = await _sunat.buscarFacturaVinculada(_candidateIds);

      // 5. Inicializar campos de cliente y montos
      final nombre = (_cot?['cliente_nombre'] ?? widget.ventaFallback?['nombre_razon_social'] ?? '').toString().trim();
      final doc = (_cot?['cliente_documento'] ?? widget.ventaFallback?['dni_ruc'] ?? '').toString().trim();
      final dir = (_cot?['cliente_direccion'] ?? _cot?['obra_direccion'] ?? widget.ventaFallback?['direccion'] ?? 'AREQUIPA').toString().trim();

      _nombreCtrl.text = nombre;
      _docCtrl.text = doc;
      _dirCtrl.text = dir;

      if (_factura != null) {
        _tipoDoc = (_factura!['tipo_comprobante'] ?? (doc.length == 11 ? '01' : '03')).toString();
        final montoF = ((_factura!['monto_total'] ?? 0) as num).toDouble();
        _totalCtrl.text = montoF.toStringAsFixed(2);
      } else {
        final tipoCompCot = (_cot?['tipo_comprobante'] ?? widget.ventaFallback?['tipo_documento'] ?? '').toString().toUpperCase();
        if (doc.length == 11) {
          _tipoDoc = tipoCompCot.contains('BOLETA') ? '03' : '01';
        } else {
          _tipoDoc = '03';
        }

        if (_cot != null) {
          final totalCot = SunatService.calcularTotalCotizacion(_cot!, _items);
          _totalCtrl.text = totalCot.toStringAsFixed(2);
          final pM3 = _precioPromedioM3Cotizado;
          if (pM3 > 0) _precioM3Ctrl.text = pM3.toStringAsFixed(2);
        } else {
          final vol = widget.volumenDespachadoGuias ?? _volumenCotizado;
          _precioM3Ctrl.text = '350.00';
          _totalCtrl.text = (vol * 350.0).toStringAsFixed(2);
        }
      }
    } catch (e) {
      debugPrint('Error inicializando modal de facturación: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  double get _totalActual => double.tryParse(_totalCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
  double get _subtotalActual => _totalActual / 1.18;
  double get _igvActual => _totalActual - _subtotalActual;
  bool get _estaAceptadoSunat =>
      (_factura?['estado_sunat'] ?? '').toString().toUpperCase() == 'ACEPTADO';

  Future<void> _guardarCambiosClienteSiAplica() async {
    final nombre = _nombreCtrl.text.trim();
    final doc = _docCtrl.text.trim();
    final dir = _dirCtrl.text.trim();

    if (_cot != null && _cot!['id'] != null) {
      final cambio = nombre != (_cot!['cliente_nombre'] ?? '') ||
          doc != (_cot!['cliente_documento'] ?? '') ||
          dir != (_cot!['cliente_direccion'] ?? '');
      if (cambio) {
        try {
          await _sb.from('cotizaciones').update({
            'cliente_nombre': nombre,
            'cliente_documento': doc,
            'cliente_direccion': dir,
            'cliente_tipo_documento': doc.length == 11 ? 'RUC' : 'DNI',
          }).eq('id', _cot!['id']);
          _cot!['cliente_nombre'] = nombre;
          _cot!['cliente_documento'] = doc;
          _cot!['cliente_direccion'] = dir;
        } catch (_) {}
      }
    } else if (widget.ventaFallback != null && widget.ventaFallback!['id'] != null) {
      try {
        await _sb.from('ventas_programacion').update({
          'nombre_razon_social': nombre,
          'dni_ruc': doc,
          'direccion': dir,
        }).eq('id', widget.ventaFallback!['id']);
        widget.ventaFallback!['nombre_razon_social'] = nombre;
        widget.ventaFallback!['dni_ruc'] = doc;
        widget.ventaFallback!['direccion'] = dir;
      } catch (_) {}
    }
  }

  bool _validarAntesDeRegistrar() {
    if (_targetId.isEmpty) {
      _snack('No se encontró identificador de cotización o guía.', err: true);
      return false;
    }
    final doc = _docCtrl.text.trim();
    if (_tipoDoc == '01' && doc.length != 11) {
      _snack('Para Factura (F001) el cliente debe tener un RUC de 11 dígitos.', err: true);
      return false;
    }
    if (_totalActual <= 0) {
      _snack('El importe total debe ser mayor a S/ 0.00.', err: true);
      return false;
    }
    return true;
  }

  Future<Map<String, dynamic>?> _asegurarRegistroLocal() async {
    if (_estaAceptadoSunat) return _factura;
    if (!_validarAntesDeRegistrar()) return null;

    await _guardarCambiosClienteSiAplica();

    final esAnticipada = _guias.isEmpty && widget.origen == 'COTIZACION';
    final reg = await _sunat.registrarFacturaLocal(
      cotizacionId: _targetId,
      tipoDoc: _tipoDoc,
      serie: _serie,
      montoTotal: _totalActual,
      anticipada: esAnticipada,
      idsAlternativosVinculo: _candidateIds,
    );

    if (reg != null && mounted) {
      setState(() {
        _factura = reg;
        _huboCambios = true;
      });
    }
    return reg;
  }

  Future<void> _descargarPdfLocal() async {
    setState(() => _procesando = true);
    try {
      final reg = await _asegurarRegistroLocal();
      if (reg == null) return;

      final volRef = _usarVolumenGuias && (widget.volumenDespachadoGuias ?? 0) > 0
          ? widget.volumenDespachadoGuias
          : (widget.volumenDespachadoGuias ?? _volumenCotizado);

      final dataPdf = _sunat.construirDatosPdfFactura(
        facturaData: reg,
        cotizacion: _cot,
        cotizacionItems: _items,
        ventaFallback: widget.ventaFallback,
        guiasAsociadas: _guias,
        volumenFallback: volRef,
      );

      final pdfBytes = await SunatPdfGenerator.generarFactura(dataPdf);
      final fileName = '${reg['serie']}_${reg['correlativo'].toString().padLeft(8, '0')}.pdf';
      await Printing.sharePdf(bytes: pdfBytes, filename: fileName);
      _snack('Comprobante ${SunatService.formatearComprobante(reg)} generado correctamente.');
    } catch (e) {
      _snack('Error al generar PDF: $e', err: true);
    } finally {
      if (mounted) setState(() => _procesando = false);
    }
  }

  Future<void> _abrirUrl(String? url) async {
    if (url == null || url.isEmpty) {
      await _descargarPdfLocal();
      return;
    }
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      await _descargarPdfLocal();
    }
  }

  Future<void> _enviarASunat() async {
    if (!_validarAntesDeRegistrar()) return;

    setState(() => _procesando = true);
    final reg = await _asegurarRegistroLocal();
    setState(() => _procesando = false);
    if (reg == null || !mounted) return;

    final numComp = SunatService.formatearComprobante(reg);
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.cloud_upload_rounded, color: AppColors.primary, size: 26),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Enviar a SUNAT',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
            ),
          ],
        ),
        content: Text(
          '¿Confirmas enviar oficialmente el comprobante $numComp por S/ ${_fmt.format(_totalActual)} a SUNAT (PRODUCCIÓN)?\n\n'
          'Cliente: ${_nombreCtrl.text.trim()}\n'
          'Doc: ${_docCtrl.text.trim()}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Sí, Enviar a SUNAT'),
          ),
        ],
      ),
    );

    if (confirmar != true || !mounted) return;

    setState(() => _procesando = true);
    final res = await _sunat.enviarFacturaASunat(reg['id'].toString());
    if (!mounted) return;

    // Recargar registro actualizado
    final recargada = await _sb
        .from('facturacion_sunat')
        .select()
        .eq('id', reg['id'])
        .maybeSingle();

    setState(() {
      if (recargada != null) _factura = recargada;
      _huboCambios = true;
      _procesando = false;
    });

    if (res['exito'] == true) {
      _snack(res['mensaje'] ?? 'Comprobante aceptado por SUNAT');
    } else if (mounted) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.error_outline_rounded, color: AppColors.error, size: 26),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Observado / Rechazado',
                  style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.error, fontSize: 17),
                ),
              ),
            ],
          ),
          content: Text(res['mensaje']?.toString() ?? 'Error al validar con SUNAT'),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              child: const Text('Entendido'),
            ),
          ],
        ),
      );
    }
  }

  void _snack(String msg, {bool err = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: err ? AppColors.error : AppColors.success,
      ),
    );
  }

  void _aplicarModoMonto(bool porGuias) {
    final volGuias = widget.volumenDespachadoGuias ?? 0;
    if (_cot == null || volGuias <= 0) return;

    setState(() {
      _usarVolumenGuias = porGuias;
      if (porGuias) {
        final pM3 = double.tryParse(_precioM3Ctrl.text) ?? _precioPromedioM3Cotizado;
        // Sumar servicios adicionales (ej. bomba) si existen en la cotización
        double serviciosExtra = 0;
        for (final it in _items) {
          if (!(it['tipo'] ?? 'concreto').toString().toLowerCase().contains('concreto')) {
            final c = double.tryParse(it['cantidad']?.toString() ?? '0') ?? 0;
            final p = double.tryParse(it['precio_unitario']?.toString() ?? '0') ?? 0;
            serviciosExtra += c * p;
          }
        }
        _totalCtrl.text = ((volGuias * pM3) + serviciosExtra).toStringAsFixed(2);
      } else {
        final totalCot = SunatService.calcularTotalCotizacion(_cot!, _items);
        _totalCtrl.text = totalCot.toStringAsFixed(2);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final cotNro = _cot?['numero_cotizacion']?.toString() ??
        widget.ventaFallback?['orden_pedido']?.toString() ??
        '';
    final guiasTexto = _guias.map((g) => SunatService.formatearGuia(g)).where((s) => s.isNotEmpty).join(', ');
    final volGuias = widget.volumenDespachadoGuias ?? 0;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        child: _loading
            ? const SizedBox(
                height: 260,
                child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),

                    // CABECERA
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.blueLight,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.receipt_long_rounded, color: AppColors.primary, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _factura != null
                                    ? 'Comprobante ${SunatService.formatearComprobante(_factura)}'
                                    : 'Emitir Comprobante SUNAT',
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.primaryDark,
                                ),
                              ),
                              Text(
                                widget.origen == 'GUIA'
                                    ? 'Origen: Guías de Remisión${cotNro.isNotEmpty ? ' · $cotNro' : ''}'
                                    : 'Origen: Cotización ${cotNro.isNotEmpty ? cotNro : 'Directa'}',
                                style: const TextStyle(fontSize: 12, color: AppColors.grey, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(context, _huboCambios),
                          icon: const Icon(Icons.close_rounded, color: AppColors.grey),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // BANNER DE ESTADO / BLOQUEO DE DOBLE FACTURACIÓN
                    if (_factura != null) _buildBannerFacturaExistente(),

                    // VÍNCULO AUTOMÁTICO CON COTIZACIÓN Y GUÍAS DE REMISIÓN
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.greyBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (cotNro.isNotEmpty)
                            Row(
                              children: [
                                const Icon(Icons.request_quote_outlined, size: 15, color: AppColors.primary),
                                const SizedBox(width: 6),
                                Text(
                                  'Cotización vinculada: $cotNro',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primaryDark),
                                ),
                              ],
                            ),
                          if (cotNro.isNotEmpty) const SizedBox(height: 4),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.local_shipping_outlined, size: 15, color: Color(0xFF0284C7)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  guiasTexto.isNotEmpty
                                      ? 'Guías vinculadas: $guiasTexto'
                                      : 'Sin Guías emitidas aún — el N° de factura se vinculará automáticamente cuando salgan sus Guías de Remisión.',
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    // SELECTOR FACTURA F001 vs BOLETA B001
                    const Text(
                      'TIPO DE COMPROBANTE',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.grey, letterSpacing: 0.6),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: _tipoCard(
                            codigo: '01',
                            titulo: 'Factura (F001)',
                            subtitulo: 'Requiere RUC (11 díg.)',
                            icono: Icons.domain_rounded,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _tipoCard(
                            codigo: '03',
                            titulo: 'Boleta (B001)',
                            subtitulo: 'DNI o RUC',
                            icono: Icons.person_outline_rounded,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // DATOS DEL CLIENTE
                    const Text(
                      'DATOS DEL RECEPTOR',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.grey, letterSpacing: 0.6),
                    ),
                    const SizedBox(height: 8),
                    _inputField(
                      controller: _docCtrl,
                      label: _tipoDoc == '01' ? 'RUC del Cliente (11 dígitos)' : 'DNI / RUC del Cliente',
                      icon: Icons.badge_outlined,
                      enabled: !_estaAceptadoSunat,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (_tipoDoc == '01' && _docCtrl.text.trim().length != 11)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, left: 4),
                        child: Text(
                          '⚠️ RUC actual tiene ${_docCtrl.text.trim().length} dígitos. SUNAT exige 11 dígitos para Factura F001.',
                          style: const TextStyle(fontSize: 11, color: AppColors.error, fontWeight: FontWeight.w600),
                        ),
                      ),
                    const SizedBox(height: 10),
                    _inputField(
                      controller: _nombreCtrl,
                      label: 'Razón Social / Nombre Completo',
                      icon: Icons.business_outlined,
                      enabled: !_estaAceptadoSunat,
                    ),
                    const SizedBox(height: 10),
                    _inputField(
                      controller: _dirCtrl,
                      label: 'Dirección Fiscal / Obra',
                      icon: Icons.location_on_outlined,
                      enabled: !_estaAceptadoSunat,
                    ),
                    const SizedBox(height: 14),

                    // OPCIÓN DE CÁLCULO CUANDO VIENE DE GUÍAS Y DIFIERE EL VOLUMEN
                    if (!_estaAceptadoSunat && _cot != null && volGuias > 0 && (volGuias - _volumenCotizado).abs() > 0.05) ...[
                      const Text(
                        'BASE DE FACTURACIÓN',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.grey, letterSpacing: 0.6),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: Text('Cotización (${_volumenCotizado.toStringAsFixed(1)} m³)'),
                              selected: !_usarVolumenGuias,
                              onSelected: (_) => _aplicarModoMonto(false),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: Text('Guías (${volGuias.toStringAsFixed(1)} m³)'),
                              selected: _usarVolumenGuias,
                              onSelected: (_) => _aplicarModoMonto(true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],

                    // SI ES DESPACHO DIRECTO SIN COTIZACIÓN: PERMITIR INGRESAR PRECIO POR M3
                    if (!_estaAceptadoSunat && _cot == null) ...[
                      Row(
                        children: [
                          Expanded(
                            child: _inputField(
                              controller: _precioM3Ctrl,
                              label: 'Precio por m³ (inc. IGV)',
                              icon: Icons.monetization_on_outlined,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (v) {
                                final p = double.tryParse(v) ?? 0;
                                final vol = volGuias > 0 ? volGuias : _volumenCotizado;
                                setState(() {
                                  _totalCtrl.text = (p * (vol > 0 ? vol : 1)).toStringAsFixed(2);
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _inputField(
                              controller: _totalCtrl,
                              label: 'Total S/ (inc. IGV)',
                              icon: Icons.calculate_outlined,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],

                    // DETALLE DE PRODUCTOS DE LA COTIZACIÓN
                    if (_items.isNotEmpty) ...[
                      const Text(
                        'DETALLE DE ÍTEMS',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.grey, letterSpacing: 0.6),
                      ),
                      const SizedBox(height: 6),
                      ..._items.map((it) {
                        final cant = double.tryParse(it['cantidad']?.toString() ?? '0') ?? 0;
                        final pUnit = double.tryParse(it['precio_unitario']?.toString() ?? '0') ?? 0;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.greyBorder),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (it['descripcion'] ?? 'Concreto').toString(),
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: AppColors.primaryDark),
                                    ),
                                    Text(
                                      '${cant.toStringAsFixed(cant % 1 == 0 ? 0 : 2)} ${it['unidad'] ?? 'M³'} × S/ ${_fmt.format(pUnit)} (inc. IGV)',
                                      style: const TextStyle(fontSize: 11, color: AppColors.grey),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                'S/ ${_fmt.format(cant * pUnit)}',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.primaryDark),
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 8),
                    ],

                    // RESUMEN FINANCIERO
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0F9FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFBAE6FD)),
                      ),
                      child: Column(
                        children: [
                          _filaMonto('Op. Gravada (Sin IGV):', 'S/ ${_fmt.format(_subtotalActual)}'),
                          const SizedBox(height: 4),
                          _filaMonto('I.G.V. (18%):', 'S/ ${_fmt.format(_igvActual)}'),
                          const Divider(height: 14, color: Color(0xFFBAE6FD)),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'IMPORTE TOTAL:',
                                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: AppColors.primaryDark),
                              ),
                              Text(
                                'S/ ${_fmt.format(_totalActual)}',
                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 19, color: AppColors.primary),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // BOTONES DE ACCIÓN
                    if (_procesando)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: CircularProgressIndicator(color: AppColors.primary),
                        ),
                      )
                    else if (_estaAceptadoSunat)
                      Column(
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: () => _abrirUrl(_factura?['pdf_url']?.toString()),
                              icon: const Icon(Icons.picture_as_pdf_rounded),
                              label: const Text('Ver PDF Oficial SUNAT', style: TextStyle(fontWeight: FontWeight.bold)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.success,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _descargarPdfLocal,
                                  icon: const Icon(Icons.download_rounded, size: 17),
                                  label: const Text('PDF Corporativo'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.primary,
                                    side: const BorderSide(color: AppColors.primary),
                                    padding: const EdgeInsets.symmetric(vertical: 11),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ),
                              if ((_factura?['xml_url'] ?? '').toString().isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () => _abrirUrl(_factura?['xml_url']?.toString()),
                                    icon: const Icon(Icons.code_rounded, size: 17),
                                    label: const Text('Descargar XML'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColors.primaryDark,
                                      side: const BorderSide(color: AppColors.greyBorder),
                                      padding: const EdgeInsets.symmetric(vertical: 11),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      )
                    else
                      Column(
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _enviarASunat,
                              icon: const Icon(Icons.send_rounded, size: 18),
                              label: Text(
                                _factura != null
                                    ? 'Enviar ${SunatService.formatearComprobante(_factura)} a SUNAT'
                                    : 'Emitir y Enviar a SUNAT ($_serie)',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _descargarPdfLocal,
                              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                              label: Text(
                                _factura != null
                                    ? 'Descargar PDF (${SunatService.formatearComprobante(_factura)})'
                                    : 'Guardar Borrador y Descargar PDF',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.primary,
                                side: const BorderSide(color: AppColors.primary, width: 1.4),
                                padding: const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildBannerFacturaExistente() {
    final estado = (_factura?['estado_sunat'] ?? 'PENDIENTE').toString().toUpperCase();
    final comp = SunatService.formatearComprobante(_factura);
    Color color = AppColors.warning;
    IconData icon = Icons.lock_clock_rounded;
    String texto = 'Borrador $comp reservado (doble facturación bloqueada). Falta enviar a SUNAT.';

    if (estado == 'ACEPTADO') {
      color = AppColors.success;
      icon = Icons.verified_rounded;
      texto = 'Comprobante $comp ACEPTADO por SUNAT. Doble facturación bloqueada.';
    } else if (estado == 'ERROR') {
      color = AppColors.error;
      icon = Icons.error_outline_rounded;
      texto = 'Comprobante $comp con observación: ${_factura?['mensaje_sunat'] ?? 'Error SUNAT'}. Corrija y reintente.';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              texto,
              style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tipoCard({
    required String codigo,
    required String titulo,
    required String subtitulo,
    required IconData icono,
  }) {
    final activo = _tipoDoc == codigo;
    return InkWell(
      onTap: _estaAceptadoSunat ? null : () => setState(() => _tipoDoc = codigo),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: activo ? AppColors.primary.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: activo ? AppColors.primary : AppColors.greyBorder,
            width: activo ? 1.8 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icono, size: 20, color: activo ? AppColors.primary : AppColors.grey),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: activo ? AppColors.primary : AppColors.primaryDark,
                    ),
                  ),
                  Text(
                    subtitulo,
                    style: const TextStyle(fontSize: 10.5, color: AppColors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inputField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool enabled = true,
    TextInputType? keyboardType,
    void Function(String)? onChanged,
  }) {
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: keyboardType,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.primaryDark),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 12.5, color: AppColors.grey),
        prefixIcon: Icon(icon, size: 19, color: AppColors.primary),
        isDense: true,
        filled: true,
        fillColor: enabled ? Colors.white : const Color(0xFFF8FAFC),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.greyBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.greyBorder),
        ),
      ),
    );
  }

  Widget _filaMonto(String label, String valor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), fontWeight: FontWeight.w600)),
        Text(valor, style: const TextStyle(fontSize: 13, color: AppColors.primaryDark, fontWeight: FontWeight.w700)),
      ],
    );
  }
}
