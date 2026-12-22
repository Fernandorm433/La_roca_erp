import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/sunat_pdf_generator.dart';
import '../../services/sunat_service.dart';
import 'emitir_comprobante_modal.dart';

class _GrupoGuiaFacturable {
  final String keyId; // cotizacion.id si existe, si no venta.id o guia.id
  final Map<String, dynamic>? cotizacion;
  final Map<String, dynamic>? venta;
  final List<Map<String, dynamic>> guias;
  final int cantidadViajes;
  final double volumenDespachado;
  final List<String> candidateIds;
  Map<String, dynamic>? factura;

  _GrupoGuiaFacturable({
    required this.keyId,
    this.cotizacion,
    this.venta,
    required this.guias,
    required this.cantidadViajes,
    required this.volumenDespachado,
    required this.candidateIds,
    this.factura,
  });

  String get clienteNombre =>
      (cotizacion?['cliente_nombre'] ??
              venta?['nombre_razon_social'] ??
              (guias.isNotEmpty ? guias.first['cliente_nombre'] : null) ??
              'Sin cliente')
          .toString();

  String get clienteDoc =>
      (cotizacion?['cliente_documento'] ??
              venta?['dni_ruc'] ??
              (guias.isNotEmpty ? guias.first['cliente_documento'] : null) ??
              '')
          .toString();

  String get referenciaOrden =>
      (cotizacion?['numero_cotizacion'] ?? venta?['orden_pedido'] ?? '').toString().trim();

  double get montoEstimado {
    if (factura != null && ((factura!['monto_total'] ?? 0) as num).toDouble() > 0) {
      return ((factura!['monto_total'] ?? 0) as num).toDouble();
    }
    if (cotizacion != null) {
      final items = cotizacion!['cotizacion_items'] as List? ?? [];
      return SunatService.calcularTotalCotizacion(cotizacion!, items);
    }
    return 0.0;
  }

  String get guiasResumen =>
      guias.map((g) => SunatService.formatearGuia(g)).where((s) => s.isNotEmpty).join(', ');
}

class FacturacionSunatPage extends StatefulWidget {
  const FacturacionSunatPage({super.key});

  @override
  State<FacturacionSunatPage> createState() => _FacturacionSunatPageState();
}

