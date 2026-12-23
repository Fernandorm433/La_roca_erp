// ═══════════════════════════════════════════════════════════════════════════
// Archivo: lib/core/services/rrhh_service.dart
// Servicio centralizado de Recursos Humanos:
//   • Gestión segura de Accesos (creación, eliminación, revocación y permisos)
//   • Clave de autorización exclusiva para roles ADMIN y RRHH
//   • Legajo completo del empleado sincronizado con "Mi Perfil"
//   • Documentación laboral, Recibos/Boletas PDF, Planilla, Mensajes y MOF
// ═══════════════════════════════════════════════════════════════════════════

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class RrhhLegajo {
  final String empleadoId;
  final String? usuarioId;
  final String nombres;
  final String apellidos;
  final String dni;
  final String correo;
  final String telefono;
  final String area;
  final String cargo;
  final String ubicacion;
  final String estado; // Activo, Inactivo, Vacaciones, Suspendido
  final String fechaIngreso;
  final String fechaNacimiento;
  final String jornada; // Tiempo Completo, Medio Tiempo, Turno Rotativo
  final double sueldoBase;
  final String? fotoUrl; // URL o data:image/...;base64,...
  final String rol;
  final String mofObjetivo;
  final String mofResponsabilidades;
  final String mofNormasSeguridad;
  final String? mofPdfId;
  final String? mofPdfNombre;

  const RrhhLegajo({
    required this.empleadoId,
    this.usuarioId,
    required this.nombres,
    required this.apellidos,
    this.dni = '',
    this.correo = '',
    this.telefono = '',
    this.area = 'Administración',
    this.cargo = '',
    this.ubicacion = 'Planta Principal Arequipa',
    this.estado = 'Activo',
    this.fechaIngreso = '',
    this.fechaNacimiento = '',
    this.jornada = 'Tiempo Completo',
    this.sueldoBase = 0,
    this.fotoUrl,
    this.rol = 'empleados',
    this.mofObjetivo = '',
    this.mofResponsabilidades = '',
    this.mofNormasSeguridad = '',
    this.mofPdfId,
    this.mofPdfNombre,
  });

  String get nombreCompleto => '$nombres $apellidos'.trim();
  bool get activo => estado.toLowerCase() == 'activo';

  String get iniciales {
    final n = nombres.trim().isNotEmpty ? nombres.trim()[0] : '';
    final a = apellidos.trim().isNotEmpty ? apellidos.trim()[0] : '';
    final res = '$n$a'.toUpperCase();
    return res.isNotEmpty ? res : '?';
  }

  Map<String, dynamic> toMetaJson() => {
        'empleado_id': empleadoId,
        'usuario_id': usuarioId,
        'nombres': nombres,
        'apellidos': apellidos,
        'dni': dni,
        'correo': correo,
        'telefono': telefono,
        'area': area,
        'cargo': cargo,
        'ubicacion': ubicacion,
        'estado': estado,
        'fecha_ingreso': fechaIngreso,
        'fecha_nacimiento': fechaNacimiento,
        'jornada': jornada,
        'sueldo_base': sueldoBase,
        'rol': rol,
        'mof_objetivo': mofObjetivo,
        'mof_responsabilidades': mofResponsabilidades,
        'mof_normas_seguridad': mofNormasSeguridad,
        'mof_pdf_id': mofPdfId,
        'mof_pdf_nombre': mofPdfNombre,
      };

  factory RrhhLegajo.fromRowAndMeta(
    Map<String, dynamic> empRow,
    Map<String, dynamic>? meta, {
    String? fotoData,
  }) {
    final rawNombre = (empRow['nombre'] ?? '').toString().trim();
    final parts = rawNombre.isNotEmpty ? rawNombre.split(RegExp(r'\s+')) : <String>[];
    final fallbackNombres = parts.isNotEmpty ? parts.first : '';
    final fallbackApellidos = parts.length > 1 ? parts.sublist(1).join(' ') : '';

    final nombres = (meta?['nombres']?.toString().trim().isNotEmpty == true)
        ? meta!['nombres'].toString().trim()
        : (empRow['nombres']?.toString().trim().isNotEmpty == true
            ? empRow['nombres'].toString().trim()
            : fallbackNombres);

    final apellidos = (meta?['apellidos']?.toString().trim().isNotEmpty == true)
        ? meta!['apellidos'].toString().trim()
        : (empRow['apellidos']?.toString().trim().isNotEmpty == true
            ? empRow['apellidos'].toString().trim()
            : fallbackApellidos);

    final estadoRaw = meta?['estado']?.toString() ??
        empRow['estado']?.toString() ??
        (empRow['activo'] == false ? 'Inactivo' : 'Activo');

    return RrhhLegajo(
      empleadoId: empRow['id']?.toString() ?? meta?['empleado_id']?.toString() ?? '',
      usuarioId: meta?['usuario_id']?.toString(),
      nombres: nombres,
      apellidos: apellidos,
      dni: meta?['dni']?.toString().isNotEmpty == true
          ? meta!['dni'].toString()
          : (empRow['documento']?.toString() ?? empRow['dni']?.toString() ?? ''),
      correo: meta?['correo']?.toString().isNotEmpty == true
          ? meta!['correo'].toString()
          : (empRow['correo']?.toString() ?? empRow['email']?.toString() ?? ''),
      telefono: meta?['telefono']?.toString().isNotEmpty == true
          ? meta!['telefono'].toString()
          : (empRow['telefono']?.toString() ?? ''),
      area: meta?['area']?.toString().isNotEmpty == true
          ? meta!['area'].toString()
          : (empRow['area']?.toString() ?? 'Administración'),
      cargo: meta?['cargo']?.toString().isNotEmpty == true
          ? meta!['cargo'].toString()
          : (empRow['cargo']?.toString() ?? ''),
      ubicacion: meta?['ubicacion']?.toString().isNotEmpty == true
          ? meta!['ubicacion'].toString()
          : (empRow['ubicacion']?.toString() ?? 'Planta Principal Arequipa'),
      estado: estadoRaw.isEmpty ? 'Activo' : estadoRaw,
      fechaIngreso: meta?['fecha_ingreso']?.toString().isNotEmpty == true
          ? meta!['fecha_ingreso'].toString()
          : (empRow['fecha_ingreso']?.toString() ??
              (empRow['created_at']?.toString().split('T').first ?? '')),
      fechaNacimiento: meta?['fecha_nacimiento']?.toString() ??
          empRow['fecha_nacimiento']?.toString() ??
          '',
      jornada: meta?['jornada']?.toString().isNotEmpty == true
          ? meta!['jornada'].toString()
          : (empRow['turno']?.toString() ?? 'Tiempo Completo'),
      sueldoBase: double.tryParse(
            (meta?['sueldo_base'] ?? empRow['sueldo_base'] ?? '0').toString(),
          ) ??
          0,
      fotoUrl: (fotoData != null && fotoData.isNotEmpty)
          ? fotoData
          : (meta?['foto_url']?.toString() ?? empRow['foto_url']?.toString()),
      rol: meta?['rol']?.toString().isNotEmpty == true
          ? meta!['rol'].toString()
          : (empRow['rol']?.toString() ?? 'empleados'),
      mofObjetivo: meta?['mof_objetivo']?.toString() ?? '',
      mofResponsabilidades: meta?['mof_responsabilidades']?.toString() ?? '',
      mofNormasSeguridad: meta?['mof_normas_seguridad']?.toString() ?? '',
      mofPdfId: meta?['mof_pdf_id']?.toString(),
      mofPdfNombre: meta?['mof_pdf_nombre']?.toString(),
    );
  }
}

