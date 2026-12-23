import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/rrhh_service.dart';
import '../../core/theme/app_colors.dart';

class DocumentosEmpleadoPage extends StatefulWidget {
  final String empleadoId;
  const DocumentosEmpleadoPage({super.key, required this.empleadoId});

  @override
  State<DocumentosEmpleadoPage> createState() => _DocumentosEmpleadoPageState();
}

class _DocumentosEmpleadoPageState extends State<DocumentosEmpleadoPage> {
  final _rrhh = RrhhService();
  List<Map<String, dynamic>> _documentos = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _loading = true);
    final authUid = Supabase.instance.client.auth.currentUser?.id;
    final docs = await _rrhh.listarDocumentosEmpleado(
      widget.empleadoId,
      altUid: authUid,
    );
    if (mounted) {
      setState(() {
        _documentos = docs;
        _loading = false;
      });
    }
  }

  Future<void> _abrirDoc(Map<String, dynamic> doc) async {
    try {
      await _rrhh.abrirArchivoMeta(
        context,
        rowId: doc['id'].toString(),
        nombreArchivo: doc['archivo_nombre']?.toString() ?? 'documento.pdf',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al abrir documento: $e'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text(
          'Mis Documentos Laborales',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        elevation: 0,
        backgroundColor: Colors.transparent,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
          : _documentos.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.folder_open_rounded, size: 80, color: Colors.grey.shade300),
                        const SizedBox(height: 16),
                        Text(
                          'Sin documentos registrados',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey.shade600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Recursos Humanos aún no ha adjuntado documentos a tu legajo.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey.shade500),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(20),
                  physics: const BouncingScrollPhysics(),
                  itemCount: _documentos.length,
                  itemBuilder: (ctx, i) {
                    final doc = _documentos[i];
                    final esImagen = (doc['mime_type'] ?? '').toString().contains('image/');
                    return Container(
                      margin: const EdgeInsets.only(bottom: 14),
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
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        onTap: () => _abrirDoc(doc),
                        leading: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF004899).withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            esImagen ? Icons.image_outlined : Icons.picture_as_pdf_rounded,
                            color: const Color(0xFF004899),
                          ),
                        ),
                        title: Text(
                          doc['nombre']?.toString() ?? 'Documento',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${doc['categoria'] ?? 'General'} · ${doc['fecha'] ?? ''}',
                                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                              ),
                              if ((doc['notas'] ?? '').toString().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    doc['notas'].toString(),
                                    style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: const BoxDecoration(
                            color: AppColors.celesteLight,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.visibility_outlined,
                            color: AppColors.primary,
                            size: 20,
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
