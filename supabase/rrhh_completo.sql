-- ═══════════════════════════════════════════════════════════════════════════
-- supabase/rrhh_completo.sql
-- Script SQL opcional de respaldo para funciones RPC nativas en PostgreSQL
-- (La aplicación ya funciona al 100% aún sin ejecutar este script, pero
-- ejecutarlo habilita eliminación directa en auth.users y tabla nativa de permisos).
-- ═══════════════════════════════════════════════════════════════════════════

-- 1. Tabla nativa de permisos por pantalla
CREATE TABLE IF NOT EXISTS public.permisos_pantallas (
  pantalla_id text PRIMARY KEY,
  usuarios_permitidos jsonb DEFAULT '[]'::jsonb,
  usuarios_denegados jsonb DEFAULT '[]'::jsonb,
  oculto_global boolean DEFAULT false,
  updated_at timestamptz DEFAULT now()
);

-- 2. Función RPC segura para que ADMIN o RRHH puedan eliminar usuarios antiguos
CREATE OR REPLACE FUNCTION public.delete_user(target_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller_role text;
BEGIN
  SELECT rol INTO caller_role FROM public.usuarios WHERE id = auth.uid();
  IF caller_role IS NULL OR lower(caller_role) NOT IN ('admin', 'rrhh') THEN
    RAISE EXCEPTION 'Solo usuarios con rol ADMIN o RRHH pueden eliminar accesos.';
  END IF;

  DELETE FROM public.usuarios WHERE id = target_user_id;
  DELETE FROM auth.users WHERE id = target_user_id;
END;
$$;
