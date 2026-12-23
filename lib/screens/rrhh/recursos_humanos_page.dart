// ═══════════════════════════════════════════════════════════════════════════
// Archivo: lib/screens/rrhh/recursos_humanos_page.dart
// Gestión Integral de Recursos Humanos — NovaConcret
//   • Expediente completo de cada colaborador conectado con "Mi Perfil"
//     (Datos, Foto, Documentación, Recibos/Boletas, Mensajes Personalizados y MOF)
//   • Control de Asistencia, Planilla Mensual, Avisos, Capacitaciones y Solicitudes
//   • Panel de Accesos y Permisos de Hojas protegido con contraseña exclusiva
//     para roles ADMIN y RRHH
// ═══════════════════════════════════════════════════════════════════════════

import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart' as official_picker;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/notificacion_service.dart';
import '../../core/services/rrhh_service.dart';
import 'legajo_empleado_dialog.dart';

const _avatarPalette = [
  Color(0xFF004899),
  Color(0xFF0284C7),
  Color(0xFFD97706),
  Color(0xFFDB2777),
  Color(0xFF7C3AED),
  Color(0xFF059669),
  Color(0xFFDC2626),
  Color(0xFF2563EB),
];

Color _avatarColor(String id) {
  final hash = id.codeUnits.fold(0, (s, c) => s + c);
  return _avatarPalette[hash % _avatarPalette.length];
}

class RecursosHumanosPage extends StatefulWidget {
  const RecursosHumanosPage({super.key});

  @override
  State<RecursosHumanosPage> createState() => _RecursosHumanosPageState();
}

