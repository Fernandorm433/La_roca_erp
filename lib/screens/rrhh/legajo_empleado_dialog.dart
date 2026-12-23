// ═══════════════════════════════════════════════════════════════════════════
// Archivo: lib/screens/rrhh/legajo_empleado_dialog.dart
// Expediente / Legajo Completo del Colaborador en RRHH:
//   1. Datos de Perfil (todos los campos requeridos en "Mi Perfil" + Foto)
//   2. Documentación del Empleado (Contratos, DNI, SCTR, Certificados, etc.)
//   3. Recibos / Boletas de Pago (PDF + registro en Planilla)
//   4. Mensajes Personalizados (visibles en Mi Perfil y Comunicados del empleado)
//   5. MOF — Manual de Organización y Funciones (Objetivo, Responsabilidades,
//      Normas y Seguridad + PDF Oficial del MOF)
// ═══════════════════════════════════════════════════════════════════════════

import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart' as official_picker;
import 'package:flutter/material.dart';
import '../../core/services/notificacion_service.dart';
import '../../core/services/rrhh_service.dart';

class LegajoEmpleadoDialog extends StatefulWidget {
  final RrhhLegajo? legajoInicial;
  final List<Map<String, dynamic>> usuariosSistema;
  final int initialTab;
  final VoidCallback onSaved;

  const LegajoEmpleadoDialog({
    super.key,
    this.legajoInicial,
    required this.usuariosSistema,
    this.initialTab = 0,
    required this.onSaved,
  });

  @override
  State<LegajoEmpleadoDialog> createState() => _LegajoEmpleadoDialogState();
}

