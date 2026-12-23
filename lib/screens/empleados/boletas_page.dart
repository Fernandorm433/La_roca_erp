import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/rrhh_service.dart';
import '../../core/theme/app_colors.dart';

class BoletasPage extends StatefulWidget {
  final String empleadoId;
  const BoletasPage({super.key, required this.empleadoId});

  @override
  State<BoletasPage> createState() => _BoletasPageState();
}

class _BoletasPageState extends State<BoletasPage> {
  final _rrhh = RrhhService();
  List<Map<String, dynamic>> _boletas = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetchBoletas();
  }

  Future<void> _fetchBoletas() async {
    try {
      final authUid = Supabase.instance.client.auth.currentUser?.id;
      final list = await _rrhh.listarBoletasEmpleado(
        widget.empleadoId,
        altUid: authUid,
      );
      if (mounted) {
        setState(() {
          _boletas = list;
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetch boletas: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _abrirBoleta(Map<String, dynamic> boleta) async {
    try {
      await _rrhh.abrirArchivoMeta(
        context,
        rowId: boleta['id'].toString(),
        nombreArchivo: boleta['archivo_nombre']?.toString() ??
            'recibo_${boleta['periodo']}.pdf',
        bucketFallback: boleta['origen'] == 'bucket' ? 'boletas' : null,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al abrir recibo: $e'), backgroundColor: Colors.red),
      );
    }
  }

  String _formatearPeriodo(String raw) {
    final regex = RegExp(r'(\d{4})-(\d{2})');
    final match = regex.firstMatch(raw);
    if (match != null) {
      const meses = [
        'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
        'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre',
      ];
      final m = int.tryParse(match.group(2)!);
      if (m != null && m >= 1 && m <= 12) {
        return '${meses[m - 1]} ${match.group(1)}';
      }
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text(
          'Mis Recibos y Boletas de Pago',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        elevation: 0,
        backgroundColor: Colors.transparent,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
          : _boletas.isEmpty
              ? _buildEmptyState()
              : ListView.builder(
                  padding: const EdgeInsets.all(20),
                  physics: const BouncingScrollPhysics(),
                  itemCount: _boletas.length,
                  itemBuilder: (context, index) {
                    final boleta = _boletas[index];
                    return _buildBoletaCard(boleta, index == 0);
                  },
                ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.receipt_long_outlined, size: 80, color: Colors.grey.shade300),
          const SizedBox(height: 16),
          Text(
            'No hay recibos ni boletas disponibles',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'RRHH aún no ha cargado recibos o boletas en tu expediente.',
            style: TextStyle(color: Colors.grey.shade500),
          ),
        ],
      ),
    );
  }

  Widget _buildBoletaCard(Map<String, dynamic> boleta, bool isActual) {
    final periodoFmt = _formatearPeriodo(boleta['periodo']?.toString() ?? '');
    final concepto = boleta['concepto']?.toString() ?? 'Boleta de Pago';
    final neto = (boleta['total_neto'] as num?)?.toDouble() ?? 0.0;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _abrirBoleta(boleta),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isActual
                          ? [AppColors.accent, AppColors.primary]
                          : [Colors.blueGrey.shade300, Colors.blueGrey.shade400],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.picture_as_pdf, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$concepto · $periodoFmt',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        neto > 0
                            ? 'Neto: S/ ${neto.toStringAsFixed(2)}  •  ${isActual ? "Reciente" : "Archivado"}'
                            : (isActual ? 'Último recibo cargado' : 'Recibo archivado'),
                        style: TextStyle(
                          color: isActual ? AppColors.accent : AppColors.grey,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: AppColors.celesteLight,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.download_rounded, color: AppColors.primary, size: 20),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