class _FacturacionSunatPageState extends State<FacturacionSunatPage>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  final SunatService _sunatService = SunatService();
  final _fmt = NumberFormat('#,##0.00', 'es_PE');
  final _searchCtrl = TextEditingController();

  late TabController _tabController;

  bool _isLoading = false;
  String _searchQuery = '';
  bool _incluirRecibosCot = false;
  String _filtroEstadoComprobantes = 'TODOS'; // TODOS | PENDIENTE | ACEPTADO | ERROR

  List<Map<String, dynamic>> _cotizacionesFacturables = [];
  List<_GrupoGuiaFacturable> _gruposGuias = [];
  List<Map<String, dynamic>> _comprobantesEmitidos = [];

  // Métricas
  double _montoPorFacturar = 0.0;
  double _montoBorradoresPendientes = 0.0;
  double _montoAceptadoSunat = 0.0;
  int _cantSinFacturar = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _cargarTodo();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargarTodo() async {
    setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        _supabase
            .from('cotizaciones')
            .select('*, cotizacion_items(*)')
            .order('created_at', ascending: false)
            .limit(200),
        _supabase
            .from('facturacion_sunat')
            .select()
            .order('created_at', ascending: false),
        _supabase
            .from('guias_remision')
            .select()
            .order('created_at', ascending: false),
        _supabase
            .from('ventas_programacion')
            .select()
            .order('created_at', ascending: false)
            .limit(200),
      ]);

      final cotizacionesRaw = List<Map<String, dynamic>>.from(results[0] as List);
      final facturasRaw = List<Map<String, dynamic>>.from(results[1] as List);
      final guiasRaw = List<Map<String, dynamic>>.from(results[2] as List);
      final ventasRaw = List<Map<String, dynamic>>.from(results[3] as List);

      // Cargar carguíos asociados a las ventas con comprobante
      final ventasFacturables = ventasRaw.where((v) {
        final t = (v['tipo_documento'] ?? '').toString().toUpperCase();
        return t == 'FACTURA' || t == 'BOLETA' || t.contains('GUIA');
      }).toList();

      List<Map<String, dynamic>> carguiosRaw = [];
      if (ventasFacturables.isNotEmpty) {
        try {
          final idsV = ventasFacturables.map((v) => v['id'].toString()).toList();
          final cRes = await _supabase
              .from('carguios_mixers')
              .select()
              .inFilter('id_venta', idsV);
          carguiosRaw = List<Map<String, dynamic>>.from(cRes as List);
        } catch (e) {
          debugPrint('Error cargando carguíos en facturación: $e');
        }
      }

      // Índices rápidos
      final Map<String, Map<String, dynamic>> cotPorId = {};
      final Map<String, Map<String, dynamic>> cotPorNumero = {};
      for (final c in cotizacionesRaw) {
        cotPorId[c['id'].toString()] = c;
        final nro = (c['numero_cotizacion'] ?? '').toString().trim();
        if (nro.isNotEmpty) cotPorNumero[nro] = c;
      }

      final Map<String, Map<String, dynamic>> ventaPorId = {
        for (final v in ventasRaw) v['id'].toString(): v,
      };

      // Mapear facturas por cotizacion_id priorizando ACEPTADO
      final Map<String, Map<String, dynamic>> facturaPorTarget = {};
      for (final f in facturasRaw) {
        final cid = (f['cotizacion_id'] ?? '').toString().trim();
        if (cid.isEmpty) continue;
        final prev = facturaPorTarget[cid];
        if (prev == null ||
            (prev['estado_sunat'] ?? '').toString().toUpperCase() != 'ACEPTADO') {
          facturaPorTarget[cid] = f;
        }
      }

      // Mapear guías por carguío y por cotizacion_id
      final Map<String, Map<String, dynamic>> guiaPorCarguio = {};
      final Map<String, List<Map<String, dynamic>>> guiasPorCotTarget = {};
      for (final g in guiasRaw) {
        final cgId = (g['carguio_id'] ?? '').toString().trim();
        if (cgId.isNotEmpty) guiaPorCarguio[cgId] = g;
        final ctId = (g['cotizacion_id'] ?? '').toString().trim();
        if (ctId.isNotEmpty) {
          guiasPorCotTarget.putIfAbsent(ctId, () => []).add(g);
        }
      }

      // Agrupar ventas y guías por Cotización (si orden_pedido == COT-...) o por Venta
      final Map<String, List<Map<String, dynamic>>> ventasPorCotId = {};
      for (final v in ventasRaw) {
        final op = (v['orden_pedido'] ?? '').toString().trim();
        if (op.isNotEmpty && cotPorNumero.containsKey(op)) {
          final cid = cotPorNumero[op]!['id'].toString();
          ventasPorCotId.putIfAbsent(cid, () => []).add(v);
        }
      }

      // 1. Construir lista de Cotizaciones con sus facturas y guías vinculadas
      final List<Map<String, dynamic>> listaCotizaciones = [];
      double porFacturar = 0.0;
      int cantSinFacturar = 0;

      for (final c in cotizacionesRaw) {
        final cid = c['id'].toString();
        final ventasDeCot = ventasPorCotId[cid] ?? [];
        final idsCandidatos = <String>[
          cid,
          ...ventasDeCot.map((v) => v['id'].toString()),
        ];

        // Reunir todas las guías asociadas a esta cotización o a sus despachos
        final Map<String, Map<String, dynamic>> guiasDeCotMap = {};
        for (final idCand in idsCandidatos) {
          for (final g in (guiasPorCotTarget[idCand] ?? const [])) {
            guiasDeCotMap[g['id'].toString()] = g;
          }
        }
        for (final cg in carguiosRaw) {
          final idV = cg['id_venta']?.toString() ?? '';
          if (idsCandidatos.contains(idV)) {
            final g = guiaPorCarguio[cg['id'].toString()];
            if (g != null) guiasDeCotMap[g['id'].toString()] = g;
          }
        }

        // Buscar factura asociada a la cotización o a cualquiera de sus ventas/guías
        Map<String, dynamic>? facturaAsociada = facturaPorTarget[cid];
        if (facturaAsociada == null) {
          for (final idCand in [...idsCandidatos, ...guiasDeCotMap.keys]) {
            if (facturaPorTarget.containsKey(idCand)) {
              facturaAsociada = facturaPorTarget[idCand];
              break;
            }
          }
        }

        final tipoComp = (c['tipo_comprobante'] ?? 'Factura').toString().trim().toUpperCase();
        final esRecibo = tipoComp == 'RECIBO';
        if (esRecibo && !_incluirRecibosCot && facturaAsociada == null) {
          continue;
        }

        final items = c['cotizacion_items'] as List? ?? [];
        final totalCalc = SunatService.calcularTotalCotizacion(c, items);
        final volTotal = items
            .where((i) => (i['tipo'] ?? 'concreto').toString().toLowerCase().contains('concreto'))
            .fold<double>(0.0, (s, i) => s + (double.tryParse(i['cantidad']?.toString() ?? '0') ?? 0));

        if (facturaAsociada == null) {
          porFacturar += totalCalc;
          cantSinFacturar++;
        }

        final enriched = Map<String, dynamic>.from(c);
        enriched['_total_calc'] = totalCalc;
        enriched['_volumen_calc'] = volTotal;
        enriched['_factura'] = facturaAsociada;
        enriched['_guias'] = guiasDeCotMap.values.toList();
        enriched['_candidate_ids'] = [...idsCandidatos, ...guiasDeCotMap.keys];
        listaCotizaciones.add(enriched);
      }

      // 2. Construir grupos facturables "Desde Guías de Remisión"
      final Map<String, List<Map<String, dynamic>>> carguiosPorGrupo = {};
      final Map<String, List<Map<String, dynamic>>> guiasPorGrupo = {};
      final Map<String, Map<String, dynamic>> cotPorGrupo = {};
      final Map<String, Map<String, dynamic>> ventaPrincipalPorGrupo = {};
      final Map<String, Set<String>> candidatosPorGrupo = {};

      for (final cg in carguiosRaw) {
        final idV = cg['id_venta']?.toString() ?? '';
        final venta = ventaPorId[idV];
        if (venta == null) continue;

        final op = (venta['orden_pedido'] ?? '').toString().trim();
        final cot = (op.isNotEmpty && cotPorNumero.containsKey(op)) ? cotPorNumero[op] : null;
        final groupKey = cot != null ? cot['id'].toString() : idV;

        if (cot != null) cotPorGrupo[groupKey] = cot;
        ventaPrincipalPorGrupo.putIfAbsent(groupKey, () => venta);
        carguiosPorGrupo.putIfAbsent(groupKey, () => []).add(cg);
        candidatosPorGrupo.putIfAbsent(groupKey, () => {}).addAll([
          groupKey,
          idV,
          if (cot != null) cot['id'].toString(),
        ]);

        final g = guiaPorCarguio[cg['id'].toString()];
        if (g != null) {
          guiasPorGrupo.putIfAbsent(groupKey, () => []).add(g);
          candidatosPorGrupo[groupKey]!.add(g['id'].toString());
        }
      }

      // Incluir también registros en guias_remision cuyos carguíos no entraron arriba
      for (final g in guiasRaw) {
        final ctId = (g['cotizacion_id'] ?? '').toString().trim();
        final cot = cotPorId[ctId];
        final venta = ventaPorId[ctId];
        String groupKey = ctId.isNotEmpty ? ctId : g['id'].toString();
        if (venta != null) {
          final op = (venta['orden_pedido'] ?? '').toString().trim();
          if (op.isNotEmpty && cotPorNumero.containsKey(op)) {
            groupKey = cotPorNumero[op]!['id'].toString();
            cotPorGrupo[groupKey] = cotPorNumero[op]!;
          }
          ventaPrincipalPorGrupo.putIfAbsent(groupKey, () => venta);
        } else if (cot != null) {
          cotPorGrupo[groupKey] = cot;
        }

        final listaG = guiasPorGrupo.putIfAbsent(groupKey, () => []);
        if (!listaG.any((x) => x['id'].toString() == g['id'].toString())) {
          listaG.add(g);
        }
        candidatosPorGrupo.putIfAbsent(groupKey, () => {}).addAll([
          groupKey,
          g['id'].toString(),
          if (ctId.isNotEmpty) ctId,
        ]);
      }

      final List<_GrupoGuiaFacturable> gruposGuias = [];
      final allGroupKeys = {...carguiosPorGrupo.keys, ...guiasPorGrupo.keys};
      for (final gk in allGroupKeys) {
        final cgs = carguiosPorGrupo[gk] ?? [];
        final gs = guiasPorGrupo[gk] ?? [];
        if (cgs.isEmpty && gs.isEmpty) continue;

        final volDesp = cgs.fold<double>(
          0.0,
          (s, c) => s + (double.tryParse((c['volumen_carguio'] ?? c['volumen'] ?? '0').toString()) ?? 0.0),
        );
        final cands = candidatosPorGrupo[gk]?.toList() ?? [gk];
        Map<String, dynamic>? factGrupo;
        for (final idC in cands) {
          if (facturaPorTarget.containsKey(idC)) {
            factGrupo = facturaPorTarget[idC];
            break;
          }
        }

        gruposGuias.add(_GrupoGuiaFacturable(
          keyId: gk,
          cotizacion: cotPorGrupo[gk],
          venta: ventaPrincipalPorGrupo[gk],
          guias: gs,
          cantidadViajes: cgs.isNotEmpty ? cgs.length : gs.length,
          volumenDespachado: volDesp,
          candidateIds: cands,
          factura: factGrupo,
        ));
      }

      // 3. Construir lista enriquecida de todos los comprobantes registrados en facturacion_sunat
      double montoBorradores = 0.0;
      double montoAceptado = 0.0;
      final List<Map<String, dynamic>> listaEmitidos = [];

      for (final f in facturasRaw) {
        final estado = (f['estado_sunat'] ?? 'PENDIENTE').toString().toUpperCase();
        final monto = ((f['monto_total'] ?? 0) as num).toDouble();
        if (estado == 'ACEPTADO') {
          montoAceptado += monto;
        } else {
          montoBorradores += monto;
        }

        final target = (f['cotizacion_id'] ?? '').toString().trim();
        Map<String, dynamic>? cot = cotPorId[target];
        final venta = ventaPorId[target];
        if (cot == null && venta != null) {
          final op = (venta['orden_pedido'] ?? '').toString().trim();
          if (op.isNotEmpty) cot = cotPorNumero[op];
        }

        final item = Map<String, dynamic>.from(f);
        item['_cotizacion'] = cot;
        item['_venta'] = venta;
        item['_guias'] = guiasPorGrupo[cot?['id']?.toString() ?? target] ??
            guiasPorCotTarget[target] ??
            <Map<String, dynamic>>[];
        listaEmitidos.add(item);
      }

      if (mounted) {
        setState(() {
          _cotizacionesFacturables = listaCotizaciones;
          _gruposGuias = gruposGuias;
          _comprobantesEmitidos = listaEmitidos;
          _montoPorFacturar = porFacturar;
          _montoBorradoresPendientes = montoBorradores;
          _montoAceptadoSunat = montoAceptado;
          _cantSinFacturar = cantSinFacturar;
        });
      }
    } catch (e) {
      debugPrint('Error cargando facturación unificada: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _abrirModalDesdeCotizacion(Map<String, dynamic> cot) async {
    final guias = List<Map<String, dynamic>>.from(cot['_guias'] as List? ?? []);
    final cands = List<String>.from(cot['_candidate_ids'] as List? ?? []);
    final changed = await EmitirComprobanteModal.show(
      context,
      cotizacion: cot,
      guiasIniciales: guias,
      idsAlternativosVinculo: cands,
      origen: 'COTIZACION',
    );
    if (changed == true) _cargarTodo();
  }

  Future<void> _abrirModalDesdeGuia(_GrupoGuiaFacturable grupo) async {
    final changed = await EmitirComprobanteModal.show(
      context,
      cotizacion: grupo.cotizacion,
      ventaFallback: grupo.venta,
      guiasIniciales: grupo.guias,
      volumenDespachadoGuias: grupo.volumenDespachado > 0 ? grupo.volumenDespachado : null,
      idsAlternativosVinculo: grupo.candidateIds,
      origen: 'GUIA',
    );
    if (changed == true) _cargarTodo();
  }

  Future<void> _descargarPdfComprobante(Map<String, dynamic> f) async {
    final estado = (f['estado_sunat'] ?? '').toString().toUpperCase();
    final pdfUrl = f['pdf_url']?.toString() ?? '';
    if (estado == 'ACEPTADO' && pdfUrl.isNotEmpty) {
      final uri = Uri.parse(pdfUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }

    try {
      final cot = f['_cotizacion'] as Map<String, dynamic>?;
      final venta = f['_venta'] as Map<String, dynamic>?;
      final guias = List<Map<String, dynamic>>.from(f['_guias'] as List? ?? []);
      final dataPdf = _sunatService.construirDatosPdfFactura(
        facturaData: f,
        cotizacion: cot,
        cotizacionItems: cot?['cotizacion_items'] as List?,
        ventaFallback: venta,
        guiasAsociadas: guias,
      );
      final bytes = await SunatPdfGenerator.generarFactura(dataPdf);
      await Printing.sharePdf(
        bytes: bytes,
        filename: '${f['serie']}_${f['correlativo'].toString().padLeft(8, '0')}.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error generando PDF: $e'), backgroundColor: AppColors.error),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 720;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          _buildHeader(isMobile),
          _buildSearchBar(isMobile),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildTabCotizaciones(isMobile),
                      _buildTabGuias(isMobile),
                      _buildTabComprobantes(isMobile),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isMobile) {
    return Container(
      padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, isMobile ? 14 : 20, isMobile ? 16 : 24, 0),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.greyBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: EdgeInsets.all(isMobile ? 10 : 12),
                decoration: BoxDecoration(
                  color: AppColors.blueLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.accent.withValues(alpha: 0.25)),
                ),
                child: Icon(Icons.receipt_long_rounded, color: AppColors.primary, size: isMobile ? 22 : 28),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Facturación Electrónica SUNAT',
                      style: TextStyle(
                        color: AppColors.primaryDark,
                        fontSize: isMobile ? 17 : 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'Emisión desde Cotizaciones y desde Guías de Remisión · APISUNAT',
                      style: TextStyle(
                        color: AppColors.grey,
                        fontSize: isMobile ? 11.5 : 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Actualizar',
                onPressed: _cargarTodo,
                icon: const Icon(Icons.refresh_rounded, color: AppColors.primary),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _metricCard(
                  'Por Facturar ($_cantSinFacturar)',
                  'S/ ${_fmt.format(_montoPorFacturar)}',
                  Icons.request_quote_outlined,
                  AppColors.primary,
                  isMobile,
                ),
                _metricCard(
                  'Borradores / Pend. SUNAT',
                  'S/ ${_fmt.format(_montoBorradoresPendientes)}',
                  Icons.hourglass_top_rounded,
                  AppColors.warning,
                  isMobile,
                ),
                _metricCard(
                  'Aceptado SUNAT',
                  'S/ ${_fmt.format(_montoAceptadoSunat)}',
                  Icons.verified_rounded,
                  AppColors.success,
                  isMobile,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          TabBar(
            controller: _tabController,
            isScrollable: isMobile,
            tabAlignment: isMobile ? TabAlignment.start : null,
            labelColor: AppColors.primary,
            unselectedLabelColor: AppColors.grey,
            indicatorColor: AppColors.primary,
            indicatorWeight: 3,
            labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            tabs: [
              Tab(text: 'Desde Cotizaciones (${_cotizacionesFacturables.length})'),
              Tab(text: 'Desde Guías Remisión (${_gruposGuias.length})'),
              Tab(text: 'Comprobantes SUNAT (${_comprobantesEmitidos.length})'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metricCard(String title, String value, IconData icon, Color color, bool isMobile) {
    return Container(
      width: isMobile ? 195 : 240,
      margin: const EdgeInsets.only(right: 12),
      padding: EdgeInsets.all(isMobile ? 12 : 16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: isMobile ? 20 : 24),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: AppColors.grey, fontSize: 11, fontWeight: FontWeight.w700),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    color: AppColors.primaryDark,
                    fontSize: isMobile ? 15 : 17.5,
                    fontWeight: FontWeight.w900,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar(bool isMobile) {
    return Container(
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 10, isMobile ? 16 : 24, 10),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.greyLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.greyBorder),
              ),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchQuery = v.trim().toLowerCase()),
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Buscar por cliente, RUC/DNI, COT-2026-..., F001-..., T001-...',
                  hintStyle: const TextStyle(fontSize: 12.5, color: AppColors.grey),
                  prefixIcon: const Icon(Icons.search_rounded, size: 19, color: AppColors.grey),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 17, color: AppColors.grey),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ──────────────────────────────────────────────────────────────────────────
  // TAB 1: DESDE COTIZACIONES
  // ──────────────────────────────────────────────────────────────────────────
  Widget _buildTabCotizaciones(bool isMobile) {
    final filtradas = _cotizacionesFacturables.where((c) {
      if (_searchQuery.isEmpty) return true;
      final nro = (c['numero_cotizacion'] ?? '').toString().toLowerCase();
      final cli = (c['cliente_nombre'] ?? '').toString().toLowerCase();
      final doc = (c['cliente_documento'] ?? '').toString().toLowerCase();
      final fact = SunatService.formatearComprobante(c['_factura'] as Map<String, dynamic>?).toLowerCase();
      return nro.contains(_searchQuery) ||
          cli.contains(_searchQuery) ||
          doc.contains(_searchQuery) ||
          fact.contains(_searchQuery);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 10, isMobile ? 16 : 24, 4),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Selecciona una cotización para emitir su Factura o Boleta (anticipada o directa).',
                  style: TextStyle(fontSize: 12, color: AppColors.grey, fontWeight: FontWeight.w600),
                ),
              ),
              FilterChip(
                label: const Text('Incluir Recibos', style: TextStyle(fontSize: 11)),
                selected: _incluirRecibosCot,
                onSelected: (v) {
                  setState(() => _incluirRecibosCot = v);
                  _cargarTodo();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: filtradas.isEmpty
              ? _emptyState(
                  'Sin cotizaciones para mostrar',
                  'No se encontraron cotizaciones con el filtro actual.',
                  Icons.request_quote_outlined,
                )
              : RefreshIndicator(
                  onRefresh: _cargarTodo,
                  child: ListView.builder(
                    padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 8, isMobile ? 16 : 24, 24),
                    itemCount: filtradas.length,
                    itemBuilder: (_, idx) => _buildCotizacionCard(filtradas[idx], isMobile, idx),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildCotizacionCard(Map<String, dynamic> cot, bool isMobile, int idx) {
    final nroCot = (cot['numero_cotizacion'] ?? 'COT-S/N').toString();
    final cliente = (cot['cliente_nombre'] ?? 'Sin cliente').toString();
    final doc = (cot['cliente_documento'] ?? '').toString();
    final tipoComp = (cot['tipo_comprobante'] ?? 'Factura').toString();
    final total = (cot['_total_calc'] as double?) ?? 0.0;
    final vol = (cot['_volumen_calc'] as double?) ?? 0.0;
    final factura = cot['_factura'] as Map<String, dynamic>?;
    final guias = List<Map<String, dynamic>>.from(cot['_guias'] as List? ?? []);
    final items = cot['cotizacion_items'] as List? ?? [];

    final resumenItems = items
        .map((i) => (i['descripcion'] ?? '').toString().trim())
        .where((s) => s.isNotEmpty)
        .take(2)
        .join(' · ');

    final estadoFactura = (factura?['estado_sunat'] ?? '').toString().toUpperCase();
    final compStr = SunatService.formatearComprobante(factura);
    final guiasStr = guias.map((g) => SunatService.formatearGuia(g)).where((s) => s.isNotEmpty).join(', ');

    Color badgeColor = AppColors.grey;
    String badgeText = 'SIN FACTURAR';
    if (factura != null) {
      if (estadoFactura == 'ACEPTADO') {
        badgeColor = AppColors.success;
        badgeText = '$compStr · ACEPTADO SUNAT';
      } else if (estadoFactura == 'ERROR') {
        badgeColor = AppColors.error;
        badgeText = '$compStr · ERROR SUNAT';
      } else {
        badgeColor = AppColors.warning;
        badgeText = '$compStr · BORRADOR';
      }
    }

    final actionBtn = ElevatedButton.icon(
      onPressed: () => _abrirModalDesdeCotizacion(cot),
      icon: Icon(
        factura == null
            ? Icons.receipt_long_rounded
            : (estadoFactura == 'ACEPTADO' ? Icons.picture_as_pdf_rounded : Icons.send_rounded),
        size: 16,
      ),
      label: Text(
        factura == null
            ? 'Facturar Cotización'
            : (estadoFactura == 'ACEPTADO' ? 'Ver $compStr' : 'Gestionar $compStr'),
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: factura == null
            ? AppColors.primary
            : (estadoFactura == 'ACEPTADO' ? AppColors.success : AppColors.primaryDark),
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: estadoFactura == 'ACEPTADO'
              ? AppColors.success.withValues(alpha: 0.35)
              : AppColors.greyBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.blueLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  nroCot,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                    color: AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _badge(badgeText, badgeColor),
              const Spacer(),
              Text(
                'S/ ${_fmt.format(total)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 17,
                  color: AppColors.primaryDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            cliente,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 14.5,
              color: AppColors.primaryDark,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (doc.isNotEmpty) _badge('Doc: $doc', AppColors.greyDark),
              _badge(tipoComp.toUpperCase(), AppColors.accent),
              if (vol > 0) _badge('${vol.toStringAsFixed(vol % 1 == 0 ? 0 : 1)} m³', AppColors.primaryDark),
              if (guiasStr.isNotEmpty)
                _badge('GRE: $guiasStr', const Color(0xFF0284C7))
              else
                _badge('Sin guía aún (Directa)', Colors.blueGrey),
            ],
          ),
          if (resumenItems.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              resumenItems,
              style: const TextStyle(fontSize: 12, color: AppColors.grey),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: isMobile ? Alignment.centerRight : Alignment.centerRight,
            child: SizedBox(
              width: isMobile ? double.infinity : null,
              child: actionBtn,
            ),
          ),
        ],
      ),
    ).animate().fade(delay: Duration(milliseconds: 25 * (idx.clamp(0, 10))));
  }

  // ──────────────────────────────────────────────────────────────────────────
  // TAB 2: DESDE GUÍAS DE REMISIÓN
  // ──────────────────────────────────────────────────────────────────────────
  Widget _buildTabGuias(bool isMobile) {
    final filtrados = _gruposGuias.where((g) {
      if (_searchQuery.isEmpty) return true;
      final cli = g.clienteNombre.toLowerCase();
      final doc = g.clienteDoc.toLowerCase();
      final ref = g.referenciaOrden.toLowerCase();
      final gs = g.guiasResumen.toLowerCase();
      final fact = SunatService.formatearComprobante(g.factura).toLowerCase();
      return cli.contains(_searchQuery) ||
          doc.contains(_searchQuery) ||
          ref.contains(_searchQuery) ||
          gs.contains(_searchQuery) ||
          fact.contains(_searchQuery);
    }).toList();

    if (filtrados.isEmpty) {
      return _emptyState(
        'Sin despachos / guías facturables',
        'Cuando se registren viajes o Guías de Remisión Electrónicas (T001) aparecerán aquí agrupadas por orden/cotización.',
        Icons.local_shipping_outlined,
      );
    }

    return RefreshIndicator(
      onRefresh: _cargarTodo,
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 14, isMobile ? 16 : 24, 24),
        itemCount: filtrados.length,
        itemBuilder: (_, idx) {
          final g = filtrados[idx];
          final factura = g.factura;
          final estadoF = (factura?['estado_sunat'] ?? '').toString().toUpperCase();
          final compStr = SunatService.formatearComprobante(factura);

          Color statusColor = AppColors.primary;
          String statusLabel = 'LISTO PARA FACTURAR DESDE GUÍAS';
          if (factura != null) {
            if (estadoF == 'ACEPTADO') {
              statusColor = AppColors.success;
              statusLabel = 'YA FACTURADO ($compStr · SUNAT)';
            } else if (estadoF == 'ERROR') {
              statusColor = AppColors.error;
              statusLabel = 'CON ERROR ($compStr)';
            } else {
              statusColor = AppColors.warning;
              statusLabel = 'BORRADOR VINCULADO ($compStr)';
            }
          }

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: factura != null
                    ? statusColor.withValues(alpha: 0.35)
                    : AppColors.greyBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE0F2FE),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        g.guiasResumen.isNotEmpty
                            ? g.guiasResumen
                            : '${g.cantidadViajes} viaje(s) en despacho',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 11.5,
                          color: Color(0xFF0284C7),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _badge(statusLabel, statusColor),
                      ),
                    ),
                    if (g.montoEstimado > 0)
                      Text(
                        'S/ ${_fmt.format(g.montoEstimado)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 16.5,
                          color: AppColors.primaryDark,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  g.clienteNombre,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                    color: AppColors.primaryDark,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (g.clienteDoc.isNotEmpty) _badge('RUC/DNI: ${g.clienteDoc}', AppColors.greyDark),
                    if (g.referenciaOrden.isNotEmpty) _badge('Ref: ${g.referenciaOrden}', AppColors.primary),
                    if (g.volumenDespachado > 0)
                      _badge('Despachado: ${g.volumenDespachado.toStringAsFixed(1)} m³', const Color(0xFF059669)),
                    _badge('${g.cantidadViajes} guía(s)/viaje(s)', Colors.blueGrey),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: isMobile ? double.infinity : null,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton.icon(
                      onPressed: () => _abrirModalDesdeGuia(g),
                      icon: Icon(
                        factura == null ? Icons.receipt_rounded : Icons.visibility_outlined,
                        size: 16,
                      ),
                      label: Text(
                        factura == null
                            ? 'Facturar Guía(s)'
                            : 'Ver Comprobante $compStr',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: factura == null
                            ? const Color(0xFF0284C7)
                            : (estadoF == 'ACEPTADO' ? AppColors.success : AppColors.primaryDark),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ──────────────────────────────────────────────────────────────────────────
  // TAB 3: TODOS LOS COMPROBANTES EMITIDOS / BORRADORES SUNAT
  // ──────────────────────────────────────────────────────────────────────────
  Widget _buildTabComprobantes(bool isMobile) {
    final filtrados = _comprobantesEmitidos.where((f) {
      final est = (f['estado_sunat'] ?? 'PENDIENTE').toString().toUpperCase();
      if (_filtroEstadoComprobantes != 'TODOS' && est != _filtroEstadoComprobantes) {
        return false;
      }
      if (_searchQuery.isEmpty) return true;
      final comp = SunatService.formatearComprobante(f).toLowerCase();
      final cot = f['_cotizacion'] as Map<String, dynamic>?;
      final venta = f['_venta'] as Map<String, dynamic>?;
      final cli = (cot?['cliente_nombre'] ?? venta?['nombre_razon_social'] ?? '').toString().toLowerCase();
      final doc = (cot?['cliente_documento'] ?? venta?['dni_ruc'] ?? '').toString().toLowerCase();
      final nroCot = (cot?['numero_cotizacion'] ?? venta?['orden_pedido'] ?? '').toString().toLowerCase();
      return comp.contains(_searchQuery) ||
          cli.contains(_searchQuery) ||
          doc.contains(_searchQuery) ||
          nroCot.contains(_searchQuery);
    }).toList();

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 10, isMobile ? 16 : 24, 6),
          child: Row(
            children: [
              _estadoChip('TODOS', 'Todos (${_comprobantesEmitidos.length})'),
              const SizedBox(width: 8),
              _estadoChip('PENDIENTE', 'Borradores Pendientes'),
              const SizedBox(width: 8),
              _estadoChip('ACEPTADO', 'Aceptados SUNAT'),
              const SizedBox(width: 8),
              _estadoChip('ERROR', 'Con Error'),
            ],
          ),
        ),
        Expanded(
          child: filtrados.isEmpty
              ? _emptyState(
                  'Sin comprobantes en este estado',
                  'Emite una factura o boleta desde Cotizaciones o desde Guías de Remisión.',
                  Icons.receipt_long_outlined,
                )
              : RefreshIndicator(
                  onRefresh: _cargarTodo,
                  child: ListView.builder(
                    padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 8, isMobile ? 16 : 24, 24),
                    itemCount: filtrados.length,
                    itemBuilder: (_, idx) {
                      final f = filtrados[idx];
                      final cot = f['_cotizacion'] as Map<String, dynamic>?;
                      final venta = f['_venta'] as Map<String, dynamic>?;
                      final guias = List<Map<String, dynamic>>.from(f['_guias'] as List? ?? []);
                      final compStr = SunatService.formatearComprobante(f);
                      final est = (f['estado_sunat'] ?? 'PENDIENTE').toString().toUpperCase();
                      final monto = ((f['monto_total'] ?? 0) as num).toDouble();
                      final cliente = (cot?['cliente_nombre'] ?? venta?['nombre_razon_social'] ?? 'Cliente').toString();
                      final nroCot = (cot?['numero_cotizacion'] ?? venta?['orden_pedido'] ?? '').toString();
                      final guiasStr = guias.map((g) => SunatService.formatearGuia(g)).where((s) => s.isNotEmpty).join(', ');
                      final fecha = (f['created_at'] ?? '').toString().split('T').first;

                      Color col = AppColors.warning;
                      if (est == 'ACEPTADO') col = AppColors.success;
                      if (est == 'ERROR') col = AppColors.error;

                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: col.withValues(alpha: 0.35)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  compStr,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15.5,
                                    color: AppColors.primaryDark,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _badge(est, col),
                                if (f['anticipada'] == true) ...[
                                  const SizedBox(width: 6),
                                  _badge('DESDE COTIZACIÓN', AppColors.primary),
                                ],
                                const Spacer(),
                                Text(
                                  'S/ ${_fmt.format(monto)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 17,
                                    color: col == AppColors.error ? AppColors.error : AppColors.primaryDark,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              cliente,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.primaryDark),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (fecha.isNotEmpty) _badge(fecha, AppColors.grey),
                                if (nroCot.isNotEmpty) _badge('Cot/OP: $nroCot', AppColors.primary),
                                if (guiasStr.isNotEmpty) _badge('GRE: $guiasStr', const Color(0xFF0284C7)),
                              ],
                            ),
                            if (est == 'ERROR' && (f['mensaje_sunat'] ?? '').toString().isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppColors.error.withValues(alpha: 0.07),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  f['mensaje_sunat'].toString(),
                                  style: const TextStyle(color: AppColors.error, fontSize: 11.5, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => _descargarPdfComprobante(f),
                                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                                  label: const Text('PDF', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.primary,
                                    side: const BorderSide(color: AppColors.primary),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  onPressed: () async {
                                    final changed = await EmitirComprobanteModal.show(
                                      context,
                                      cotizacion: cot,
                                      ventaFallback: venta,
                                      guiasIniciales: guias,
                                      idsAlternativosVinculo: [
                                        if (f['cotizacion_id'] != null) f['cotizacion_id'].toString(),
                                      ],
                                      origen: f['anticipada'] == true ? 'COTIZACION' : 'GUIA',
                                    );
                                    if (changed == true) _cargarTodo();
                                  },
                                  icon: Icon(
                                    est == 'ACEPTADO' ? Icons.verified_outlined : Icons.send_rounded,
                                    size: 15,
                                  ),
                                  label: Text(
                                    est == 'ACEPTADO'
                                        ? 'Detalle SUNAT'
                                        : (est == 'ERROR' ? 'Corregir / Reenviar' : 'Enviar a SUNAT'),
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: est == 'ACEPTADO'
                                        ? AppColors.success
                                        : (est == 'ERROR' ? AppColors.error : AppColors.primary),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _estadoChip(String valor, String label) {
    final sel = _filtroEstadoComprobantes == valor;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: sel ? AppColors.primary : AppColors.greyDark,
        ),
      ),
      selected: sel,
      selectedColor: AppColors.blueLight,
      onSelected: (_) => setState(() => _filtroEstadoComprobantes = valor),
    );
  }

  Widget _emptyState(String titulo, String subtitulo, IconData icon) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 56, color: Colors.grey.shade300),
            const SizedBox(height: 12),
            Text(
              titulo,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.primaryDark),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitulo,
              style: const TextStyle(color: AppColors.grey, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w800),
      ),
    );
  }
}