class _LegajoEmpleadoDialogState extends State<LegajoEmpleadoDialog>
    with SingleTickerProviderStateMixin {
  static const _kNavy = Color(0xFF002244);
  static const _kPrimary = Color(0xFF004899);
  static const _kAccent = Color(0xFF0284C7);

  final _rrhh = RrhhService();
  final _formKey = GlobalKey<FormState>();
  late TabController _tabCtrl;

  late String _empleadoId;
  String? _usuarioId;
  late TextEditingController _nombresCtrl;
  late TextEditingController _apellidosCtrl;
  late TextEditingController _dniCtrl;
  late TextEditingController _correoCtrl;
  late TextEditingController _telefonoCtrl;
  late TextEditingController _cargoCtrl;
  late TextEditingController _ubicacionCtrl;
  late TextEditingController _fechaIngresoCtrl;
  late TextEditingController _fechaNacimientoCtrl;
  late TextEditingController _sueldoCtrl;
  late TextEditingController _mofObjetivoCtrl;
  late TextEditingController _mofRespCtrl;
  late TextEditingController _mofNormasCtrl;

  String _area = 'Administración';
  String _estado = 'Activo';
  String _jornada = 'Tiempo Completo';
  String _rol = 'empleados';
  String? _fotoUrl;
  String? _mofPdfId;
  String? _mofPdfNombre;

  bool _guardando = false;
  bool _subiendoArchivo = false;

  List<Map<String, dynamic>> _documentos = [];
  List<Map<String, dynamic>> _boletas = [];
  List<Map<String, String>> _mensajes = [];
  bool _cargandoExtras = false;

  static const _areasDisponibles = [
    'Administración',
    'Recursos Humanos',
    'Ventas',
    'Calidad',
    'Producción',
    'Logística',
    'Operaciones',
  ];

  static const _estadosDisponibles = [
    'Activo',
    'Inactivo',
    'Vacaciones',
    'Suspendido',
  ];

  static const _jornadasDisponibles = [
    'Tiempo Completo',
    'Medio Tiempo',
    'Turno Rotativo',
    'Prácticas',
  ];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: 5,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 4),
    );

    final l = widget.legajoInicial;
    _empleadoId = l?.empleadoId ?? '';
    _usuarioId = l?.usuarioId;
    if ((_usuarioId == null || _usuarioId!.isEmpty) &&
        _empleadoId.isNotEmpty &&
        widget.usuariosSistema.any((u) => u['id']?.toString() == _empleadoId)) {
      _usuarioId = _empleadoId;
    }

    _nombresCtrl = TextEditingController(text: l?.nombres ?? '');
    _apellidosCtrl = TextEditingController(text: l?.apellidos ?? '');
    _dniCtrl = TextEditingController(text: l?.dni ?? '');
    _correoCtrl = TextEditingController(text: l?.correo ?? '');
    _telefonoCtrl = TextEditingController(text: l?.telefono ?? '');
    _cargoCtrl = TextEditingController(text: l?.cargo ?? '');
    _ubicacionCtrl = TextEditingController(
      text: l?.ubicacion ?? 'Planta Principal Arequipa',
    );
    _fechaIngresoCtrl = TextEditingController(
      text: (l?.fechaIngreso.isNotEmpty == true)
          ? l!.fechaIngreso
          : DateTime.now().toIso8601String().split('T').first,
    );
    _fechaNacimientoCtrl = TextEditingController(text: l?.fechaNacimiento ?? '');
    _sueldoCtrl = TextEditingController(
      text: (l != null && l.sueldoBase > 0) ? l.sueldoBase.toStringAsFixed(2) : '',
    );
    _mofObjetivoCtrl = TextEditingController(text: l?.mofObjetivo ?? '');
    _mofRespCtrl = TextEditingController(text: l?.mofResponsabilidades ?? '');
    _mofNormasCtrl = TextEditingController(text: l?.mofNormasSeguridad ?? '');

    _area = (l != null && _areasDisponibles.contains(l.area))
        ? l.area
        : 'Administración';
    _estado = (l != null && _estadosDisponibles.contains(l.estado))
        ? l.estado
        : 'Activo';
    _jornada = (l != null && _jornadasDisponibles.contains(l.jornada))
        ? l.jornada
        : 'Tiempo Completo';
    _rol = l?.rol ?? 'empleados';
    _fotoUrl = l?.fotoUrl;
    _mofPdfId = l?.mofPdfId;
    _mofPdfNombre = l?.mofPdfNombre;

    if (_empleadoId.isNotEmpty) {
      _cargarSubregistros();
    }
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _nombresCtrl.dispose();
    _apellidosCtrl.dispose();
    _dniCtrl.dispose();
    _correoCtrl.dispose();
    _telefonoCtrl.dispose();
    _cargoCtrl.dispose();
    _ubicacionCtrl.dispose();
    _fechaIngresoCtrl.dispose();
    _fechaNacimientoCtrl.dispose();
    _sueldoCtrl.dispose();
    _mofObjetivoCtrl.dispose();
    _mofRespCtrl.dispose();
    _mofNormasCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargarSubregistros() async {
    if (_empleadoId.isEmpty) return;
    setState(() => _cargandoExtras = true);
    try {
      final docs = await _rrhh.listarDocumentosEmpleado(_empleadoId, altUid: _usuarioId);
      final bols = await _rrhh.listarBoletasEmpleado(_empleadoId, altUid: _usuarioId);
      final msgs = await _rrhh.listarMensajesPersonalizadosEmpleado(_empleadoId, altUid: _usuarioId);
      if (mounted) {
        setState(() {
          _documentos = docs;
          _boletas = bols;
          _mensajes = msgs;
          _cargandoExtras = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _cargandoExtras = false);
    }
  }

  RrhhLegajo _construirLegajoActual() {
    return RrhhLegajo(
      empleadoId: _empleadoId,
      usuarioId: _usuarioId,
      nombres: _nombresCtrl.text.trim(),
      apellidos: _apellidosCtrl.text.trim(),
      dni: _dniCtrl.text.trim(),
      correo: _correoCtrl.text.trim(),
      telefono: _telefonoCtrl.text.trim(),
      area: _area,
      cargo: _cargoCtrl.text.trim(),
      ubicacion: _ubicacionCtrl.text.trim(),
      estado: _estado,
      fechaIngreso: _fechaIngresoCtrl.text.trim(),
      fechaNacimiento: _fechaNacimientoCtrl.text.trim(),
      jornada: _jornada,
      sueldoBase: double.tryParse(_sueldoCtrl.text.trim()) ?? 0,
      fotoUrl: _fotoUrl,
      rol: _rol,
      mofObjetivo: _mofObjetivoCtrl.text.trim(),
      mofResponsabilidades: _mofRespCtrl.text.trim(),
      mofNormasSeguridad: _mofNormasCtrl.text.trim(),
      mofPdfId: _mofPdfId,
      mofPdfNombre: _mofPdfNombre,
    );
  }

  /// Garantiza que el empleado esté guardado y tenga un `_empleadoId` antes
  /// de adjuntar documentos, recibos, mensajes o PDF del MOF.
  Future<bool> _asegurarGuardadoPrevio() async {
    if (_empleadoId.isNotEmpty) return true;
    if (_nombresCtrl.text.trim().isEmpty) {
      _snack('Primero ingresa al menos los Nombres en "Datos de Perfil" y guarda.', error: true);
      _tabCtrl.animateTo(0);
      return false;
    }
    try {
      setState(() => _guardando = true);
      final id = await _rrhh.guardarLegajo(
        _construirLegajoActual(),
        esNuevo: true,
        forzarId: (_usuarioId != null && _usuarioId!.isNotEmpty) ? _usuarioId : null,
      );
      setState(() {
        _empleadoId = id;
        _guardando = false;
      });
      widget.onSaved();
      return true;
    } catch (e) {
      setState(() => _guardando = false);
      _snack('Error guardando ficha base: $e', error: true);
      return false;
    }
  }

  Future<void> _guardarFichaCompleta({bool cerrarAlTerminar = true}) async {
    if (_nombresCtrl.text.trim().isEmpty) {
      _tabCtrl.animateTo(0);
      _snack('El campo Nombres es obligatorio.', error: true);
      return;
    }
    setState(() => _guardando = true);
    try {
      final esNuevo = _empleadoId.isEmpty;
      final id = await _rrhh.guardarLegajo(
        _construirLegajoActual(),
        esNuevo: esNuevo,
        forzarId: esNuevo && _usuarioId != null && _usuarioId!.isNotEmpty
            ? _usuarioId
            : null,
      );
      _empleadoId = id;
      widget.onSaved();
      if (!mounted) return;
      setState(() => _guardando = false);
      _snack('Expediente y Perfil guardados exitosamente.');
      if (cerrarAlTerminar) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _guardando = false);
      _snack('Error al guardar expediente: $e', error: true);
    }
  }

  Future<void> _seleccionarFotoPerfil() async {
    try {
      final res = await official_picker.FilePicker.pickFiles(
        type: official_picker.FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
        withData: true,
      );
      if (res != null && res.files.single.bytes != null) {
        final bytes = res.files.single.bytes!;
        if (bytes.lengthInBytes > 900 * 1024) {
          _snack('La imagen supera 900 KB. Elige una foto más ligera.', error: true);
          return;
        }
        final ext = (res.files.single.extension ?? 'jpg').toLowerCase();
        final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
        setState(() {
          _fotoUrl = 'data:$mime;base64,${base64Encode(bytes)}';
        });
        _snack('Foto cargada. Pulsa "Guardar Expediente" para aplicarla.');
      }
    } catch (e) {
      _snack('Error cargando imagen: $e', error: true);
    }
  }

  Future<void> _seleccionarFecha(TextEditingController ctrl, {DateTime? firstDate}) async {
    DateTime init = DateTime.now();
    try {
      if (ctrl.text.isNotEmpty) init = DateTime.parse(ctrl.text);
    } catch (_) {}
    final picked = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: firstDate ?? DateTime(1950),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        ctrl.text = picked.toIso8601String().split('T').first;
      });
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.red.shade600 : const Color(0xFF059669),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final esNuevo = _empleadoId.isEmpty;
    final nombreHeader = '${_nombresCtrl.text} ${_apellidosCtrl.text}'.trim();

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      child: Container(
        width: 880,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.18),
              blurRadius: 30,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Column(
            children: [
              // CABECERA CORPORATIVA
              Container(
                padding: const EdgeInsets.fromLTRB(22, 18, 16, 12),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [_kNavy, _kPrimary],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        GestureDetector(
                          onTap: _seleccionarFotoPerfil,
                          child: Stack(
                            alignment: Alignment.bottomRight,
                            children: [
                              CircleAvatar(
                                radius: 26,
                                backgroundColor: Colors.white.withOpacity(0.18),
                                backgroundImage: (_fotoUrl != null &&
                                        _fotoUrl!.startsWith('data:image'))
                                    ? MemoryImage(
                                        base64Decode(_fotoUrl!.split(',').last),
                                      )
                                    : (_fotoUrl != null && _fotoUrl!.startsWith('http'))
                                        ? NetworkImage(_fotoUrl!) as ImageProvider
                                        : null,
                                child: (_fotoUrl == null || _fotoUrl!.isEmpty)
                                    ? const Icon(Icons.person, color: Colors.white, size: 28)
                                    : null,
                              ),
                              Container(
                                padding: const EdgeInsets.all(3),
                                decoration: const BoxDecoration(
                                  color: _kAccent,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.camera_alt, color: Colors.white, size: 11),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                esNuevo
                                    ? 'Nuevo Expediente de Colaborador'
                                    : 'Expediente RRHH · ${nombreHeader.isEmpty ? "Colaborador" : nombreHeader}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Sincronizado en tiempo real con la hoja "Mi Perfil" del trabajador',
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.78),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TabBar(
                      controller: _tabCtrl,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      indicatorColor: Colors.white,
                      indicatorWeight: 3,
                      labelColor: Colors.white,
                      unselectedLabelColor: Colors.white60,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                      ),
                      tabs: [
                        const Tab(icon: Icon(Icons.person_outline, size: 17), text: 'Datos de Perfil'),
                        Tab(
                          icon: const Icon(Icons.folder_copy_outlined, size: 17),
                          text: 'Documentación (${_documentos.length})',
                        ),
                        Tab(
                          icon: const Icon(Icons.receipt_long_outlined, size: 17),
                          text: 'Recibos / Boletas (${_boletas.length})',
                        ),
                        Tab(
                          icon: const Icon(Icons.mark_email_unread_outlined, size: 17),
                          text: 'Mensajes (${_mensajes.length})',
                        ),
                        const Tab(icon: Icon(Icons.assignment_ind_outlined, size: 17), text: 'MOF del Puesto'),
                      ],
                    ),
                  ],
                ),
              ),

              // CONTENIDO DE LAS 5 PESTAÑAS
              Expanded(
                child: Form(
                  key: _formKey,
                  child: TabBarView(
                    controller: _tabCtrl,
                    children: [
                      _buildTabDatosPerfil(),
                      _buildTabDocumentacion(),
                      _buildTabRecibosBoletas(),
                      _buildTabMensajesPersonalizados(),
                      _buildTabMof(),
                    ],
                  ),
                ),
              ),

              // BARRA INFERIOR DE GUARDADO
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Colors.grey.shade200)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cerrar'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _guardando ? null : () => _guardarFichaCompleta(),
                      icon: _guardando
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(Icons.save_outlined, size: 18),
                      label: Text(_guardando ? 'Guardando...' : 'Guardar Expediente y Perfil'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _kPrimary,
                        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TAB 1: DATOS DE PERFIL
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildTabDatosPerfil() {
    final itemsUsuarios = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(
        value: null,
        child: Text('Sin cuenta vinculada (solo registro de personal)'),
      ),
      ...widget.usuariosSistema.map((u) {
        final uid = u['id']?.toString() ?? '';
        final nom = u['nombre']?.toString() ?? 'Usuario';
        final r = (u['rol'] ?? '').toString().toUpperCase();
        return DropdownMenuItem<String?>(
          value: uid,
          child: Text('$nom ($r)'),
        );
      }),
    ];

    final validUsuarioVal = itemsUsuarios.any((i) => i.value == _usuarioId)
        ? _usuarioId
        : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionBanner(
            icon: Icons.sync_rounded,
            title: 'Información reflejada directamente en "Mi Perfil"',
            subtitle:
                'Todos los campos que llenes aquí actualizan la tarjeta lateral, Estado Laboral e Información de Contacto del trabajador.',
          ),
          const SizedBox(height: 18),

          // Vinculación con usuario ERP y Foto
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  value: validUsuarioVal,
                  isExpanded: true,
                  decoration: _deco('Cuenta de Acceso Vinculada', Icons.link_rounded),
                  items: itemsUsuarios,
                  onChanged: (val) {
                    setState(() {
                      _usuarioId = val;
                      if (val != null) {
                        final u = widget.usuariosSistema.firstWhere(
                          (x) => x['id']?.toString() == val,
                          orElse: () => {},
                        );
                        if (u.isNotEmpty) {
                          _rol = (u['rol'] ?? 'empleados').toString();
                          if (_nombresCtrl.text.trim().isEmpty &&
                              (u['nombre']?.toString().isNotEmpty == true)) {
                            final parts = u['nombre'].toString().trim().split(RegExp(r'\s+'));
                            _nombresCtrl.text = parts.first;
                            if (parts.length > 1) {
                              _apellidosCtrl.text = parts.sublist(1).join(' ');
                            }
                          }
                        }
                      }
                    });
                  },
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _seleccionarFotoPerfil,
                icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                label: const Text('Subir Foto'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _kPrimary,
                  side: const BorderSide(color: _kPrimary),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: [
              _halfField(_campo(_nombresCtrl, 'Nombres *', Icons.person_outline)),
              _halfField(_campo(_apellidosCtrl, 'Apellidos *', Icons.person)),
              _halfField(_campo(_dniCtrl, 'DNI / Documento de Identidad', Icons.badge_outlined)),
              _halfField(_campo(_correoCtrl, 'Correo Electrónico (Perfil)', Icons.email_outlined, kb: TextInputType.emailAddress)),
              _halfField(_campo(_telefonoCtrl, 'Teléfono / Celular', Icons.phone_outlined, kb: TextInputType.phone)),
              _halfField(_campo(_ubicacionCtrl, 'Ubicación / Sede de Trabajo', Icons.location_on_outlined)),
              _halfField(
                DropdownButtonFormField<String>(
                  value: _area,
                  decoration: _deco('Área / Departamento', Icons.business_outlined),
                  items: _areasDisponibles
                      .map((a) => DropdownMenuItem(value: a, child: Text(a)))
                      .toList(),
                  onChanged: (v) => setState(() => _area = v!),
                ),
              ),
              _halfField(_campo(_cargoCtrl, 'Puesto / Cargo Específico', Icons.work_outline)),
              _halfField(
                DropdownButtonFormField<String>(
                  value: _jornada,
                  decoration: _deco('Jornada / Turno', Icons.schedule_outlined),
                  items: _jornadasDisponibles
                      .map((j) => DropdownMenuItem(value: j, child: Text(j)))
                      .toList(),
                  onChanged: (v) => setState(() => _jornada = v!),
                ),
              ),
              _halfField(
                DropdownButtonFormField<String>(
                  value: _estado,
                  decoration: _deco('Estado Laboral', Icons.verified_user_outlined),
                  items: _estadosDisponibles
                      .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                      .toList(),
                  onChanged: (v) => setState(() => _estado = v!),
                ),
              ),
              _halfField(
                GestureDetector(
                  onTap: () => _seleccionarFecha(_fechaIngresoCtrl),
                  child: AbsorbPointer(
                    child: _campo(_fechaIngresoCtrl, 'Fecha de Ingreso (YYYY-MM-DD)', Icons.calendar_today_outlined),
                  ),
                ),
              ),
              _halfField(
                GestureDetector(
                  onTap: () => _seleccionarFecha(_fechaNacimientoCtrl),
                  child: AbsorbPointer(
                    child: _campo(_fechaNacimientoCtrl, 'Fecha de Nacimiento (Cumpleaños)', Icons.cake_outlined),
                  ),
                ),
              ),
              _halfField(_campo(_sueldoCtrl, 'Sueldo Base Mensual (S/)', Icons.payments_outlined, kb: TextInputType.number)),
            ],
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TAB 2: DOCUMENTACIÓN DEL EMPLEADO
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildTabDocumentacion() {
    return Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Legajo Documentario del Colaborador',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                ),
              ),
              FilledButton.icon(
                onPressed: _subiendoArchivo ? null : _dialogSubirDocumento,
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text('Adjuntar Documento'),
                style: FilledButton.styleFrom(backgroundColor: _kPrimary),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Contratos, copia de DNI, certificados, SCTR, antecedentes y constancias. El empleado podrá consultarlos desde su Perfil.',
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _cargandoExtras
                ? const Center(child: CircularProgressIndicator())
                : _documentos.isEmpty
                    ? _emptyBox(
                        Icons.folder_open_rounded,
                        'Sin documentos adjuntos en este legajo',
                        'Pulsa "Adjuntar Documento" para subir PDFs o imágenes.',
                      )
                    : ListView.builder(
                        itemCount: _documentos.length,
                        itemBuilder: (ctx, i) {
                          final d = _documentos[i];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: _kPrimary.withOpacity(0.1),
                                child: const Icon(Icons.description_outlined, color: _kPrimary),
                              ),
                              title: Text(
                                d['nombre']?.toString() ?? 'Documento',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                '${d['categoria']} · ${d['fecha']}${d['notas'].toString().isNotEmpty ? " · ${d['notas']}" : ""}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Ver / Descargar',
                                    icon: const Icon(Icons.visibility_outlined, color: _kPrimary),
                                    onPressed: () => _rrhh.abrirArchivoMeta(
                                      context,
                                      rowId: d['id'].toString(),
                                      nombreArchivo: d['archivo_nombre']?.toString() ?? 'documento.pdf',
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Eliminar documento',
                                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                    onPressed: () async {
                                      await _rrhh.eliminarRegistroMeta(d['id'].toString());
                                      _cargarSubregistros();
                                      _snack('Documento eliminado');
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Future<void> _dialogSubirDocumento() async {
    if (!await _asegurarGuardadoPrevio()) return;
    final nombreDocCtrl = TextEditingController();
    final notasCtrl = TextEditingController();
    String categoria = 'Contrato Laboral';
    const categorias = [
      'Contrato Laboral',
      'DNI / Identidad',
      'SCTR / Seguro',
      'Certificado / Capacitación',
      'Antecedentes',
      'Reglamento / Memorándum',
      'Otros Documentos',
    ];

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('Adjuntar Documento al Legajo', style: TextStyle(fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: categoria,
                  decoration: _deco('Categoría', Icons.category_outlined),
                  items: categorias.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) => setS(() => categoria = v!),
                ),
                const SizedBox(height: 12),
                _campo(nombreDocCtrl, 'Título del Documento *', Icons.title),
                const SizedBox(height: 12),
                _campo(notasCtrl, 'Notas / Vigencia (opcional)', Icons.notes_outlined),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton.icon(
              onPressed: () async {
                final tit = nombreDocCtrl.text.trim().isEmpty
                    ? categoria
                    : nombreDocCtrl.text.trim();
                Navigator.pop(ctx);
                final picked = await official_picker.FilePicker.pickFiles(
                  type: official_picker.FileType.custom,
                  allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
                  withData: true,
                );
                if (picked != null && picked.files.single.bytes != null) {
                  setState(() => _subiendoArchivo = true);
                  try {
                    await _rrhh.subirDocumentoEmpleado(
                      empleadoId: _empleadoId,
                      nombre: tit,
                      categoria: categoria,
                      archivoNombre: picked.files.single.name,
                      bytes: picked.files.single.bytes!,
                      notas: notasCtrl.text.trim(),
                    );
                    await _cargarSubregistros();
                    _snack('Documento adjuntado al legajo correctamente.');
                  } catch (e) {
                    _snack('Error al subir documento: $e', error: true);
                  } finally {
                    if (mounted) setState(() => _subiendoArchivo = false);
                  }
                }
              },
              icon: const Icon(Icons.attach_file),
              label: const Text('Elegir PDF / Imagen'),
              style: FilledButton.styleFrom(backgroundColor: _kPrimary),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TAB 3: RECIBOS Y BOLETAS DE PAGO
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildTabRecibosBoletas() {
    return Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Recibos, Boletas de Pago y Planilla',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                ),
              ),
              FilledButton.icon(
                onPressed: _subiendoArchivo ? null : _dialogSubirReciboBoleta,
                icon: const Icon(Icons.receipt_long_rounded, size: 18),
                label: const Text('Subir Recibo / Boleta PDF'),
                style: FilledButton.styleFrom(backgroundColor: _kAccent),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Cada recibo o boleta subida aparece inmediatamente en "Boletas de Pago" del Perfil del empleado y en la Planilla del mes.',
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _cargandoExtras
                ? const Center(child: CircularProgressIndicator())
                : _boletas.isEmpty
                    ? _emptyBox(
                        Icons.receipt_long_outlined,
                        'Sin recibos ni boletas cargadas',
                        'Sube las boletas mensuales o recibos en PDF del colaborador.',
                      )
                    : ListView.builder(
                        itemCount: _boletas.length,
                        itemBuilder: (ctx, i) {
                          final b = _boletas[i];
                          final neto = (b['total_neto'] as num?)?.toDouble() ?? 0;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: _kAccent.withOpacity(0.12),
                                child: const Icon(Icons.picture_as_pdf, color: _kAccent),
                              ),
                              title: Text(
                                '${b['concepto']} · Periodo ${b['periodo']}',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                neto > 0
                                    ? 'Neto: S/ ${neto.toStringAsFixed(2)}  •  Archivo: ${b['archivo_nombre']}'
                                    : 'Archivo: ${b['archivo_nombre']}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Ver / Descargar PDF',
                                    icon: const Icon(Icons.visibility_outlined, color: _kAccent),
                                    onPressed: () => _rrhh.abrirArchivoMeta(
                                      context,
                                      rowId: b['id'].toString(),
                                      nombreArchivo: b['archivo_nombre']?.toString() ?? 'boleta.pdf',
                                      bucketFallback: b['origen'] == 'bucket' ? 'boletas' : null,
                                    ),
                                  ),
                                  if (b['origen'] == 'db')
                                    IconButton(
                                      tooltip: 'Eliminar recibo',
                                      icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                      onPressed: () async {
                                        await _rrhh.eliminarRegistroMeta(b['id'].toString());
                                        _cargarSubregistros();
                                        widget.onSaved();
                                        _snack('Recibo eliminado');
                                      },
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Future<void> _dialogSubirReciboBoleta() async {
    if (!await _asegurarGuardadoPrevio()) return;
    final now = DateTime.now();
    final periodoCtrl = TextEditingController(
      text: '${now.year}-${now.month.toString().padLeft(2, '0')}',
    );
    final brutoCtrl = TextEditingController(text: _sueldoCtrl.text.trim());
    final descCtrl = TextEditingController(text: '0');
    String concepto = 'Boleta de Pago';
    const conceptos = [
      'Boleta de Pago',
      'Recibo por Honorarios',
      'Gratificación',
      'CTS',
      'Bono / Comisión',
      'Liquidación',
    ];

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('Subir Recibo / Boleta de Pago', style: TextStyle(fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: concepto,
                  decoration: _deco('Tipo de Comprobante', Icons.receipt_outlined),
                  items: conceptos.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) => setS(() => concepto = v!),
                ),
                const SizedBox(height: 12),
                _campo(periodoCtrl, 'Periodo (YYYY-MM) *', Icons.calendar_month_outlined),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _campo(brutoCtrl, 'Monto Bruto (S/)', Icons.payments_outlined, kb: TextInputType.number),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _campo(descCtrl, 'Descuentos (S/)', Icons.remove_circle_outline, kb: TextInputType.number),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton.icon(
              onPressed: () async {
                final per = periodoCtrl.text.trim();
                if (per.isEmpty) return;
                final bruto = double.tryParse(brutoCtrl.text.trim()) ?? 0;
                final desc = double.tryParse(descCtrl.text.trim()) ?? 0;
                Navigator.pop(ctx);

                final picked = await official_picker.FilePicker.pickFiles(
                  type: official_picker.FileType.custom,
                  allowedExtensions: ['pdf'],
                  withData: true,
                );
                if (picked != null && picked.files.single.bytes != null) {
                  setState(() => _subiendoArchivo = true);
                  try {
                    await _rrhh.subirBoletaYPlanilla(
                      empleado: _construirLegajoActual(),
                      periodo: per,
                      concepto: concepto,
                      archivoNombre: picked.files.single.name,
                      pdfBytes: picked.files.single.bytes!,
                      sueldoBruto: bruto,
                      descuentos: desc,
                      totalNeto: (bruto - desc) >= 0 ? (bruto - desc) : 0,
                    );
                    await _cargarSubregistros();
                    widget.onSaved();
                    _snack('Recibo / Boleta cargada exitosamente.');
                  } catch (e) {
                    _snack('Error subiendo recibo: $e', error: true);
                  } finally {
                    if (mounted) setState(() => _subiendoArchivo = false);
                  }
                }
              },
              icon: const Icon(Icons.picture_as_pdf),
              label: const Text('Seleccionar PDF'),
              style: FilledButton.styleFrom(backgroundColor: _kAccent),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TAB 4: MENSAJES PERSONALIZADOS
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildTabMensajesPersonalizados() {
    return Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Mensajes Personalizados al Colaborador',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                ),
              ),
              FilledButton.icon(
                onPressed: _dialogNuevoMensajePersonal,
                icon: const Icon(Icons.send_rounded, size: 17),
                label: const Text('Enviar Mensaje Personal'),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7C3AED)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Estos mensajes son privados: solo los verá este trabajador en su hoja "Mi Perfil" y en su bandeja personal de Comunicados.',
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _cargandoExtras
                ? const Center(child: CircularProgressIndicator())
                : _mensajes.isEmpty
                    ? _emptyBox(
                        Icons.mark_email_read_outlined,
                        'No se han enviado mensajes personalizados',
                        'Envía recordatorios de documentos, felicitaciones o notificaciones individuales.',
                      )
                    : ListView.builder(
                        itemCount: _mensajes.length,
                        itemBuilder: (ctx, i) {
                          final m = _mensajes[i];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            child: ListTile(
                              leading: const CircleAvatar(
                                backgroundColor: Color(0xFFEDE9FE),
                                child: Icon(Icons.person_pin_rounded, color: Color(0xFF7C3AED)),
                              ),
                              title: Text(
                                m['titulo'] ?? '',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                '${m['mensaje']}\nFecha: ${m['fecha']}',
                                style: const TextStyle(fontSize: 12.5),
                              ),
                              isThreeLine: true,
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                onPressed: () async {
                                  if ((m['id'] ?? '').isNotEmpty) {
                                    await _rrhh.eliminarComunicado(m['id']!);
                                    _cargarSubregistros();
                                    widget.onSaved();
                                    _snack('Mensaje eliminado');
                                  }
                                },
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Future<void> _dialogNuevoMensajePersonal() async {
    if (!await _asegurarGuardadoPrevio()) return;
    final titCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String importancia = 'alta';

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('Nuevo Mensaje Personalizado', style: TextStyle(fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _campo(titCtrl, 'Asunto / Título *', Icons.title),
                const SizedBox(height: 12),
                TextField(
                  controller: msgCtrl,
                  maxLines: 4,
                  decoration: _deco('Mensaje para el colaborador *', Icons.message_outlined),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: importancia,
                  decoration: _deco('Prioridad', Icons.flag_outlined),
                  items: const [
                    DropdownMenuItem(value: 'alta', child: Text('Importante / Urgente')),
                    DropdownMenuItem(value: 'media', child: Text('Informativo / Recordatorio')),
                    DropdownMenuItem(value: 'baja', child: Text('Felicitación / Bienvenida')),
                  ],
                  onChanged: (v) => setS(() => importancia = v!),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton.icon(
              onPressed: () async {
                if (titCtrl.text.trim().isEmpty || msgCtrl.text.trim().isEmpty) return;
                final destinatarioId = (_usuarioId != null && _usuarioId!.isNotEmpty)
                    ? _usuarioId!
                    : _empleadoId;
                final nombreEmp = _construirLegajoActual().nombreCompleto;
                Navigator.pop(ctx);

                try {
                  await _rrhh.enviarMensajePersonalizado(
                    empleadoId: destinatarioId,
                    empleadoNombre: nombreEmp,
                    titulo: titCtrl.text.trim(),
                    mensaje: msgCtrl.text.trim(),
                    importancia: importancia,
                  );
                  if (_usuarioId != null && _usuarioId!.isNotEmpty) {
                    try {
                      await NotificationService().notificarUsuario(
                        userId: _usuarioId!,
                        titulo: 'Mensaje de RRHH: ${titCtrl.text.trim()}',
                        cuerpo: msgCtrl.text.trim(),
                      );
                    } catch (_) {}
                  }
                  await _cargarSubregistros();
                  widget.onSaved();
                  _snack('Mensaje personalizado enviado al colaborador.');
                } catch (e) {
                  _snack('Error enviando mensaje: $e', error: true);
                }
              },
              icon: const Icon(Icons.send),
              label: const Text('Enviar Mensaje'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7C3AED)),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // TAB 5: MOF (MANUAL DE ORGANIZACIÓN Y FUNCIONES)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildTabMof() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionBanner(
            icon: Icons.assignment_ind_rounded,
            title: 'Manual de Organización y Funciones (MOF) Personalizado',
            subtitle:
                'Lo que redactes o adjuntes aquí se mostrará en la sección "Manual de Funciones (MOF)" de la hoja Mi Perfil del colaborador.',
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _mofObjetivoCtrl,
            maxLines: 3,
            decoration: _deco(
              '1. Objetivo Principal del Puesto',
              Icons.flag_circle_outlined,
              hint: 'Ej. Garantizar la operación segura y puntual del mixer cumpliendo los estándares de calidad de NovaConcret...',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _mofRespCtrl,
            maxLines: 5,
            decoration: _deco(
              '2. Responsabilidades y Funciones Específicas',
              Icons.check_circle_outline,
              hint: '• Verificar diariamente el checklist de la unidad.\n• Cumplir la programación asignada.\n• Reportar incidencias...',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _mofNormasCtrl,
            maxLines: 4,
            decoration: _deco(
              '3. Normas Internas y Seguridad (SST / EPP)',
              Icons.security_outlined,
              hint: '• Uso obligatorio de casco, botas de seguridad, chaleco y lentes.\n• Respetar límites de velocidad...',
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Row(
              children: [
                const Icon(Icons.picture_as_pdf_rounded, color: Colors.deepOrange, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Documento MOF Oficial (PDF Opcional)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      Text(
                        _mofPdfId != null && _mofPdfId!.isNotEmpty
                            ? 'Archivo cargado: ${_mofPdfNombre ?? "MOF.pdf"}'
                            : 'Ningún archivo PDF adjunto aún',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (_mofPdfId != null && _mofPdfId!.isNotEmpty)
                  IconButton(
                    tooltip: 'Ver MOF PDF',
                    icon: const Icon(Icons.visibility_outlined, color: _kPrimary),
                    onPressed: () => _rrhh.abrirArchivoMeta(
                      context,
                      rowId: _mofPdfId!,
                      nombreArchivo: _mofPdfNombre ?? 'MOF.pdf',
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: _subiendoArchivo
                      ? null
                      : () async {
                          if (!await _asegurarGuardadoPrevio()) return;
                          final picked = await official_picker.FilePicker.pickFiles(
                            type: official_picker.FileType.custom,
                            allowedExtensions: ['pdf'],
                            withData: true,
                          );
                          if (picked != null && picked.files.single.bytes != null) {
                            setState(() => _subiendoArchivo = true);
                            try {
                              final Uint8List bytes = picked.files.single.bytes!;
                              final id = await _rrhh.subirDocumentoEmpleado(
                                empleadoId: _empleadoId,
                                nombre: 'MOF Oficial - ${_cargoCtrl.text.trim()}',
                                categoria: 'MOF',
                                archivoNombre: picked.files.single.name,
                                bytes: bytes,
                                esMof: true,
                              );
                              setState(() {
                                _mofPdfId = id;
                                _mofPdfNombre = picked.files.single.name;
                              });
                              await _guardarFichaCompleta(cerrarAlTerminar: false);
                            } catch (e) {
                              _snack('Error subiendo PDF del MOF: $e', error: true);
                            } finally {
                              if (mounted) setState(() => _subiendoArchivo = false);
                            }
                          }
                        },
                  icon: const Icon(Icons.upload_file, size: 17),
                  label: Text(_mofPdfId != null ? 'Reemplazar PDF' : 'Subir MOF PDF'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // HELPERS UI
  // ─────────────────────────────────────────────────────────────────────────
  Widget _halfField(Widget child) {
    return LayoutBuilder(
      builder: (context, _) {
        final w = MediaQuery.of(context).size.width;
        return SizedBox(
          width: w >= 720 ? 395 : double.infinity,
          child: child,
        );
      },
    );
  }

  InputDecoration _deco(String label, IconData icon, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      alignLabelWithHint: true,
      prefixIcon: Icon(icon, color: _kPrimary, size: 19),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kPrimary, width: 1.6),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    );
  }

  Widget _campo(
    TextEditingController ctrl,
    String label,
    IconData icon, {
    TextInputType kb = TextInputType.text,
  }) {
    return TextField(
      controller: ctrl,
      keyboardType: kb,
      decoration: _deco(label, icon),
    );
  }

  Widget _sectionBanner({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Row(
        children: [
          Icon(icon, color: _kPrimary, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                    color: Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyBox(IconData icon, String title, String subtitle) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 58, color: Colors.grey.shade300),
          const SizedBox(height: 12),
          Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 15,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade500),
          ),
        ],
      ),
    );
  }
}