class RrhhService {
  static final RrhhService _instance = RrhhService._internal();
  factory RrhhService() => _instance;
  RrhhService._internal();

  static const String supabaseUrl = 'http://167.233.215.224:8000';
  static const String supabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyAgCiAgICAicm9sZSI6ICJhbm9uIiwKICAgICJpc3MiOiAic3VwYWJhc2UtZGVtbyIsCiAgICAiaWF0IjogMTY0MTc2OTIwMCwKICAgICJleHAiOiAxNzk5NTM1NjAwCn0.dc_X5iR_VP_qT0zsiyj_I_OZ2T9FtRU2BBNWN8Bu4GE';

  static const String metaPrefix = '__RRHH_META__:';
  static const String msgPersonalPrefix = '__MSG_PERSONAL__:';
  static const String defaultClaveAccesos = 'NOVA2026';

  final SupabaseClient _supabase = Supabase.instance.client;

  static bool esMetaRow(String? titulo) =>
      titulo != null && titulo.startsWith(metaPrefix);

  static bool esMensajePersonal(String? titulo) =>
      titulo != null && titulo.startsWith(msgPersonalPrefix);

  // ═══════════════════════════════════════════════════════════════════════
  // 1. SEGURIDAD, ROLES Y CLAVE DE AUTORIZACIÓN DE ACCESOS (ADMIN & RRHH)
  // ═══════════════════════════════════════════════════════════════════════