class _RecursosHumanosPageState extends State<RecursosHumanosPage>
    with SingleTickerProviderStateMixin {
  final supabase = Supabase.instance.client;
  final _rrhh = RrhhService();
  late TabController _tabController;

  List<RrhhLegajo> _empleados = [];
  List<Map<String, dynamic>> _asistencias = [];
  List<Map<String, dynamic>> _planilla = [];
  List<Map<String, dynamic>> _comunicados = [];
  List<Map<String, dynamic>> _usuarios = [];
  Map<String, String> _emailsUsuarios = {};

  bool _loadingE = true,
      _loadingA = true,
      _loadingP = true,
      _loadingC = true,
      _loadingU = true;

  // Control de seguridad para pestaña Accesos (solo admin y rrhh + contraseña)
  bool _esAdminORrhh = false;
  bool _accesosDesbloqueado = false;
  bool _verificandoClave = false;
  final TextEditingController _claveAccesosCtrl = TextEditingController();

  String _busqueda = '';
  String _filtroArea = 'todos';
  int _mesSeleccionado = DateTime.now().month;
  final int _anio = DateTime.now().year;
  bool _sincronizacionInicialHecha = false;

  double get _planillaTotal => _planilla.fold(
        0,
        (s, p) => s + ((p['total_neto'] as num?)?.toDouble() ?? 0),
      );

  List<RrhhLegajo> get _filtrados {
    var lista = _empleados;
    if (_filtroArea != 'todos') {
      lista = lista.where((e) => e.area == _filtroArea).toList();
    }
    if (_busqueda.isNotEmpty) {
      final q = _busqueda.toLowerCase();
      lista = lista
          .where(
            (e) =>
                e.nombreCompleto.toLowerCase().contains(q) ||
                e.cargo.toLowerCase().contains(q) ||
                e.dni.toLowerCase().contains(q),
          )
          .toList();
    }
    return lista;
  }

  List<String> get _areas =>
      _empleados.map((e) => e.area).where((a) => a.isNotEmpty && a != '—').toSet().toList()
        ..sort();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 7, vsync: this);
    _cargarTodo();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _claveAccesosCtrl.dispose();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════
  // CARGA DE DATOS
  // ══════════════════════════════════════════════════════════════

  Future<void> _cargarTodo() async {
    final puedeAccesos = await _rrhh.usuarioActualPuedeGestionarAccesos();
    if (mounted) {
      setState(() => _esAdminORrhh = puedeAccesos);
    }

    await _cargarUsuarios();
    if (!_sincronizacionInicialHecha) {
      _sincronizacionInicialHecha = true;
      try {
        await _rrhh.sincronizarUsuariosConEmpleados();
      } catch (_) {}
    }

    await Future.wait([
      _cargarEmpleados(),
      _cargarPlanilla(),
      _cargarComunicados(),
    ]);
    await _cargarAsistencias();
  }

  Future<void> _cargarEmpleados() async {
    if (mounted) setState(() => _loadingE = true);
    try {
      final lista = await _rrhh.listarLegajos();
      if (mounted) {
        setState(() {
          _empleados = lista;
          _loadingE = false;
        });
      }
    } catch (e) {
      debugPrint('Error cargando legajos: $e');
      if (mounted) setState(() => _loadingE = false);
    }
  }

  Future<void> _cargarAsistencias() async {
    if (mounted) setState(() => _loadingA = true);
    try {
      final hoy = DateTime.now().toIso8601String().split('T')[0];
      final data = await supabase
          .from('asistencia_empleados')
          .select()
          .eq('fecha', hoy)
          .order('hora_entrada');
      if (mounted) {
        final list = <Map<String, dynamic>>[];
        for (final a in (data as List)) {
          final row = Map<String, dynamic>.from(a as Map);
          final empId = row['empleado_id']?.toString() ?? '';
          final emp = _empleados
              .where((e) => e.empleadoId == empId || e.usuarioId == empId)
              .firstOrNull;
          if (emp != null) {
            row['empleados'] = {
              'nombres': emp.nombres,
              'apellidos': emp.apellidos,
              'cargo': emp.cargo,
              'area': emp.area,
            };
          }
          list.add(row);
        }
        setState(() {
          _asistencias = list;
          _loadingA = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingA = false);
    }
  }

  Future<void> _cargarPlanilla() async {
    if (mounted) setState(() => _loadingP = true);
    try {
      final mes = '$_anio-${_mesSeleccionado.toString().padLeft(2, '0')}';
      final data = await _rrhh.listarPlanillaPorPeriodo(mes);
      if (mounted) {
        setState(() {
          _planilla = data;
          _loadingP = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _planilla = [];
          _loadingP = false;
        });
      }
    }
  }

  Future<void> _cargarComunicados() async {
    if (mounted) setState(() => _loadingC = true);
    try {
      final data = await supabase
          .from('comunicados')
          .select()
          .order('creado_en', ascending: false);
      if (mounted) {
        setState(() {
          _comunicados = List<Map<String, dynamic>>.from(data);
          _loadingC = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingC = false);
    }
  }

  Future<void> _cargarUsuarios() async {
    if (mounted) setState(() => _loadingU = true);
    try {
      final usuariosData = await supabase
          .from('usuarios')
          .select()
          .order('creado_en', ascending: false);
      final emailsData = await _rrhh.obtenerMapaEmailsUsuarios();
      if (mounted) {
        setState(() {
          _usuarios = List<Map<String, dynamic>>.from(usuariosData as List);
          _emailsUsuarios = emailsData;
          _loadingU = false;
        });
      }
    } catch (e) {
      debugPrint('Error cargando usuarios: $e');
      if (mounted) setState(() => _loadingU = false);
    }
  }

  // ══════════════════════════════════════════════════════════════
  // BUILD PRINCIPAL
  // ══════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FA),
      body: Column(
        children: [
          _buildHero(),
          _buildTabBar(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _tabPersonal(),
                _tabAsistencia(),
                _tabPlanilla(),
                _tabComunicados(),
                _tabCapacitaciones(),
                _tabSolicitudes(),
                _tabAccesos(),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: ListenableBuilder(
        listenable: _tabController,
        builder: (ctx, _) {
          switch (_tabController.index) {
            case 0:
              return FloatingActionButton.extended(
                onPressed: () => _abrirExpedienteEmpleado(),
                backgroundColor: const Color(0xFF004899),
                foregroundColor: Colors.white,
                icon: const Icon(Icons.person_add_outlined),
                label: const Text('Nuevo Expediente'),
              );
            case 1:
              return FloatingActionButton.extended(
                onPressed: _registrarAsistencia,
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                icon: const Icon(Icons.how_to_reg_outlined),
                label: const Text('Asistencia'),
              );
            case 3:
              return FloatingActionButton.extended(
                onPressed: _abrirFormComunicado,
                backgroundColor: Colors.blue.shade700,
                foregroundColor: Colors.white,
                icon: const Icon(Icons.campaign_outlined),
                label: const Text('Nuevo Aviso / Mensaje'),
              );
            case 4:
              return FloatingActionButton.extended(
                onPressed: _nuevaCapacitacionDialog,
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                icon: const Icon(Icons.upload_file),
                label: const Text('Subir Capacitación'),
              );
            case 6:
              if (!_esAdminORrhh || !_accesosDesbloqueado) {
                return const SizedBox.shrink();
              }
              return FloatingActionButton.extended(
                onPressed: () => _abrirFormUsuario(),
                backgroundColor: const Color(0xFF004899),
                foregroundColor: Colors.white,
                icon: const Icon(Icons.vpn_key_outlined),
                label: const Text('Nuevo Acceso'),
              );
            default:
              return const SizedBox.shrink();
          }
        },
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // HERO CABECERA CORPORATIVO NOVACONCRET
  // ══════════════════════════════════════════════════════════════

  Widget _buildHero() {
    final activosCount = _empleados.where((e) => e.activo).length;
    return Container(
      clipBehavior: Clip.hardEdge,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Color(0xFF002244),
            Color(0xFF003366),
            Color(0xFF004899),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white.withOpacity(0.2)),
                          ),
                          child: const Icon(Icons.badge_outlined, color: Colors.white, size: 24),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Recursos Humanos',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Legajos, Perfil, Documentos, Recibos, MOF y Accesos · NovaConcret',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Tooltip(
                    message: 'Sincronizar y actualizar datos',
                    child: InkWell(
                      onTap: () async {
                        await _rrhh.sincronizarUsuariosConEmpleados();
                        await _cargarTodo();
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white.withOpacity(0.2)),
                        ),
                        child: const Icon(Icons.sync_rounded, color: Colors.white, size: 20),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final isSmall = constraints.maxWidth < 650;
                  final planillaFmt =
                      'S/${_planillaTotal >= 1000 ? '${(_planillaTotal / 1000).toStringAsFixed(1)}K' : _planillaTotal.toStringAsFixed(0)}';
                  if (isSmall) {
                    return Column(
                      children: [
                        Row(
                          children: [
                            _kpiHero('Personal Activo', '$activosCount', Icons.people_alt_rounded, const Color(0xFF0284C7)),
                            const SizedBox(width: 10),
                            _kpiHero('Accesos', '${_usuarios.length}', Icons.admin_panel_settings_rounded, const Color(0xFF10B981)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            _kpiHero('Avisos / Msjs', '${_comunicados.length}', Icons.campaign_rounded, const Color(0xFFF59E0B)),
                            const SizedBox(width: 10),
                            _kpiHero('Planilla Mes', planillaFmt, Icons.account_balance_wallet_rounded, const Color(0xFF38BDF8)),
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      _kpiHero('Personal Activo', '$activosCount', Icons.people_alt_rounded, const Color(0xFF0284C7)),
                      const SizedBox(width: 10),
                      _kpiHero('Accesos Sistema', '${_usuarios.length}', Icons.admin_panel_settings_rounded, const Color(0xFF10B981)),
                      const SizedBox(width: 10),
                      _kpiHero('Avisos y Mensajes', '${_comunicados.length}', Icons.campaign_rounded, const Color(0xFFF59E0B)),
                      const SizedBox(width: 10),
                      _kpiHero('Total Planilla', planillaFmt, Icons.account_balance_wallet_rounded, const Color(0xFF38BDF8)),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiHero(String title, String value, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withOpacity(0.14)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.withOpacity(0.25),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: Colors.white, size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                  Text(
                    title,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.75),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      color: const Color(0xFF002244),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: const BoxDecoration(
          color: Color(0xFFF4F7FA),
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: Colors.white,
            unselectedLabelColor: const Color(0xFF64748B),
            indicatorSize: TabBarIndicatorSize.tab,
            labelPadding: const EdgeInsets.symmetric(horizontal: 16),
            indicator: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF003366), Color(0xFF004899)],
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            unselectedLabelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            dividerColor: Colors.transparent,
            tabs: [
              const Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.folder_shared_rounded, size: 16),
                  SizedBox(width: 8),
                  Text('Personal y Legajos'),
                ]),
              ),
              const Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.calendar_today_rounded, size: 16),
                  SizedBox(width: 8),
                  Text('Asistencia'),
                ]),
              ),
              const Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.account_balance_wallet_rounded, size: 16),
                  SizedBox(width: 8),
                  Text('Planilla'),
                ]),
              ),
              const Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.campaign_rounded, size: 16),
                  SizedBox(width: 8),
                  Text('Avisos y Mensajes'),
                ]),
              ),
              const Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.school_rounded, size: 16),
                  SizedBox(width: 8),
                  Text('Capacitaciones'),
                ]),
              ),
              const Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.assignment_rounded, size: 16),
                  SizedBox(width: 8),
                  Text('Solicitudes'),
                ]),
              ),
              Tab(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(
                    _accesosDesbloqueado ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  const Text('Accesos'),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // TAB 1: PERSONAL Y LEGAJOS (CONECTADO CON "MI PERFIL")
  // ══════════════════════════════════════════════════════════════

  void _abrirExpedienteEmpleado({RrhhLegajo? legajo, int initialTab = 0}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => LegajoEmpleadoDialog(
        legajoInicial: legajo,
        usuariosSistema: _usuarios,
        initialTab: initialTab,
        onSaved: () {
          _cargarEmpleados();
          _cargarPlanilla();
          _cargarComunicados();
          _cargarUsuarios();
        },
      ),
    );
  }

  Widget _tabPersonal() {
    if (_loadingE) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF004899)),
      );
    }

    final mesActual = DateTime.now().month;
    final cumpleaneros = _empleados.where((e) {
      if (e.fechaNacimiento.isEmpty) return false;
      try {
        final dt = DateTime.parse(e.fechaNacimiento);
        return dt.month == mesActual;
      } catch (_) {
        return false;
      }
    }).toList();

    return Column(
      children: [
        if (cumpleaneros.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Colors.orange.shade400, Colors.pink.shade400],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.cake, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '¡Este mes celebramos ${cumpleaneros.length} cumpleaños (${cumpleaneros.map((c) => c.nombres).join(", ")})!',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),

        // Buscador
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Buscar por nombre, cargo o DNI...',
                    hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13),
                    prefixIcon: const Icon(Icons.search, color: Color(0xFF004899)),
                    filled: true,
                    fillColor: const Color(0xFFF4F7FA),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: EdgeInsets.zero,
                  ),
                  onChanged: (v) => setState(() => _busqueda = v),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  final n = await _rrhh.sincronizarUsuariosConEmpleados();
                  await _cargarEmpleados();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        n > 0
                            ? 'Se sincronizaron $n cuentas al listado de Personal.'
                            : 'Todos los usuarios ya cuentan con expediente en Personal.',
                      ),
                      backgroundColor: const Color(0xFF004899),
                    ),
                  );
                },
                icon: const Icon(Icons.people_alt_outlined, size: 17),
                label: const Text('Sincronizar'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF004899),
                  side: const BorderSide(color: Color(0xFF004899)),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
        ),

        // Filtro por área
        Container(
          color: Colors.white,
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            children: [
              _areaChip('todos', 'Todos (${_empleados.length})'),
              ..._areas.map(
                (a) => _areaChip(
                  a,
                  '$a (${_empleados.where((e) => e.area == a).length})',
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFFF0F0F0)),

        Expanded(
          child: _filtrados.isEmpty
              ? _emptyState(
                  'No se encontraron colaboradores',
                  Icons.people_outline,
                  accion: 'Crear Expediente',
                  onAccion: () => _abrirExpedienteEmpleado(),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
                  itemCount: _filtrados.length,
                  itemBuilder: (ctx, i) => _empleadoCard(_filtrados[i], i),
                ),
        ),
      ],
    );
  }

  Widget _areaChip(String val, String label) {
    final selected = _filtroArea == val;
    return GestureDetector(
      onTap: () => setState(() => _filtroArea = val),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF004899) : const Color(0xFFF4F7FA),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? const Color(0xFF004899) : Colors.grey.shade200,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.grey.shade700,
            fontSize: 12,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _empleadoCard(RrhhLegajo e, int i) {
    final color = _avatarColor(e.empleadoId);
    ImageProvider? avatarImg;
    if (e.fotoUrl != null && e.fotoUrl!.isNotEmpty) {
      if (e.fotoUrl!.startsWith('data:image')) {
        try {
          avatarImg = MemoryImage(base64Decode(e.fotoUrl!.split(',').last));
        } catch (_) {}
      } else if (e.fotoUrl!.startsWith('http')) {
        avatarImg = NetworkImage(e.fotoUrl!);
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _abrirExpedienteEmpleado(legajo: e, initialTab: 0),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: color.withOpacity(0.15),
                    backgroundImage: avatarImg,
                    child: avatarImg == null
                        ? Text(
                            e.iniciales,
                            style: TextStyle(
                              color: color,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.nombreCompleto,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${e.cargo.isNotEmpty ? e.cargo : "Sin cargo"}  •  ${e.dni.isNotEmpty ? "DNI ${e.dni}" : "DNI pendiente"}',
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _miniTag(
                              e.area,
                              const Color(0xFFEFF6FF),
                              const Color(0xFF004899),
                            ),
                            _miniTag(
                              e.estado,
                              e.activo
                                  ? const Color(0xFFD1FAE5)
                                  : const Color(0xFFFEE2E2),
                              e.activo
                                  ? const Color(0xFF059669)
                                  : const Color(0xFFDC2626),
                            ),
                            if (e.mofObjetivo.isNotEmpty || e.mofPdfId != null)
                              _miniTag(
                                'MOF Listo',
                                const Color(0xFFFFF7ED),
                                Colors.deepOrange,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (e.sueldoBase > 0)
                    Text(
                      'S/${e.sueldoBase.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF004899),
                        fontSize: 14,
                      ),
                    ),
                ],
              ),
              const Divider(height: 18),
              // Botonera directa de gestión del Expediente / Perfil
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _quickChip(
                      Icons.person_outline,
                      'Perfil',
                      const Color(0xFF004899),
                      () => _abrirExpedienteEmpleado(legajo: e, initialTab: 0),
                    ),
                    const SizedBox(width: 8),
                    _quickChip(
                      Icons.folder_copy_outlined,
                      'Documentos',
                      const Color(0xFF0369A1),
                      () => _abrirExpedienteEmpleado(legajo: e, initialTab: 1),
                    ),
                    const SizedBox(width: 8),
                    _quickChip(
                      Icons.receipt_long_outlined,
                      'Recibos / Boletas',
                      const Color(0xFF059669),
                      () => _abrirExpedienteEmpleado(legajo: e, initialTab: 2),
                    ),
                    const SizedBox(width: 8),
                    _quickChip(
                      Icons.mark_email_unread_outlined,
                      'Mensaje Personal',
                      const Color(0xFF7C3AED),
                      () => _abrirExpedienteEmpleado(legajo: e, initialTab: 3),
                    ),
                    const SizedBox(width: 8),
                    _quickChip(
                      Icons.assignment_ind_outlined,
                      'MOF',
                      Colors.deepOrange.shade700,
                      () => _abrirExpedienteEmpleado(legajo: e, initialTab: 4),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fade(delay: (i * 35).ms).slideX(begin: 0.03);
  }

  Widget _quickChip(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniTag(String label, Color bg, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold),
        ),
      );

  // ══════════════════════════════════════════════════════════════
  // TAB 2: ASISTENCIA
  // ══════════════════════════════════════════════════════════════

  Widget _tabAsistencia() {
    if (_loadingA) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF004899)),
      );
    }

    final hoy = DateTime.now();
    const meses = [
      'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
      'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
    ];
    final fechaFmt = '${hoy.day} de ${meses[hoy.month - 1]} de ${hoy.year}';

    final presentes = _asistencias
        .where((a) => (a['estado'] ?? '').toString().toLowerCase() == 'presente')
        .length;
    final tarde = _asistencias
        .where((a) => (a['estado'] ?? '').toString().toLowerCase() == 'tarde')
        .length;
    final faltas = _asistencias
        .where((a) => (a['estado'] ?? '').toString().toLowerCase() == 'falta')
        .length;

    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.calendar_today, color: Color(0xFF004899), size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Asistencia de Hoy',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        Text(
                          fechaFmt,
                          style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_asistencias.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    _asistResumen('$presentes', 'Presentes', const Color(0xFFD1FAE5), const Color(0xFF059669)),
                    const SizedBox(width: 8),
                    _asistResumen('$tarde', 'Tarde', const Color(0xFFFEF3C7), const Color(0xFFD97706)),
                    const SizedBox(width: 8),
                    _asistResumen('$faltas', 'Faltas', const Color(0xFFFEE2E2), const Color(0xFFDC2626)),
                    const SizedBox(width: 8),
                    _asistResumen('${_asistencias.length}', 'Total', const Color(0xFFEFF6FF), const Color(0xFF004899)),
                  ],
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _asistencias.isEmpty
              ? _emptyState(
                  'Sin asistencias registradas hoy',
                  Icons.event_busy_outlined,
                  accion: 'Registrar Asistencia',
                  onAccion: _registrarAsistencia,
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
                  itemCount: _asistencias.length,
                  itemBuilder: (ctx, i) {
                    final a = _asistencias[i];
                    final emp = a['empleados'] as Map<String, dynamic>?;
                    final nombre = emp != null
                        ? '${emp['nombres']} ${emp['apellidos']}'.trim()
                        : 'Colaborador';
                    final cargo = emp?['cargo'] ?? '—';
                    final estado = a['estado']?.toString() ?? 'presente';
                    final horaE = a['hora_entrada']?.toString() ?? '—';
                    final horaS = a['hora_salida']?.toString() ?? 'Sin salida';
                    final (iconD, colorD) = _estadoAsist(estado);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: colorD.withOpacity(0.15),
                            child: Icon(iconD, color: colorD, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(nombre, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                Text(cargo, style: TextStyle(color: Colors.grey.shade500, fontSize: 12)),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              _miniTag(estado.toUpperCase(), colorD.withOpacity(0.12), colorD),
                              const SizedBox(height: 4),
                              Text('↑ $horaE  ↓ $horaS', style: TextStyle(color: Colors.grey.shade400, fontSize: 11)),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _asistResumen(String valor, String label, Color bg, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Column(
          children: [
            Text(valor, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: color)),
            Text(label, style: TextStyle(color: color.withOpacity(0.8), fontSize: 10, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  (IconData, Color) _estadoAsist(String estado) {
    switch (estado.toLowerCase()) {
      case 'tarde':
        return (Icons.access_time, const Color(0xFFD97706));
      case 'falta':
        return (Icons.cancel_outlined, const Color(0xFFDC2626));
      case 'permiso':
        return (Icons.verified_outlined, const Color(0xFF2563EB));
      default:
        return (Icons.check_circle_outline, const Color(0xFF059669));
    }
  }

  void _registrarAsistencia() {
    String? empId;
    String estado = 'presente';
    final horaCtrl = TextEditingController(text: TimeOfDay.now().format(context));
    bool guardando = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Container(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
            left: 24,
            right: 24,
            top: 24,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Registrar Asistencia',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                ),
                const SizedBox(height: 20),
                DropdownButtonFormField<String>(
                  value: empId,
                  decoration: InputDecoration(
                    labelText: 'Colaborador *',
                    prefixIcon: const Icon(Icons.person_outline, color: Color(0xFF0284C7), size: 18),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  hint: const Text('Selecciona el colaborador'),
                  items: _empleados
                      .where((e) => e.activo)
                      .map((e) => DropdownMenuItem(value: e.empleadoId, child: Text(e.nombreCompleto)))
                      .toList(),
                  onChanged: (val) => setS(() => empId = val),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  value: estado,
                  decoration: InputDecoration(
                    labelText: 'Estado',
                    prefixIcon: const Icon(Icons.flag_outlined, color: Color(0xFF0284C7), size: 18),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'presente', child: Text('PRESENTE')),
                    DropdownMenuItem(value: 'tarde', child: Text('TARDE')),
                    DropdownMenuItem(value: 'permiso', child: Text('PERMISO')),
                    DropdownMenuItem(value: 'falta', child: Text('FALTA')),
                  ],
                  onChanged: (val) => setS(() => estado = val!),
                ),
                const SizedBox(height: 16),
                _input(horaCtrl, 'Hora de Entrada', Icons.access_time_outlined),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: (guardando || empId == null)
                        ? null
                        : () async {
                            setS(() => guardando = true);
                            try {
                              final hoy = DateTime.now().toIso8601String().split('T')[0];
                              await supabase.from('asistencia_empleados').insert({
                                'empleado_id': empId,
                                'fecha': hoy,
                                'estado': estado,
                                'hora_entrada': horaCtrl.text.trim(),
                              });
                              if (ctx.mounted) Navigator.pop(ctx);
                              _cargarAsistencias();
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Asistencia registrada'), backgroundColor: Color(0xFF059669)),
                              );
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Error al registrar: $e'), backgroundColor: Colors.red),
                              );
                              setS(() => guardando = false);
                            }
                          },
                    icon: const Icon(Icons.how_to_reg_outlined),
                    label: const Text('Guardar Asistencia'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // TAB 3: PLANILLA Y RECIBOS MENSUALES
  // ══════════════════════════════════════════════════════════════

  static const _meses = [
    'Ene', 'Feb', 'Mar', 'Abr', 'May', 'Jun',
    'Jul', 'Ago', 'Sep', 'Oct', 'Nov', 'Dic',
  ];

  Widget _tabPlanilla() {
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.date_range, color: Color(0xFF004899), size: 16),
                  const SizedBox(width: 6),
                  Text(
                    'Planilla y Recibos $_anio — Selecciona el mes',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 34,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: 12,
                  itemBuilder: (ctx, i) {
                    final sel = _mesSeleccionado == i + 1;
                    return GestureDetector(
                      onTap: () {
                        setState(() => _mesSeleccionado = i + 1);
                        _cargarPlanilla();
                      },
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: sel ? const Color(0xFF004899) : const Color(0xFFF4F7FA),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: sel ? const Color(0xFF004899) : Colors.grey.shade200,
                          ),
                        ),
                        child: Text(
                          _meses[i],
                          style: TextStyle(
                            color: sel ? Colors.white : Colors.grey.shade700,
                            fontSize: 12,
                            fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (!_loadingP && _planilla.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF004899), Color(0xFF0090F0)],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.payments_outlined, color: Colors.white, size: 20),
                      const SizedBox(width: 10),
                      Text(
                        'Total Planilla: S/${_planillaTotal.toStringAsFixed(2)}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                      const Spacer(),
                      Text(
                        '${_planilla.length} recibos',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loadingP
              ? const Center(child: CircularProgressIndicator(color: Color(0xFF004899)))
              : _planilla.isEmpty
                  ? _emptyState(
                      'Sin recibos ni planilla cargada en ${_meses[_mesSeleccionado - 1]} $_anio.\nPuedes subirlos desde el botón "Recibos / Boletas" de cada colaborador.',
                      Icons.account_balance_wallet_outlined,
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
                      itemCount: _planilla.length,
                      itemBuilder: (ctx, i) {
                        final p = _planilla[i];
                        final emp = p['empleados'] as Map<String, dynamic>?;
                        final nombre = emp != null
                            ? '${emp['nombres']} ${emp['apellidos']}'.trim()
                            : 'Colaborador';
                        final cargo = emp?['cargo'] ?? '—';
                        final concepto = p['concepto']?.toString() ?? 'Boleta de Pago';
                        final bruto = (p['sueldo_bruto'] as num?)?.toDouble() ?? 0;
                        final descuentos = (p['total_descuentos'] as num?)?.toDouble() ?? 0;
                        final neto = (p['total_neto'] as num?)?.toDouble() ?? 0;
                        final color = _avatarColor(p['empleado_id']?.toString() ?? i.toString());

                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 20,
                                    backgroundColor: color.withOpacity(0.15),
                                    child: Text(
                                      nombre.isNotEmpty ? nombre[0].toUpperCase() : '?',
                                      style: TextStyle(color: color, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(nombre, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                        Text('$concepto · $cargo', style: TextStyle(color: Colors.grey.shade500, fontSize: 12)),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Ver PDF',
                                    icon: const Icon(Icons.picture_as_pdf_outlined, color: Color(0xFF0284C7)),
                                    onPressed: () => _rrhh.abrirArchivoMeta(
                                      context,
                                      rowId: p['id'].toString(),
                                      nombreArchivo: 'boleta_$nombre.pdf',
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        'S/${neto.toStringAsFixed(2)}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                          color: Color(0xFF004899),
                                        ),
                                      ),
                                      Text('Neto', style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  _planillaFila('Sueldo Bruto', bruto, const Color(0xFF059669)),
                                  const SizedBox(width: 8),
                                  _planillaFila('Descuentos', descuentos, const Color(0xFFDC2626)),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _planillaFila(String label, double valor, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: Colors.grey.shade600, fontSize: 10, fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text('S/${valor.toStringAsFixed(2)}', style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13)),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // TAB 4: AVISOS GLOBALES Y MENSAJES PERSONALIZADOS
  // ══════════════════════════════════════════════════════════════

  Widget _tabComunicados() {
    if (_loadingC) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF004899)));
    }
    if (_comunicados.isEmpty) {
      return _emptyState(
        'No hay avisos ni mensajes publicados',
        Icons.campaign_outlined,
        accion: 'Publicar Aviso o Mensaje',
        onAccion: _abrirFormComunicado,
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
      itemCount: _comunicados.length,
      itemBuilder: (ctx, i) {
        final c = _comunicados[i];
        final rawTitulo = c['titulo']?.toString() ?? '';
        final parsedPersonal = RrhhService.parsearMensajePersonal(c);
        final esPersonal = parsedPersonal != null;

        final tituloVisible = esPersonal ? parsedPersonal['titulo']! : rawTitulo;
        final importancia = c['importancia']?.toString() ?? 'media';

        final (bgColor, iconColor, iconD) = esPersonal
            ? (const Color(0xFFF5F3FF), const Color(0xFF7C3AED), Icons.person_pin_rounded)
            : switch (importancia) {
                'alta' => (const Color(0xFFFEF2F2), const Color(0xFFDC2626), Icons.warning_amber_rounded),
                'baja' => (const Color(0xFFF0FDF4), const Color(0xFF059669), Icons.info_outline),
                _ => (const Color(0xFFEFF6FF), const Color(0xFF2563EB), Icons.campaign_outlined),
              };

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: iconColor.withOpacity(0.22)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(10)),
                child: Icon(iconD, color: iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tituloVisible,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _miniTag(
                          esPersonal
                              ? 'PARA: ${parsedPersonal['empleado_nombre']!.toUpperCase()}'
                              : 'GENERAL · ${importancia.toUpperCase()}',
                          bgColor,
                          iconColor,
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                          onPressed: () async {
                            await _rrhh.eliminarComunicado(c['id'].toString());
                            _cargarComunicados();
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      c['mensaje'] ?? '',
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 13, height: 1.4),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      c['fecha'] ?? '',
                      style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _abrirFormComunicado() {
    final tituloCtrl = TextEditingController();
    final mensajeCtrl = TextEditingController();
    String importancia = 'media';
    String? destinatarioId; // null = todos, valor = mensaje personalizado
    bool publicando = false;
    final formKey = GlobalKey<FormState>();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Container(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
            left: 24,
            right: 24,
            top: 24,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Publicar Aviso General o Mensaje Personalizado',
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                    ),
                    const SizedBox(height: 18),
                    DropdownButtonFormField<String?>(
                      value: destinatarioId,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Destinatario',
                        prefixIcon: const Icon(Icons.people_outline, color: Color(0xFF004899)),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Todo el personal (Comunicado General)'),
                        ),
                        ..._empleados.map(
                          (e) => DropdownMenuItem<String?>(
                            value: e.usuarioId?.isNotEmpty == true ? e.usuarioId : e.empleadoId,
                            child: Text('Personalizado: ${e.nombreCompleto} (${e.cargo})'),
                          ),
                        ),
                      ],
                      onChanged: (v) => setS(() => destinatarioId = v),
                    ),
                    const SizedBox(height: 14),
                    _input(tituloCtrl, 'Título *', Icons.title, requerido: true),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: mensajeCtrl,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: 'Mensaje *',
                        alignLabelWithHint: true,
                        prefixIcon: const Icon(Icons.description_outlined, color: Color(0xFF004899)),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Requerido' : null,
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      value: importancia,
                      decoration: InputDecoration(
                        labelText: 'Importancia',
                        prefixIcon: const Icon(Icons.priority_high, color: Color(0xFF004899)),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'baja', child: Text('BAJA / FELICITACIÓN')),
                        DropdownMenuItem(value: 'media', child: Text('MEDIA / INFORMATIVO')),
                        DropdownMenuItem(value: 'alta', child: Text('ALTA / URGENTE')),
                      ],
                      onChanged: (val) => setS(() => importancia = val!),
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: publicando
                            ? null
                            : () async {
                                if (!formKey.currentState!.validate()) return;
                                setS(() => publicando = true);
                                try {
                                  if (destinatarioId == null) {
                                    await supabase.from('comunicados').insert({
                                      'titulo': tituloCtrl.text.trim(),
                                      'mensaje': mensajeCtrl.text.trim(),
                                      'importancia': importancia,
                                      'fecha': DateTime.now().toIso8601String().split('T')[0],
                                    });
                                    await NotificationService().notificarATodos(
                                      titulo: 'Nuevo Comunicado: ${tituloCtrl.text.trim()}',
                                      cuerpo: mensajeCtrl.text.trim(),
                                    );
                                  } else {
                                    final emp = _empleados.firstWhere(
                                      (x) =>
                                          x.usuarioId == destinatarioId ||
                                          x.empleadoId == destinatarioId,
                                      orElse: () => RrhhLegajo(
                                        empleadoId: destinatarioId!,
                                        nombres: 'Colaborador',
                                        apellidos: '',
                                      ),
                                    );
                                    await _rrhh.enviarMensajePersonalizado(
                                      empleadoId: destinatarioId!,
                                      empleadoNombre: emp.nombreCompleto,
                                      titulo: tituloCtrl.text.trim(),
                                      mensaje: mensajeCtrl.text.trim(),
                                      importancia: importancia,
                                    );
                                    try {
                                      await NotificationService().notificarUsuario(
                                        userId: destinatarioId!,
                                        titulo: 'Mensaje de RRHH: ${tituloCtrl.text.trim()}',
                                        cuerpo: mensajeCtrl.text.trim(),
                                      );
                                    } catch (_) {}
                                  }
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  _cargarComunicados();
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Publicado exitosamente'),
                                      backgroundColor: Color(0xFF059669),
                                    ),
                                  );
                                } catch (e) {
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
                                  );
                                  setS(() => publicando = false);
                                }
                              },
                        icon: const Icon(Icons.send),
                        label: Text(destinatarioId == null ? 'Publicar a Todos' : 'Enviar Mensaje Personalizado'),
                        style: FilledButton.styleFrom(
                          backgroundColor: destinatarioId == null ? Colors.blue.shade700 : const Color(0xFF7C3AED),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // TAB 5: CAPACITACIONES
  // ══════════════════════════════════════════════════════════════

  Widget _tabCapacitaciones() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _nuevaCapacitacionDialog,
              icon: const Icon(Icons.add),
              label: const Text('Nueva Capacitación (PDF)'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF004899)),
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: supabase
                .from('capacitaciones')
                .select('id, titulo, descripcion, fecha_publicacion, created_at')
                .order('created_at', ascending: false),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final caps = (snapshot.data ?? [])
                  .where((c) => !RrhhService.esMetaRow(c['titulo']?.toString()))
                  .toList();
              if (caps.isEmpty) {
                return _emptyState('No hay capacitaciones publicadas', Icons.school_outlined);
              }
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: caps.length,
                itemBuilder: (ctx, i) {
                  final c = caps[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFE0F2FE),
                        child: Icon(Icons.school_outlined, color: Color(0xFF0284C7)),
                      ),
                      title: Text(c['titulo']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(c['descripcion']?.toString() ?? ''),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Ver Material PDF',
                            icon: const Icon(Icons.picture_as_pdf_outlined, color: Color(0xFF004899)),
                            onPressed: () => _rrhh.abrirArchivoMeta(
                              context,
                              rowId: c['id'].toString(),
                              nombreArchivo: '${c['titulo'] ?? "capacitacion"}.pdf',
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.red),
                            onPressed: () async {
                              await supabase.from('capacitaciones').delete().eq('id', c['id']);
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  void _nuevaCapacitacionDialog() {
    final tituloCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Nueva Capacitación'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: tituloCtrl, decoration: const InputDecoration(labelText: 'Título *')),
            const SizedBox(height: 8),
            TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Descripción')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _subirCapacitacion(tituloCtrl.text.trim(), descCtrl.text.trim());
            },
            child: const Text('Siguiente (Elegir PDF)'),
          ),
        ],
      ),
    );
  }

  Future<void> _subirCapacitacion(String titulo, String descripcion) async {
    if (titulo.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('El título es requerido')),
      );
      return;
    }
    try {
      final result = await official_picker.FilePicker.pickFiles(
        type: official_picker.FileType.custom,
        allowedExtensions: ['pdf'],
        withData: true,
      );

      if (result != null && result.files.single.bytes != null) {
        final Uint8List fileBytes = result.files.single.bytes!;
        final fileName = result.files.single.name;

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Subiendo material de capacitación...')),
        );

        String archivoUrlOrData;
        try {
          final path = '${DateTime.now().millisecondsSinceEpoch}_$fileName';
          await supabase.storage.from('capacitaciones').uploadBinary(
                path,
                fileBytes,
                fileOptions: const FileOptions(upsert: true, contentType: 'application/pdf'),
              );
          archivoUrlOrData = path;
        } catch (_) {
          // Fallback automático a Data URI en base de datos si no existe el bucket
          archivoUrlOrData = 'data:application/pdf;base64,${base64Encode(fileBytes)}';
        }

        await supabase.from('capacitaciones').insert({
          'titulo': titulo,
          'descripcion': descripcion,
          'archivo_pdf_url': archivoUrlOrData,
        });

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Capacitación publicada exitosamente'),
            backgroundColor: Colors.green,
          ),
        );
        setState(() {});
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al subir: $e'), backgroundColor: Colors.red),
      );
    }
  }

  // ══════════════════════════════════════════════════════════════
  // TAB 6: SOLICITUDES
  // ══════════════════════════════════════════════════════════════

  Widget _tabSolicitudes() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: supabase
          .from('solicitudes_empleados')
          .select()
          .order('created_at', ascending: false),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Error: ${snapshot.error}'));
        }
        final solicitudes = snapshot.data ?? [];
        if (solicitudes.isEmpty) {
          return _emptyState('No hay solicitudes registradas', Icons.assignment_outlined);
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: solicitudes.length,
          itemBuilder: (ctx, i) {
            final sol = solicitudes[i];
            final empId = sol['empleado_id']?.toString() ?? '';
            final empObj = _empleados
                .where((e) => e.empleadoId == empId || e.usuarioId == empId)
                .firstOrNull;
            final nombreEmpleado = empObj != null
                ? empObj.nombreCompleto
                : (sol['empleado_nombre'] ?? 'Colaborador');
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: ListTile(
                title: Text(
                  '${sol['tipo_solicitud']} — $nombreEmpleado',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'Fecha Solicitada: ${sol['fecha_solicitada']}\n'
                  'Estado: ${sol['estado']}'
                  '${(sol['comentarios'] ?? '').toString().isNotEmpty ? "\nComentario: ${sol['comentarios']}" : ""}',
                ),
                isThreeLine: true,
                trailing: sol['estado'] == 'Pendiente'
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.check_circle, color: Colors.green),
                            onPressed: () => _actualizarEstadoSolicitud(sol['id'].toString(), 'Aprobado'),
                          ),
                          IconButton(
                            icon: const Icon(Icons.cancel, color: Colors.red),
                            onPressed: () => _actualizarEstadoSolicitud(sol['id'].toString(), 'Rechazado'),
                          ),
                        ],
                      )
                    : Icon(
                        sol['estado'] == 'Aprobado' ? Icons.check_circle : Icons.cancel,
                        color: sol['estado'] == 'Aprobado' ? Colors.green : Colors.red,
                      ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _actualizarEstadoSolicitud(String id, String estado) async {
    try {
      await supabase.from('solicitudes_empleados').update({'estado': estado}).eq('id', id);
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  // ══════════════════════════════════════════════════════════════
  // TAB 7: ACCESOS Y PERMISOS DE HOJAS (SOLO ADMIN Y RRHH + CLAVE)
  // ══════════════════════════════════════════════════════════════

  Widget _tabAccesos() {
    if (!_esAdminORrhh) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 460),
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.red.shade100),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.gpp_bad_outlined, size: 58, color: Colors.red.shade400),
                const SizedBox(height: 14),
                const Text(
                  'Acceso Exclusivo para ADMIN y RRHH',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'Únicamente los usuarios con rol "admin" o "rrhh" están autorizados para otorgar accesos a hojas o gestionar cuentas del sistema.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!_accesosDesbloqueado) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 440),
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF002244).withOpacity(0.08),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: const BoxDecoration(
                    color: Color(0xFFEFF6FF),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.lock_person_rounded, size: 40, color: Color(0xFF004899)),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Autorización de Accesos',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF1E293B)),
                ),
                const SizedBox(height: 8),
                Text(
                  'Ingresa la contraseña exclusiva de ADMIN / RRHH para gestionar usuarios y otorgar permisos de hojas adicionales.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 22),
                TextField(
                  controller: _claveAccesosCtrl,
                  obscureText: true,
                  onSubmitted: (_) => _intentarDesbloquearAccesos(),
                  decoration: InputDecoration(
                    labelText: 'Contraseña de Accesos (Admin / RRHH)',
                    prefixIcon: const Icon(Icons.key_rounded, color: Color(0xFF004899)),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _verificandoClave ? null : _intentarDesbloquearAccesos,
                    icon: _verificandoClave
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.lock_open_rounded),
                    label: Text(_verificandoClave ? 'Verificando...' : 'Desbloquear Panel de Accesos'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF004899),
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_loadingU) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF004899)));
    }

    return Column(
      children: [
        // Barra de seguridad desbloqueada
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              const Icon(Icons.verified_user_rounded, color: Color(0xFF059669), size: 18),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Modo autorizado (ADMIN / RRHH) · Puedes gestionar usuarios y permisos de hojas.',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
                ),
              ),
              TextButton.icon(
                onPressed: _dialogCambiarClaveAccesos,
                icon: const Icon(Icons.password_rounded, size: 16),
                label: const Text('Cambiar Clave', style: TextStyle(fontSize: 12)),
              ),
              TextButton.icon(
                onPressed: () {
                  _claveAccesosCtrl.clear();
                  setState(() => _accesosDesbloqueado = false);
                },
                icon: const Icon(Icons.lock_outline, size: 16, color: Colors.redAccent),
                label: const Text('Bloquear', style: TextStyle(fontSize: 12, color: Colors.redAccent)),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _usuarios.isEmpty
              ? _emptyState(
                  'No hay usuarios creados',
                  Icons.vpn_key_off_outlined,
                  accion: 'Crear Acceso',
                  onAccion: () => _abrirFormUsuario(),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
                  itemCount: _usuarios.length,
                  itemBuilder: (ctx, i) {
                    final u = _usuarios[i];
                    final uid = u['id']?.toString() ?? '';
                    final nombre = (u['nombre']?.toString().trim().isNotEmpty == true)
                        ? u['nombre'].toString().trim()
                        : 'Usuario sin nombre';
                    final rol = (u['rol'] ?? 'empleados').toString();
                    final email = _emailsUsuarios[uid] ?? '';
                    final color = _avatarColor(uid.isNotEmpty ? uid : i.toString());
                    final (rolColor, rolBg) = _rolColors(rol);
                    final esMiSesion = supabase.auth.currentUser?.id == uid;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.04),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: color.withOpacity(0.15),
                              child: Text(
                                nombre.isNotEmpty ? nombre[0].toUpperCase() : '?',
                                style: TextStyle(color: color, fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          nombre,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                            color: Color(0xFF1E293B),
                                          ),
                                        ),
                                      ),
                                      if (esMiSesion) ...[
                                        const SizedBox(width: 8),
                                        _miniTag('TU SESIÓN', const Color(0xFFD1FAE5), const Color(0xFF059669)),
                                      ],
                                    ],
                                  ),
                                  if (email.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        email,
                                        style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                                      ),
                                    ),
                                  const SizedBox(height: 5),
                                  _miniTag(rol.toUpperCase(), rolBg, rolColor),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, color: Color(0xFF004899)),
                                  tooltip: 'Editar Rol y Hojas Permitidas',
                                  onPressed: () => _abrirFormUsuario(usuario: u),
                                ),
                                IconButton(
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: esMiSesion ? Colors.grey.shade300 : Colors.redAccent,
                                  ),
                                  tooltip: esMiSesion
                                      ? 'No puedes eliminar tu sesión activa'
                                      : 'Eliminar Acceso Antiguo',
                                  onPressed: esMiSesion
                                      ? null
                                      : () => _confirmarEliminacionUsuario(uid, nombre),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _intentarDesbloquearAccesos() async {
    setState(() => _verificandoClave = true);
    final ok = await _rrhh.verificarClaveAccesos(_claveAccesosCtrl.text);
    if (!mounted) return;
    setState(() => _verificandoClave = false);
    if (ok) {
      _claveAccesosCtrl.clear();
      setState(() => _accesosDesbloqueado = true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Contraseña de autorización incorrecta.'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _dialogCambiarClaveAccesos() {
    final actualCtrl = TextEditingController();
    final nuevaCtrl = TextEditingController();
    bool guardando = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('Cambiar Contraseña de Accesos', style: TextStyle(fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Esta contraseña la comparten únicamente los usuarios con rol ADMIN y RRHH para autorizar permisos de hojas.',
                  style: TextStyle(fontSize: 12.5, color: Colors.black54),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: actualCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Contraseña Actual *',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nuevaCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Nueva Contraseña (mín. 4 caracteres) *',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(
              onPressed: guardando
                  ? null
                  : () async {
                      setS(() => guardando = true);
                      try {
                        await _rrhh.cambiarClaveAccesos(
                          claveActual: actualCtrl.text,
                          nuevaClave: nuevaCtrl.text,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Contraseña de accesos actualizada correctamente.'),
                            backgroundColor: Color(0xFF059669),
                          ),
                        );
                      } catch (e) {
                        setS(() => guardando = false);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('$e'), backgroundColor: Colors.red),
                        );
                      }
                    },
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF004899)),
              child: const Text('Actualizar Contraseña'),
            ),
          ],
        ),
      ),
    );
  }

  (Color, Color) _rolColors(String rol) {
    return switch (rol) {
      'admin' => (const Color(0xFF7C3AED), const Color(0xFFF5F3FF)),
      'programacion' => (const Color(0xFF0284C7), const Color(0xFFF0F9FF)),
      'calidad' => (const Color(0xFFD97706), const Color(0xFFFFFBEB)),
      'ventas' => (const Color(0xFF2563EB), const Color(0xFFEFF6FF)),
      'asesor' => (const Color(0xFFDB2777), const Color(0xFFFDF2F8)),
      'operador' => (const Color(0xFF059669), const Color(0xFFF0FDF4)),
      'logistica' => (const Color(0xFFC026D3), const Color(0xFFFDF4FF)),
      'rrhh' => (const Color(0xFF0284C7), const Color(0xFFF0F9FF)),
      _ => (const Color(0xFF64748B), const Color(0xFFF8FAFC)),
    };
  }

  Future<void> _confirmarEliminacionUsuario(String userId, String nombre) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Eliminar Acceso de Usuario'),
        content: Text(
          '¿Confirmas que deseas eliminar el acceso de "$nombre"?\n\n'
          'El usuario ya no podrá iniciar sesión en el ERP y sus permisos de hojas serán revocados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Sí, Eliminar Acceso'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await _rrhh.eliminarAccesoUsuario(userId);
        await _cargarUsuarios();
        await _cargarEmpleados();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Acceso de "$nombre" eliminado exitosamente.'),
              backgroundColor: const Color(0xFF059669),
            ),
          );
        }
      } catch (e) {
        debugPrint('Error eliminando usuario: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error al eliminar: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  void _abrirFormUsuario({Map<String, dynamic>? usuario}) {
    final esEdicion = usuario != null;
    final nombreCtrl = TextEditingController(text: esEdicion ? (usuario['nombre'] ?? '') : '');
    final emailCtrl = TextEditingController(
      text: esEdicion ? (_emailsUsuarios[usuario['id']?.toString() ?? ''] ?? '') : '',
    );
    final passCtrl = TextEditingController();
    String rol = esEdicion ? (usuario['rol'] ?? 'empleados').toString() : 'empleados';
    const roles = [
      'admin',
      'rrhh',
      'programacion',
      'logistica',
      'calidad',
      'ventas',
      'asesor',
      'jefe_operadores',
      'operador',
      'produccion',
      'empleados',
    ];
    if (!roles.contains(rol)) rol = 'empleados';

    final List<Map<String, dynamic>> modulosDisponibles = [
      {'id': 'dashboard', 'nombre': 'Dashboard', 'icono': Icons.analytics_outlined},
      {'id': 'ventas', 'nombre': 'Ventas y Seguimiento', 'icono': Icons.point_of_sale_outlined},
      {'id': 'asesores', 'nombre': 'Asesores', 'icono': Icons.person_pin_circle_outlined},
      {'id': 'comercial', 'nombre': 'Comercial', 'icono': Icons.business_center_outlined},
      {'id': 'cotizaciones', 'nombre': 'Cotizaciones', 'icono': Icons.request_quote_outlined},
      {'id': 'requerimientos', 'nombre': 'Requerimientos', 'icono': Icons.inventory_2_outlined},
      {'id': 'ordenes_pedido', 'nombre': 'Órdenes de Pedido', 'icono': Icons.list_alt_outlined},
      {'id': 'clientes', 'nombre': 'Directorio Clientes', 'icono': Icons.people_outline},
      {'id': 'programacion', 'nombre': 'Programación', 'icono': Icons.table_chart_outlined},
      {'id': 'control_planta', 'nombre': 'Control de Planta', 'icono': Icons.factory_outlined},
      {'id': 'bombas', 'nombre': 'Bombas', 'icono': Icons.fire_truck_outlined},
      {'id': 'despachos', 'nombre': 'Gestor Mixers', 'icono': Icons.local_shipping_outlined},
      {'id': 'mis_carguios', 'nombre': 'Mis Carguíos', 'icono': Icons.fire_truck_outlined},
      {'id': 'checklist', 'nombre': 'Checklists', 'icono': Icons.checklist_rtl_outlined},
      {'id': 'registro_carguio', 'nombre': 'Registro Carguío', 'icono': Icons.app_registration},
      {'id': 'historial_carguios', 'nombre': 'Historial Carguíos', 'icono': Icons.history},
      {'id': 'dosificacion', 'nombre': 'Dosificación', 'icono': Icons.history_edu},
      {'id': 'disenos_mezcla', 'nombre': 'Diseños de Mezcla', 'icono': Icons.science_outlined},
      {'id': 'granulometria', 'nombre': 'Granulometría', 'icono': Icons.grain},
      {'id': 'control_calidad_probetas', 'nombre': 'Control de Calidad', 'icono': Icons.analytics_outlined},
      {'id': 'formulario_probetas', 'nombre': 'Formulario Probetas', 'icono': Icons.assignment_outlined},
      {'id': 'certificados_calidad', 'nombre': 'Certificados', 'icono': Icons.verified_outlined},
      {'id': 'costos', 'nombre': 'Costos', 'icono': Icons.attach_money_outlined},
      {'id': 'tesoreria', 'nombre': 'Tesorería', 'icono': Icons.account_balance_outlined},
      {'id': 'logistica', 'nombre': 'Logística', 'icono': Icons.local_shipping_outlined},
      {'id': 'rrhh', 'nombre': 'Recursos Humanos', 'icono': Icons.badge_outlined},
      {'id': 'facturacion', 'nombre': 'Facturación', 'icono': Icons.receipt_long_outlined},
      {'id': 'liquidaciones', 'nombre': 'Liquidaciones', 'icono': Icons.account_balance_wallet_outlined},
      {'id': 'control_cochera', 'nombre': 'Control Cochera', 'icono': Icons.garage_outlined},
      {'id': 'control_combustible', 'nombre': 'Control Combustible', 'icono': Icons.local_gas_station_outlined},
      {'id': 'gps_flota', 'nombre': 'GPS Flota', 'icono': Icons.satellite_alt_outlined},
      {'id': 'guias', 'nombre': 'Guías', 'icono': Icons.description_outlined},
    ];

    List<String> getModulosBase(String r) {
      switch (r) {
        case 'rrhh':
          // RRHH aislado exclusivamente a Recursos Humanos (además de Mi Perfil y Comunicados)
          return ['rrhh'];
        case 'programacion':
          return ['gps_flota', 'guias', 'programacion', 'requerimientos', 'bombas', 'despachos', 'registro_carguio'];
        case 'calidad':
          return [
            'dosificacion',
            'disenos_mezcla',
            'registro_carguio',
            'historial_carguios',
            'granulometria',
            'control_calidad_probetas',
            'formulario_probetas',
            'certificados_calidad',
          ];
        case 'logistica':
          return ['logistica', 'liquidaciones'];
        case 'admin':
          return modulosDisponibles.map((m) => m['id'].toString()).toList();
        case 'ventas':
          return ['ventas', 'asesores', 'comercial', 'clientes', 'cotizaciones', 'requerimientos'];
        case 'asesor':
          return ['asesores', 'cotizaciones', 'requerimientos'];
        case 'jefe_operadores':
          return ['gps_flota', 'despachos', 'registro_carguio', 'bombas', 'programacion', 'guias'];
        case 'operador':
          return ['mis_carguios', 'checklist'];
        case 'produccion':
          return ['registro_carguio', 'historial_carguios'];
        default:
          return [];
      }
    }

    List<String> modulosSeleccionados = [];
    List<String> modulosDenegados = [];
    bool modulosCargados = !esEdicion;
    bool guardando = false;
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          if (!modulosCargados && esEdicion) {
            modulosCargados = true;
            _rrhh.obtenerPermisosPantallas().then((data) {
              final seleccion = <String>[];
              final denegados = <String>[];
              final targetId = usuario['id'].toString();
              for (final row in data) {
                final permitidos = List<String>.from(
                  (row['usuarios_permitidos'] as List?)?.map((e) => e.toString()) ?? [],
                );
                final dgs = List<String>.from(
                  (row['usuarios_denegados'] as List?)?.map((e) => e.toString()) ?? [],
                );
                if (permitidos.contains(targetId)) {
                  seleccion.add(row['pantalla_id'].toString());
                }
                if (dgs.contains(targetId)) {
                  denegados.add(row['pantalla_id'].toString());
                }
              }
              if (ctx.mounted) {
                setS(() {
                  modulosSeleccionados = seleccion;
                  modulosDenegados = denegados;
                });
              }
            });
          }

          final modulosBase = getModulosBase(rol);

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Container(
              width: 720,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.12),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFF002244), Color(0xFF004899)],
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            esEdicion ? Icons.edit_note : Icons.person_add_alt_1,
                            color: Colors.white,
                            size: 28,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  esEdicion ? 'Editar Acceso y Hojas Permitidas' : 'Crear Nuevo Acceso ERP',
                                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: Colors.white),
                                ),
                                Text(
                                  'Autorizado para ADMIN / RRHH · Se sincroniza automáticamente con Personal.',
                                  style: TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 12.5),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Form(
                          key: formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _input(nombreCtrl, 'Nombre Completo *', Icons.person_outline, requerido: true),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: _input(
                                      emailCtrl,
                                      esEdicion ? 'Correo del Usuario (Opcional)' : 'Correo Electrónico *',
                                      Icons.email_outlined,
                                      requerido: !esEdicion,
                                      kb: TextInputType.emailAddress,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              if (!esEdicion)
                                _input(
                                  passCtrl,
                                  'Contraseña Inicial (mín. 6 caracteres) *',
                                  Icons.lock_outline,
                                  requerido: true,
                                )
                              else
                                CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: usuario['requiere_cambio_password'] == true,
                                  title: const Text(
                                    'Solicitar cambio de contraseña en su próximo inicio de sesión',
                                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                  ),
                                  onChanged: (v) {
                                    setS(() => usuario['requiere_cambio_password'] = v == true);
                                  },
                                ),
                              const SizedBox(height: 16),
                              DropdownButtonFormField<String>(
                                value: rol,
                                decoration: InputDecoration(
                                  labelText: 'Rol Principal en el Sistema *',
                                  prefixIcon: const Icon(Icons.admin_panel_settings_outlined, color: Color(0xFF004899)),
                                  filled: true,
                                  fillColor: const Color(0xFFEFF6FF).withOpacity(0.5),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                                items: roles
                                    .map(
                                      (r) => DropdownMenuItem(
                                        value: r,
                                        child: Text(
                                          r.toUpperCase(),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF1E293B),
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  setS(() {
                                    rol = val!;
                                    modulosDenegados.clear();
                                  });
                                },
                              ),
                              const SizedBox(height: 26),
                              const Row(
                                children: [
                                  Icon(Icons.dashboard_customize_outlined, color: Color(0xFF004899)),
                                  SizedBox(width: 8),
                                  Text(
                                    'Permisos de Hojas (Módulos)',
                                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Las hojas con candado vienen incluidas con su rol (haz clic si deseas bloquear alguna). Las hojas en blanco pueden habilitarse como acceso extra.',
                                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: modulosDisponibles.map((m) {
                                  final String mId = m['id'].toString();
                                  final bool esBase = modulosBase.contains(mId);
                                  final bool denegado = modulosDenegados.contains(mId);
                                  final bool selExtra = modulosSeleccionados.contains(mId);
                                  final bool tieneAcceso = (esBase && !denegado) || (!esBase && selExtra);

                                  Color bgColor = Colors.white;
                                  Color borderColor = Colors.grey.shade300;
                                  Color iconColor = Colors.grey.shade500;
                                  Color textColor = Colors.grey.shade800;

                                  if (tieneAcceso) {
                                    if (esBase) {
                                      bgColor = const Color(0xFFEFF6FF);
                                      borderColor = const Color(0xFF93C5FD);
                                      iconColor = const Color(0xFF004899);
                                      textColor = const Color(0xFF0F172A);
                                    } else {
                                      bgColor = const Color(0xFF004899);
                                      borderColor = const Color(0xFF004899);
                                      iconColor = Colors.white;
                                      textColor = Colors.white;
                                    }
                                  } else if (esBase && denegado) {
                                    bgColor = Colors.red.shade50;
                                    borderColor = Colors.red.shade200;
                                    iconColor = Colors.red.shade400;
                                    textColor = Colors.red.shade700;
                                  }

                                  return GestureDetector(
                                    onTap: () {
                                      setS(() {
                                        if (esBase) {
                                          if (denegado) {
                                            modulosDenegados.remove(mId);
                                          } else {
                                            modulosDenegados.add(mId);
                                          }
                                        } else {
                                          if (selExtra) {
                                            modulosSeleccionados.remove(mId);
                                          } else {
                                            modulosSeleccionados.add(mId);
                                          }
                                        }
                                      });
                                    },
                                    child: Container(
                                      width: 208,
                                      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                                      decoration: BoxDecoration(
                                        color: bgColor,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(color: borderColor, width: 1.4),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(m['icono'] as IconData, color: iconColor, size: 19),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              m['nombre'].toString(),
                                              style: TextStyle(
                                                color: textColor,
                                                fontWeight: tieneAcceso ? FontWeight.bold : FontWeight.w500,
                                                fontSize: 12,
                                                decoration: esBase && denegado ? TextDecoration.lineThrough : null,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (esBase && !denegado)
                                            Icon(Icons.lock, color: iconColor, size: 14)
                                          else if (esBase && denegado)
                                            Icon(Icons.block, color: iconColor, size: 14)
                                          else if (!esBase && selExtra)
                                            const Icon(Icons.check_circle, color: Colors.white, size: 16),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        border: Border(top: BorderSide(color: Colors.grey.shade200)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancelar'),
                          ),
                          const SizedBox(width: 14),
                          FilledButton.icon(
                            onPressed: guardando
                                ? null
                                : () async {
                                    if (!formKey.currentState!.validate()) return;
                                    if (!esEdicion && passCtrl.text.trim().length < 6) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('La contraseña debe tener al menos 6 caracteres.'),
                                          backgroundColor: Colors.red,
                                        ),
                                      );
                                      return;
                                    }
                                    setS(() => guardando = true);
                                    try {
                                      String currentUserId;
                                      if (esEdicion) {
                                        currentUserId = usuario['id'].toString();
                                        await supabase.from('usuarios').update({
                                          'nombre': nombreCtrl.text.trim(),
                                          'rol': rol,
                                          'requiere_cambio_password':
                                              usuario['requiere_cambio_password'] == true,
                                        }).eq('id', currentUserId);
                                        if (emailCtrl.text.trim().isNotEmpty) {
                                          await _rrhh.registrarEmailUsuario(
                                            currentUserId,
                                            emailCtrl.text.trim(),
                                          );
                                        }
                                        await _rrhh.asegurarLegajoDesdeUsuario(
                                          userId: currentUserId,
                                          nombreCompleto: nombreCtrl.text.trim(),
                                          email: emailCtrl.text.trim(),
                                          rol: rol,
                                        );
                                      } else {
                                        currentUserId = await _rrhh.crearAccesoUsuario(
                                          nombre: nombreCtrl.text.trim(),
                                          email: emailCtrl.text.trim(),
                                          password: passCtrl.text.trim(),
                                          rol: rol,
                                        );
                                      }

                                      await _rrhh.guardarPermisosUsuario(
                                        userId: currentUserId,
                                        modulosIdsDisponibles: modulosDisponibles
                                            .map((m) => m['id'].toString())
                                            .toList(),
                                        modulosSeleccionados: modulosSeleccionados,
                                        modulosDenegados: modulosDenegados,
                                      );

                                      if (ctx.mounted) Navigator.pop(ctx);
                                      await _cargarUsuarios();
                                      await _cargarEmpleados();
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            esEdicion
                                                ? 'Acceso y permisos actualizados correctamente.'
                                                : 'Acceso y expediente creados exitosamente.',
                                          ),
                                          backgroundColor: const Color(0xFF059669),
                                        ),
                                      );
                                    } on AuthException catch (e) {
                                      setS(() => guardando = false);
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text('Error de autenticación: ${e.message}'),
                                          backgroundColor: Colors.red,
                                        ),
                                      );
                                    } catch (e) {
                                      setS(() => guardando = false);
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text('$e'),
                                          backgroundColor: Colors.red,
                                        ),
                                      );
                                    }
                                  },
                            icon: guardando
                                ? const SizedBox(
                                    width: 17,
                                    height: 17,
                                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                  )
                                : const Icon(Icons.save_outlined),
                            label: Text(esEdicion ? 'Guardar Cambios' : 'Crear Acceso'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF004899),
                              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
        },
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // HELPERS REUTILIZABLES
  // ══════════════════════════════════════════════════════════════

  Widget _input(
    TextEditingController ctrl,
    String label,
    IconData icon, {
    bool requerido = false,
    TextInputType kb = TextInputType.text,
  }) {
    return TextFormField(
      controller: ctrl,
      keyboardType: kb,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: const Color(0xFF004899), size: 18),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      ),
      validator: requerido
          ? (v) => (v == null || v.trim().isEmpty) ? 'Requerido' : null
          : null,
    );
  }

  Widget _emptyState(
    String msg,
    IconData icon, {
    String? accion,
    VoidCallback? onAccion,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF003366).withOpacity(0.06),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Icon(icon, size: 40, color: const Color(0xFF004899).withOpacity(0.6)),
            ),
            const SizedBox(height: 14),
            Text(
              msg,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF475569),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (accion != null && onAccion != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onAccion,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(accion),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF004899),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