  Future<String> obtenerRolActual() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return '';
    try {
      final row = await _supabase
          .from('usuarios')
          .select('rol')
          .eq('id', uid)
          .maybeSingle();
      return (row?['rol'] ?? '').toString().toLowerCase().trim();
    } catch (_) {
      return '';
    }
  }

  Future<bool> usuarioActualPuedeGestionarAccesos() async {
    final rol = await obtenerRolActual();
    return rol == 'admin' || rol == 'rrhh';
  }

  Future<Map<String, dynamic>> _obtenerConfigSeguridad() async {
    try {
      final rows = await _supabase
          .from('capacitaciones')
          .select('id, descripcion')
          .eq('titulo', '${metaPrefix}CONFIG_ACCESOS')
          .order('created_at', ascending: false)
          .limit(1);
      if (rows.isNotEmpty) {
        final raw = rows.first['descripcion']?.toString() ?? '{}';
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded['_row_id'] = rows.first['id'];
        return decoded;
      }
    } catch (e) {
      debugPrint('Aviso leyendo config seguridad RRHH: $e');
    }
    return {
      'clave_accesos': defaultClaveAccesos,
      'usuarios_revocados': <String>[],
      'emails_usuarios': <String, String>{},
    };
  }

  Future<void> _guardarConfigSeguridad(Map<String, dynamic> cfg) async {
    final copy = Map<String, dynamic>.from(cfg)..remove('_row_id');
    final existingRows = await _supabase
        .from('capacitaciones')
        .select('id')
        .eq('titulo', '${metaPrefix}CONFIG_ACCESOS')
        .limit(1);

    if (existingRows.isNotEmpty) {
      await _supabase
          .from('capacitaciones')
          .update({'descripcion': jsonEncode(copy)})
          .eq('id', existingRows.first['id']);
    } else {
      await _supabase.from('capacitaciones').insert({
        'titulo': '${metaPrefix}CONFIG_ACCESOS',
        'descripcion': jsonEncode(copy),
      });
    }
  }

  /// Verifica que el usuario actual sea estrictamente 'admin' o 'rrhh'
  /// y valida la clave maestra de autorización de accesos.
  Future<bool> verificarClaveAccesos(String claveIngresada) async {
    if (!await usuarioActualPuedeGestionarAccesos()) return false;
    final clean = claveIngresada.trim();
    if (clean.isEmpty) return false;

    final cfg = await _obtenerConfigSeguridad();
    final claveGuardada =
        (cfg['clave_accesos']?.toString().trim().isNotEmpty == true)
            ? cfg['clave_accesos'].toString().trim()
            : defaultClaveAccesos;

    if (clean == claveGuardada) return true;

    // También acepta la contraseña personal de la sesión activa si es admin o rrhh
    final currentEmail = _supabase.auth.currentUser?.email;
    if (currentEmail != null && currentEmail.isNotEmpty) {
      final temp = SupabaseClient(
        supabaseUrl,
        supabaseAnonKey,
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
          autoRefreshToken: false,
        ),
      );
      try {
        final res = await temp.auth.signInWithPassword(
          email: currentEmail,
          password: clean,
        );
        if (res.user != null) return true;
      } catch (_) {
      } finally {
        temp.dispose();
      }
    }
    return false;
  }

  Future<void> cambiarClaveAccesos({
    required String claveActual,
    required String nuevaClave,
  }) async {
    if (!await usuarioActualPuedeGestionarAccesos()) {
      throw Exception('Solo los roles ADMIN y RRHH pueden cambiar esta clave.');
    }
    final ok = await verificarClaveAccesos(claveActual);
    if (!ok) {
      throw Exception('La clave actual ingresada es incorrecta.');
    }
    if (nuevaClave.trim().length < 4) {
      throw Exception('La nueva clave debe tener al menos 4 caracteres.');
    }
    final cfg = await _obtenerConfigSeguridad();
    cfg['clave_accesos'] = nuevaClave.trim();
    await _guardarConfigSeguridad(cfg);
  }

  Future<bool> esAccesoRevocado(String userId) async {
    try {
      final cfg = await _obtenerConfigSeguridad();
      final revocados = List<String>.from(
        (cfg['usuarios_revocados'] as List?)?.map((e) => e.toString()) ?? [],
      );
      return revocados.contains(userId);
    } catch (_) {
      return false;
    }
  }

  Future<void> registrarEmailUsuario(String userId, String email) async {
    if (email.trim().isEmpty) return;
    try {
      final cfg = await _obtenerConfigSeguridad();
      final emails = Map<String, dynamic>.from(cfg['emails_usuarios'] as Map? ?? {});
      emails[userId] = email.trim();
      final revocados = List<String>.from(
        (cfg['usuarios_revocados'] as List?)?.map((e) => e.toString()) ?? [],
      )..remove(userId);
      cfg['emails_usuarios'] = emails;
      cfg['usuarios_revocados'] = revocados;
      await _guardarConfigSeguridad(cfg);
    } catch (_) {}
  }

  Future<Map<String, String>> obtenerMapaEmailsUsuarios() async {
    try {
      final cfg = await _obtenerConfigSeguridad();
      final raw = cfg['emails_usuarios'] as Map? ?? {};
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return {};
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 2. PERMISOS DE PANTALLAS (TABLA NATIVA O FALLBACK SEGURO EN SUPABASE)
  // ═══════════════════════════════════════════════════════════════════════

  /// Retorna lista de filas con formato:
  /// `[{'pantalla_id': '...', 'usuarios_permitidos': [...], 'usuarios_denegados': [...]}]`
  Future<List<Map<String, dynamic>>> obtenerPermisosPantallas() async {
    // 1. Intentar tabla nativa permisos_pantallas si existe
    try {
      final native = await _supabase.from('permisos_pantallas').select();
      return List<Map<String, dynamic>>.from(native);
    } catch (_) {
      // 2. Fallback a registro estructurado en capacitaciones
      try {
        final rows = await _supabase
            .from('capacitaciones')
            .select('id, descripcion')
            .eq('titulo', '${metaPrefix}PERMISOS')
            .order('created_at', ascending: false)
            .limit(1);
        if (rows.isNotEmpty) {
          final decoded = jsonDecode(rows.first['descripcion']?.toString() ?? '[]');
          if (decoded is List) {
            return decoded
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
          }
        }
      } catch (e) {
        debugPrint('Aviso leyendo permisos fallback: $e');
      }
      return [];
    }
  }

  Future<void> guardarPermisosUsuario({
    required String userId,
    required List<String> modulosIdsDisponibles,
    required List<String> modulosSeleccionados,
    required List<String> modulosDenegados,
  }) async {
    final actuales = await obtenerPermisosPantallas();
    final Map<String, Map<String, List<String>>> mapa = {};

    for (final row in actuales) {
      final pId = row['pantalla_id']?.toString() ?? '';
      if (pId.isEmpty) continue;
      mapa[pId] = {
        'permitidos': List<String>.from(
          (row['usuarios_permitidos'] as List?)?.map((e) => e.toString()) ?? [],
        ),
        'denegados': List<String>.from(
          (row['usuarios_denegados'] as List?)?.map((e) => e.toString()) ?? [],
        ),
      };
    }

    for (final mId in modulosIdsDisponibles) {
      final entry = mapa.putIfAbsent(
        mId,
        () => {'permitidos': <String>[], 'denegados': <String>[]},
      );
      final permitidos = entry['permitidos']!;
      final denegados = entry['denegados']!;

      if (modulosSeleccionados.contains(mId)) {
        if (!permitidos.contains(userId)) permitidos.add(userId);
      } else {
        permitidos.remove(userId);
      }

      if (modulosDenegados.contains(mId)) {
        if (!denegados.contains(userId)) denegados.add(userId);
      } else {
        denegados.remove(userId);
      }
    }

    final nuevaLista = mapa.entries
        .where((e) =>
            e.value['permitidos']!.isNotEmpty || e.value['denegados']!.isNotEmpty)
        .map((e) => {
              'pantalla_id': e.key,
              'usuarios_permitidos': e.value['permitidos'],
              'usuarios_denegados': e.value['denegados'],
              'oculto_global': false,
            })
        .toList();

    // Intentar tabla nativa primero
    bool guardadoNativo = false;
    try {
      for (final row in nuevaLista) {
        await _supabase.from('permisos_pantallas').upsert(row);
      }
      // Limpiar filas que quedaron vacías en tabla nativa si existían
      for (final mId in modulosIdsDisponibles) {
        final tiene = nuevaLista.any((r) => r['pantalla_id'] == mId);
        if (!tiene && actuales.any((r) => r['pantalla_id'] == mId)) {
          await _supabase.from('permisos_pantallas').upsert({
            'pantalla_id': mId,
            'usuarios_permitidos': <String>[],
            'usuarios_denegados': <String>[],
            'oculto_global': false,
          });
        }
      }
      guardadoNativo = true;
    } catch (_) {
      guardadoNativo = false;
    }

    if (!guardadoNativo) {
      final existing = await _supabase
          .from('capacitaciones')
          .select('id')
          .eq('titulo', '${metaPrefix}PERMISOS')
          .limit(1);
      if (existing.isNotEmpty) {
        await _supabase
            .from('capacitaciones')
            .update({'descripcion': jsonEncode(nuevaLista)})
            .eq('id', existing.first['id']);
      } else {
        await _supabase.from('capacitaciones').insert({
          'titulo': '${metaPrefix}PERMISOS',
          'descripcion': jsonEncode(nuevaLista),
        });
      }
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 3. ELIMINACIÓN Y CREACIÓN DE ACCESOS DE USUARIOS
  // ═══════════════════════════════════════════════════════════════════════

  Future<void> eliminarAccesoUsuario(
    String targetUserId, {
    bool desactivarFichaEmpleado = true,
  }) async {
    if (!await usuarioActualPuedeGestionarAccesos()) {
      throw Exception('Solo ADMIN o RRHH pueden eliminar accesos.');
    }
    final myId = _supabase.auth.currentUser?.id;
    if (myId != null && myId == targetUserId) {
      throw Exception('No puedes eliminar tu propio usuario con sesión activa.');
    }

    // 1. Intentar RPC delete_user si algún día se instala en Postgres
    try {
      await _supabase.rpc('delete_user', params: {'target_user_id': targetUserId});
    } catch (_) {
      // Ignorar PGRST202 y proceder con eliminación directa + revocación
    }

    // 2. Eliminar registro en public.usuarios
    await _supabase.from('usuarios').delete().eq('id', targetUserId);

    // 3. Limpiar permisos extra del usuario
    try {
      final actuales = await obtenerPermisosPantallas();
      final ids = actuales
          .map((r) => r['pantalla_id']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      if (ids.isNotEmpty) {
        await guardarPermisosUsuario(
          userId: targetUserId,
          modulosIdsDisponibles: ids,
          modulosSeleccionados: const [],
          modulosDenegados: const [],
        );
      }
    } catch (_) {}

    // 4. Registrar en lista de revocados para bloquear sesiones residuales
    try {
      final cfg = await _obtenerConfigSeguridad();
      final revocados = List<String>.from(
        (cfg['usuarios_revocados'] as List?)?.map((e) => e.toString()) ?? [],
      );
      if (!revocados.contains(targetUserId)) revocados.add(targetUserId);
      cfg['usuarios_revocados'] = revocados;
      await _guardarConfigSeguridad(cfg);
    } catch (_) {}

    // 5. Desactivar o desvincular ficha de empleado si existe
    if (desactivarFichaEmpleado) {
      try {
        await _supabase
            .from('empleados')
            .update({'estado': 'Inactivo'})
            .eq('id', targetUserId);
      } catch (_) {}
    }
  }

  /// Crea un usuario en Supabase Auth sin cerrar la sesión actual, o recupera
  /// su ID si ya había sido registrado antes en Auth y fue eliminado de public.usuarios.
  Future<String> crearAccesoUsuario({
    required String nombre,
    required String email,
    required String password,
    required String rol,
  }) async {
    if (!await usuarioActualPuedeGestionarAccesos()) {
      throw Exception('Solo ADMIN o RRHH pueden crear accesos.');
    }

    final tempClient = SupabaseClient(
      supabaseUrl,
      supabaseAnonKey,
      authOptions: const AuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: false,
      ),
    );

    String userId = '';
    try {
      try {
        final AuthResponse res = await tempClient.auth.signUp(
          email: email.trim(),
          password: password.trim(),
          data: {'nombre': nombre.trim(), 'rol': rol},
        );
        if (res.user != null) {
          userId = res.user!.id;
        }
      } on AuthException catch (e) {
        final msg = e.message.toLowerCase();
        if (msg.contains('already registered') || msg.contains('already exists')) {
          // Intentar recuperar cuenta existente en Auth si coincide la contraseña
          try {
            final loginRes = await tempClient.auth.signInWithPassword(
              email: email.trim(),
              password: password.trim(),
            );
            if (loginRes.user != null) {
              userId = loginRes.user!.id;
            }
          } catch (_) {
            throw Exception(
              'Este correo ya estuvo registrado anteriormente en Auth. Usa la contraseña original de esa cuenta o registra un correo distinto.',
            );
          }
        } else {
          rethrow;
        }
      }
    } finally {
      tempClient.dispose();
    }

    if (userId.isEmpty) {
      throw Exception('No se pudo obtener el ID del nuevo usuario.');
    }

    await _supabase.from('usuarios').upsert({
      'id': userId,
      'nombre': nombre.trim(),
      'rol': rol,
      'requiere_cambio_password': false,
    });

    await registrarEmailUsuario(userId, email.trim());

    // Crear o vincular ficha base en empleados + legajo automáticamente
    await asegurarLegajoDesdeUsuario(
      userId: userId,
      nombreCompleto: nombre.trim(),
      email: email.trim(),
      rol: rol,
    );

    return userId;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 4. LEGAJOS DE EMPLEADOS (SINCRONIZADOS CON "MI PERFIL")
  // ═══════════════════════════════════════════════════════════════════════

  Future<List<RrhhLegajo>> listarLegajos() async {
    final empRows = await _supabase
        .from('empleados')
        .select()
        .order('nombre', ascending: true);

    Map<String, Map<String, dynamic>> metasPorId = {};
    Map<String, String> fotosPorId = {};
    try {
      final metaRows = await _supabase
          .from('capacitaciones')
          .select('titulo, descripcion, archivo_pdf_url')
          .like('titulo', '${metaPrefix}LEGAJO:%');
      for (final r in metaRows) {
        final t = r['titulo']?.toString() ?? '';
        final empId = t.replaceFirst('${metaPrefix}LEGAJO:', '');
        if (empId.isNotEmpty) {
          try {
            metasPorId[empId] =
                jsonDecode(r['descripcion']?.toString() ?? '{}') as Map<String, dynamic>;
          } catch (_) {}
          final f = r['archivo_pdf_url']?.toString();
          if (f != null && f.isNotEmpty) {
            fotosPorId[empId] = f;
          }
        }
      }
    } catch (e) {
      debugPrint('Aviso cargando metas de legajos: $e');
    }

    final lista = <RrhhLegajo>[];
    for (final row in (empRows as List)) {
      final m = Map<String, dynamic>.from(row as Map);
      final id = m['id']?.toString() ?? '';
      lista.add(
        RrhhLegajo.fromRowAndMeta(
          m,
          metasPorId[id],
          fotoData: fotosPorId[id],
        ),
      );
    }
    return lista;
  }

  /// Sincroniza todos los usuarios de `public.usuarios` que aún no tengan
  /// ficha en `empleados`, para que RRHH pueda completar su legajo de inmediato.
  Future<int> sincronizarUsuariosConEmpleados() async {
    final usuarios = await _supabase.from('usuarios').select();
    final empleados = await _supabase.from('empleados').select('id, correo, nombre');
    final emailsMap = await obtenerMapaEmailsUsuarios();

    final idsExistentes = (empleados as List)
        .map((e) => e['id']?.toString() ?? '')
        .toSet();

    int creados = 0;
    for (final u in (usuarios as List)) {
      final uid = u['id']?.toString() ?? '';
      if (uid.isEmpty || idsExistentes.contains(uid)) continue;
      final nombre = (u['nombre']?.toString().trim().isNotEmpty == true)
          ? u['nombre'].toString().trim()
          : 'Colaborador ${(u['rol'] ?? '').toString().toUpperCase()}';
      final rol = (u['rol'] ?? 'empleados').toString();
      await asegurarLegajoDesdeUsuario(
        userId: uid,
        nombreCompleto: nombre,
        email: emailsMap[uid] ?? '',
        rol: rol,
      );
      creados++;
    }
    return creados;
  }

  Future<void> asegurarLegajoDesdeUsuario({
    required String userId,
    required String nombreCompleto,
    required String email,
    required String rol,
  }) async {
    try {
      final existe = await _supabase
          .from('empleados')
          .select('id')
          .eq('id', userId)
          .maybeSingle();
      if (existe == null) {
        final partes = nombreCompleto.trim().split(RegExp(r'\s+'));
        final nombres = partes.isNotEmpty ? partes.first : nombreCompleto;
        final apellidos = partes.length > 1 ? partes.sublist(1).join(' ') : '';
        final areaSugerida = _areaPorRol(rol);
        final cargoSugerido = _cargoPorRol(rol);

        final legajo = RrhhLegajo(
          empleadoId: userId,
          usuarioId: userId,
          nombres: nombres,
          apellidos: apellidos,
          correo: email,
          area: areaSugerida,
          cargo: cargoSugerido,
          ubicacion: 'Planta Principal Arequipa',
          estado: 'Activo',
          fechaIngreso: DateTime.now().toIso8601String().split('T').first,
          jornada: 'Tiempo Completo',
          rol: rol,
        );
        await guardarLegajo(legajo, esNuevo: true, forzarId: userId);
      }
    } catch (e) {
      debugPrint('Aviso asegurando legajo desde usuario: $e');
    }
  }

  String _areaPorRol(String rol) {
    switch (rol.toLowerCase()) {
      case 'admin':
        return 'Administración';
      case 'rrhh':
        return 'Recursos Humanos';
      case 'ventas':
      case 'asesor':
        return 'Ventas';
      case 'calidad':
        return 'Calidad';
      case 'programacion':
      case 'logistica':
        return 'Logística';
      case 'operador':
      case 'jefe_operadores':
      case 'produccion':
        return 'Producción';
      default:
        return 'Administración';
    }
  }

  String _cargoPorRol(String rol) {
    switch (rol.toLowerCase()) {
      case 'admin':
        return 'Administrador General';
      case 'rrhh':
        return 'Especialista de RRHH';
      case 'ventas':
        return 'Jefatura de Ventas';
      case 'asesor':
        return 'Asesor Comercial';
      case 'calidad':
        return 'Control de Calidad';
      case 'programacion':
        return 'Programación y Despacho';
      case 'logistica':
        return 'Gestión Logística';
      case 'jefe_operadores':
        return 'Jefe de Operadores';
      case 'operador':
        return 'Operador de Mixer';
      case 'produccion':
        return 'Operador de Planta';
      default:
        return 'Colaborador';
    }
  }

  Future<String> guardarLegajo(
    RrhhLegajo legajo, {
    bool esNuevo = false,
    String? forzarId,
  }) async {
    final basePayload = <String, dynamic>{
      'nombre': legajo.nombreCompleto,
      'documento': legajo.dni.trim().isEmpty ? null : legajo.dni.trim(),
      'cargo': legajo.cargo.trim().isEmpty ? null : legajo.cargo.trim(),
      'telefono': legajo.telefono.trim().isEmpty ? null : legajo.telefono.trim(),
      'correo': legajo.correo.trim().isEmpty ? null : legajo.correo.trim(),
      'estado': legajo.estado,
    };

    String empId = forzarId ?? legajo.empleadoId;

    if (esNuevo || empId.isEmpty) {
      if (empId.isNotEmpty) {
        basePayload['id'] = empId;
      }
      final inserted = await _supabase
          .from('empleados')
          .upsert(basePayload)
          .select('id')
          .single();
      empId = inserted['id'].toString();
    } else {
      final updated = await _supabase
          .from('empleados')
          .update(basePayload)
          .eq('id', empId)
          .select('id');
      if ((updated as List).isEmpty) {
        basePayload['id'] = empId;
        await _supabase.from('empleados').insert(basePayload);
      }
    }

    final finalLegajo = RrhhLegajo(
      empleadoId: empId,
      usuarioId: legajo.usuarioId ?? (forzarId ?? (legajo.usuarioId)),
      nombres: legajo.nombres,
      apellidos: legajo.apellidos,
      dni: legajo.dni,
      correo: legajo.correo,
      telefono: legajo.telefono,
      area: legajo.area,
      cargo: legajo.cargo,
      ubicacion: legajo.ubicacion,
      estado: legajo.estado,
      fechaIngreso: legajo.fechaIngreso,
      fechaNacimiento: legajo.fechaNacimiento,
      jornada: legajo.jornada,
      sueldoBase: legajo.sueldoBase,
      fotoUrl: legajo.fotoUrl,
      rol: legajo.rol,
      mofObjetivo: legajo.mofObjetivo,
      mofResponsabilidades: legajo.mofResponsabilidades,
      mofNormasSeguridad: legajo.mofNormasSeguridad,
      mofPdfId: legajo.mofPdfId,
      mofPdfNombre: legajo.mofPdfNombre,
    );

    final metaTitulo = '${metaPrefix}LEGAJO:$empId';
    final existingMeta = await _supabase
        .from('capacitaciones')
        .select('id')
        .eq('titulo', metaTitulo)
        .limit(1);

    final metaRow = <String, dynamic>{
      'titulo': metaTitulo,
      'descripcion': jsonEncode(finalLegajo.toMetaJson()),
      'archivo_pdf_url': finalLegajo.fotoUrl,
    };

    if (existingMeta.isNotEmpty) {
      await _supabase
          .from('capacitaciones')
          .update(metaRow)
          .eq('id', existingMeta.first['id']);
    } else {
      await _supabase.from('capacitaciones').insert(metaRow);
    }

    // Si tiene usuario vinculado, sincronizar su nombre también en usuarios
    final linkedUid = finalLegajo.usuarioId;
    if (linkedUid != null && linkedUid.isNotEmpty) {
      try {
        await _supabase
            .from('usuarios')
            .update({'nombre': finalLegajo.nombreCompleto})
            .eq('id', linkedUid);
        if (finalLegajo.correo.isNotEmpty) {
          await registrarEmailUsuario(linkedUid, finalLegajo.correo);
        }
      } catch (_) {}
    }

    return empId;
  }

  /// Obtiene el legajo completo buscando por `authUid`, `empleadoId` o `email`.
  Future<RrhhLegajo?> obtenerLegajoParaPerfil({
    required String uid,
    String? email,
  }) async {
    try {
      final todos = await listarLegajos();
      // 1. Coincidencia directa por empleadoId o usuarioId vinculado
      for (final l in todos) {
        if (uid.isNotEmpty && (l.empleadoId == uid || l.usuarioId == uid)) {
          return l;
        }
      }
      // 2. Coincidencia por correo
      if (email != null && email.trim().isNotEmpty) {
        final target = email.trim().toLowerCase();
        for (final l in todos) {
          if (l.correo.trim().toLowerCase() == target) {
            return l;
          }
        }
      }
    } catch (e) {
      debugPrint('Aviso obteniendo legajo para perfil: $e');
    }
    return null;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 5. DOCUMENTACIÓN DEL EMPLEADO (CONTRATOS, DNI, SCTR, CERTIFICADOS, MOF)
  // ═══════════════════════════════════════════════════════════════════════

  Future<List<Map<String, dynamic>>> listarDocumentosEmpleado(
    String empleadoId, {
    String? altUid,
  }) async {
    final ids = {empleadoId, if (altUid != null && altUid.isNotEmpty) altUid};
    final result = <Map<String, dynamic>>[];

    for (final id in ids) {
      try {
        final rows = await _supabase
            .from('capacitaciones')
            .select('id, titulo, descripcion, fecha_publicacion, created_at')
            .eq('titulo', '${metaPrefix}DOC:$id')
            .order('created_at', ascending: false);
        for (final r in rows) {
          Map<String, dynamic> meta = {};
          try {
            meta = jsonDecode(r['descripcion']?.toString() ?? '{}') as Map<String, dynamic>;
          } catch (_) {}
          result.add({
            'id': r['id'].toString(),
            'nombre': meta['nombre']?.toString() ?? 'Documento',
            'categoria': meta['categoria']?.toString() ?? 'General',
            'notas': meta['notas']?.toString() ?? '',
            'archivo_nombre': meta['archivo_nombre']?.toString() ?? 'documento.pdf',
            'mime_type': meta['mime_type']?.toString() ?? 'application/pdf',
            'fecha': meta['fecha']?.toString() ?? r['fecha_publicacion']?.toString() ?? '',
          });
        }
      } catch (e) {
        debugPrint('Aviso listando documentos de $id: $e');
      }
    }
    return result;
  }

  Future<String> subirDocumentoEmpleado({
    required String empleadoId,
    required String nombre,
    required String categoria,
    required String archivoNombre,
    required Uint8List bytes,
    String notas = '',
    bool esMof = false,
  }) async {
    final ext = archivoNombre.split('.').last.toLowerCase();
    final mime = switch (ext) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      _ => 'application/pdf',
    };
    final dataUri = 'data:$mime;base64,${base64Encode(bytes)}';
    final hoy = DateTime.now().toIso8601String().split('T').first;

    final meta = {
      'empleado_id': empleadoId,
      'nombre': nombre.trim(),
      'categoria': categoria,
      'archivo_nombre': archivoNombre,
      'mime_type': mime,
      'notas': notas.trim(),
      'es_mof': esMof,
      'fecha': hoy,
    };

    final inserted = await _supabase
        .from('capacitaciones')
        .insert({
          'titulo': esMof ? '${metaPrefix}MOF_PDF:$empleadoId' : '${metaPrefix}DOC:$empleadoId',
          'descripcion': jsonEncode(meta),
          'fecha_publicacion': hoy,
          'archivo_pdf_url': dataUri,
        })
        .select('id')
        .single();

    return inserted['id'].toString();
  }

  Future<void> eliminarRegistroMeta(String rowId) async {
    await _supabase.from('capacitaciones').delete().eq('id', rowId);
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 6. RECIBOS / BOLETAS DE PAGO Y PLANILLA MENSUAL
  // ═══════════════════════════════════════════════════════════════════════

  Future<List<Map<String, dynamic>>> listarBoletasEmpleado(
    String empleadoId, {
    String? altUid,
  }) async {
    final ids = {empleadoId, if (altUid != null && altUid.isNotEmpty) altUid};
    final lista = <Map<String, dynamic>>[];

    // 1. Buscar recibos/boletas guardados en meta-registros de Supabase
    for (final id in ids) {
      try {
        final rows = await _supabase
            .from('capacitaciones')
            .select('id, titulo, descripcion, fecha_publicacion, created_at')
            .like('titulo', '${metaPrefix}BOLETA:$id:%')
            .order('created_at', ascending: false);
        for (final r in rows) {
          Map<String, dynamic> meta = {};
          try {
            meta = jsonDecode(r['descripcion']?.toString() ?? '{}') as Map<String, dynamic>;
          } catch (_) {}
          lista.add({
            'id': r['id'].toString(),
            'origen': 'db',
            'periodo': meta['periodo']?.toString() ?? '',
            'concepto': meta['concepto']?.toString() ?? 'Boleta de Pago',
            'archivo_nombre': meta['archivo_nombre']?.toString() ?? 'boleta.pdf',
            'sueldo_bruto': (meta['sueldo_bruto'] as num?)?.toDouble() ?? 0.0,
            'descuentos': (meta['descuentos'] as num?)?.toDouble() ?? 0.0,
            'total_neto': (meta['total_neto'] as num?)?.toDouble() ?? 0.0,
            'fecha': r['fecha_publicacion']?.toString() ?? '',
          });
        }
      } catch (_) {}
    }

    // 2. Compatibilidad con bucket 'boletas' si existiera
    try {
      final objects = await _supabase.storage.from('boletas').list();
      for (final obj in objects) {
        if (ids.any((id) => id.isNotEmpty && obj.name.contains(id)) &&
            obj.name.endsWith('.pdf')) {
          final regex = RegExp(r'(\d{4}-\d{2})');
          final match = regex.firstMatch(obj.name);
          final periodo = match?.group(0) ?? obj.name;
          if (!lista.any((b) => b['periodo'] == periodo && b['origen'] == 'db')) {
            lista.add({
              'id': obj.name,
              'origen': 'bucket',
              'periodo': periodo,
              'concepto': 'Boleta de Pago',
              'archivo_nombre': obj.name,
              'sueldo_bruto': 0.0,
              'descuentos': 0.0,
              'total_neto': 0.0,
              'fecha': periodo,
            });
          }
        }
      }
    } catch (_) {}

    lista.sort((a, b) => (b['periodo'] ?? '').toString().compareTo((a['periodo'] ?? '').toString()));
    return lista;
  }

  Future<void> subirBoletaYPlanilla({
    required RrhhLegajo empleado,
    required String periodo, // YYYY-MM
    required String concepto, // Boleta de Pago, Recibo, Gratificación, CTS...
    required String archivoNombre,
    required Uint8List pdfBytes,
    double? sueldoBruto,
    double? descuentos,
    double? totalNeto,
  }) async {
    final dataUri = 'data:application/pdf;base64,${base64Encode(pdfBytes)}';
    final bruto = sueldoBruto ?? empleado.sueldoBase;
    final desc = descuentos ?? 0.0;
    final neto = totalNeto ?? (bruto - desc);
    final hoy = DateTime.now().toIso8601String().split('T').first;

    final meta = {
      'empleado_id': empleado.empleadoId,
      'empleado_nombre': empleado.nombreCompleto,
      'empleado_cargo': empleado.cargo,
      'periodo': periodo,
      'concepto': concepto,
      'archivo_nombre': archivoNombre,
      'sueldo_bruto': bruto,
      'descuentos': desc,
      'total_neto': neto,
    };

    final tituloKey = '${metaPrefix}BOLETA:${empleado.empleadoId}:$periodo:$concepto';
    final existing = await _supabase
        .from('capacitaciones')
        .select('id')
        .eq('titulo', tituloKey)
        .limit(1);

    if (existing.isNotEmpty) {
      await _supabase.from('capacitaciones').update({
        'descripcion': jsonEncode(meta),
        'fecha_publicacion': hoy,
        'archivo_pdf_url': dataUri,
      }).eq('id', existing.first['id']);
    } else {
      await _supabase.from('capacitaciones').insert({
        'titulo': tituloKey,
        'descripcion': jsonEncode(meta),
        'fecha_publicacion': hoy,
        'archivo_pdf_url': dataUri,
      });
    }

    // Intentar también subir al bucket 'boletas' si existiera
    try {
      await _supabase.storage.from('boletas').uploadBinary(
            'boleta_${empleado.empleadoId}_$periodo.pdf',
            pdfBytes,
            fileOptions: const FileOptions(
              contentType: 'application/pdf',
              upsert: true,
            ),
          );
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> listarPlanillaPorPeriodo(String periodo) async {
    // 1. Intentar tabla nativa planilla_mensual si existe
    final resultado = <Map<String, dynamic>>[];
    try {
      final native = await _supabase
          .from('planilla_mensual')
          .select()
          .like('periodo', '$periodo%')
          .order('id');
      resultado.addAll(List<Map<String, dynamic>>.from(native));
    } catch (_) {}

    // 2. Sumar recibos/boletas registrados en ese periodo YYYY-MM
    try {
      final rows = await _supabase
          .from('capacitaciones')
          .select('id, titulo, descripcion, fecha_publicacion')
          .like('titulo', '${metaPrefix}BOLETA:%:$periodo%');
      for (final r in rows) {
        try {
          final meta = jsonDecode(r['descripcion']?.toString() ?? '{}') as Map<String, dynamic>;
          resultado.add({
            'id': r['id'],
            'empleado_id': meta['empleado_id'],
            'periodo': meta['periodo'] ?? periodo,
            'concepto': meta['concepto'] ?? 'Boleta de Pago',
            'sueldo_bruto': (meta['sueldo_bruto'] as num?)?.toDouble() ?? 0.0,
            'total_descuentos': (meta['descuentos'] as num?)?.toDouble() ?? 0.0,
            'total_neto': (meta['total_neto'] as num?)?.toDouble() ?? 0.0,
            'empleados': {
              'nombres': meta['empleado_nombre'] ?? 'Colaborador',
              'apellidos': '',
              'cargo': meta['empleado_cargo'] ?? '',
            },
          });
        } catch (_) {}
      }
    } catch (_) {}

    return resultado;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 7. MENSAJES PERSONALIZADOS POR EMPLEADO (CONECTADOS A PERFIL Y AVISOS)
  // ═══════════════════════════════════════════════════════════════════════

  static String construirTituloMensajePersonal({
    required String empleadoId,
    required String empleadoNombre,
    required String tituloVisible,
  }) {
    final safeName = empleadoNombre.replaceAll('|', ' ');
    return '$msgPersonalPrefix$empleadoId|$safeName|$tituloVisible';
  }

  static Map<String, String>? parsearMensajePersonal(Map<String, dynamic> row) {
    final rawTitulo = row['titulo']?.toString() ?? '';
    if (!rawTitulo.startsWith(msgPersonalPrefix)) return null;
    final rest = rawTitulo.substring(msgPersonalPrefix.length);
    final parts = rest.split('|');
    if (parts.length < 3) return null;
    return {
      'id': row['id']?.toString() ?? '',
      'empleado_id': parts[0],
      'empleado_nombre': parts[1],
      'titulo': parts.sublist(2).join('|'),
      'mensaje': row['mensaje']?.toString() ?? '',
      'importancia': row['importancia']?.toString() ?? 'media',
      'fecha': row['fecha']?.toString() ?? '',
    };
  }

  Future<void> enviarMensajePersonalizado({
    required String empleadoId,
    required String empleadoNombre,
    required String titulo,
    required String mensaje,
    String importancia = 'alta',
  }) async {
    final hoy = DateTime.now().toIso8601String().split('T').first;
    await _supabase.from('comunicados').insert({
      'titulo': construirTituloMensajePersonal(
        empleadoId: empleadoId,
        empleadoNombre: empleadoNombre,
        tituloVisible: titulo.trim(),
      ),
      'mensaje': mensaje.trim(),
      'importancia': importancia,
      'fecha': hoy,
    });
  }

  Future<List<Map<String, String>>> listarMensajesPersonalizadosEmpleado(
    String empleadoId, {
    String? altUid,
  }) async {
    final ids = {empleadoId, if (altUid != null && altUid.isNotEmpty) altUid};
    final lista = <Map<String, String>>[];
    try {
      final rows = await _supabase
          .from('comunicados')
          .select()
          .like('titulo', '$msgPersonalPrefix%')
          .order('creado_en', ascending: false);
      for (final r in (rows as List)) {
        final parsed = parsearMensajePersonal(Map<String, dynamic>.from(r as Map));
        if (parsed != null && ids.contains(parsed['empleado_id'])) {
          lista.add(parsed);
        }
      }
    } catch (e) {
      debugPrint('Aviso listando mensajes personalizados: $e');
    }
    return lista;
  }

  Future<void> eliminarComunicado(String id) async {
    await _supabase.from('comunicados').delete().eq('id', id);
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 8. VISOR Y DESCARGA UNIVERSAL DE ARCHIVOS PDF / IMÁGENES
  // ═══════════════════════════════════════════════════════════════════════

  Future<void> abrirArchivoMeta(
    BuildContext context, {
    required String rowId,
    required String nombreArchivo,
    String? bucketFallback,
  }) async {
    if (bucketFallback != null) {
      final url = _supabase.storage.from(bucketFallback).getPublicUrl(rowId);
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }

    final row = await _supabase
        .from('capacitaciones')
        .select('archivo_pdf_url')
        .eq('id', rowId)
        .maybeSingle();

    final raw = row?['archivo_pdf_url']?.toString() ?? '';
    if (raw.isEmpty) {
      throw Exception('El documento no contiene archivo adjunto.');
    }

    if (!context.mounted) return;
    await abrirUrlODataUri(
      context,
      urlOrDataUri: raw,
      nombreArchivo: nombreArchivo,
    );
  }

  Future<void> abrirUrlODataUri(
    BuildContext context, {
    required String urlOrDataUri,
    required String nombreArchivo,
    String bucketIfRelative = 'capacitaciones',
  }) async {
    if (urlOrDataUri.startsWith('data:')) {
      final commaIdx = urlOrDataUri.indexOf(',');
      if (commaIdx == -1) throw Exception('Formato de archivo inválido.');
      final header = urlOrDataUri.substring(0, commaIdx);
      final b64 = urlOrDataUri.substring(commaIdx + 1);
      final bytes = base64Decode(b64);

      if (header.contains('image/')) {
        if (!context.mounted) return;
        await showDialog(
          context: context,
          builder: (ctx) => Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                    child: Row(
                      children: [
                        const Icon(Icons.image_outlined, color: Color(0xFF004899)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            nombreArchivo,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: InteractiveViewer(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Image.memory(bytes, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        return;
      }

      // Visor / Descarga nativa de PDF (compatible con Web, iOS, Android y Windows)
      if (!context.mounted) return;
      final cleanName = nombreArchivo.toLowerCase().endsWith('.pdf')
          ? nombreArchivo
          : '$nombreArchivo.pdf';
      await showDialog(
        context: context,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820, maxHeight: 760),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Scaffold(
                appBar: AppBar(
                  backgroundColor: const Color(0xFF002244),
                  foregroundColor: Colors.white,
                  title: Text(
                    cleanName,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  actions: [
                    TextButton.icon(
                      onPressed: () => Printing.sharePdf(
                        bytes: bytes,
                        filename: cleanName,
                      ),
                      icon: const Icon(Icons.download_rounded, color: Colors.white, size: 18),
                      label: const Text(
                        'Descargar / Compartir',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
                body: PdfPreview(
                  build: (_) async => bytes,
                  pdfFileName: cleanName,
                  canChangeOrientation: false,
                  canChangePageFormat: false,
                  canDebug: false,
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }

    String finalUrl = urlOrDataUri;
    if (!finalUrl.startsWith('http')) {
      finalUrl = _supabase.storage.from(bucketIfRelative).getPublicUrl(urlOrDataUri);
    }
    final uri = Uri.parse(finalUrl);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      throw Exception('No se pudo abrir el enlace: $finalUrl');
    }
  }
}
