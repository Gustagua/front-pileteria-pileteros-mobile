-- Datos de prueba del carril de contrato (se aplican después de las migraciones de backend-supabase).
-- Sin credenciales: los usuarios son filas sueltas de auth.users; el test firma sus JWT con el secreto de la corrida.
--   piletero A (cuenta A, piscina 9001) · piletero B (cuenta B, piscina 9002) · admin
-- Los catálogos (tipos de medición, tareas, ítems) vienen de las migraciones.

INSERT INTO auth.users (id) VALUES
  ('00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-0000000000b2'),
  ('00000000-0000-0000-0000-0000000000c3');

INSERT INTO worker.profiles (id, nombre) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'Admin contrato'),
  ('00000000-0000-0000-0000-0000000000b2', 'Piletero A contrato'),
  ('00000000-0000-0000-0000-0000000000c3', 'Piletero B contrato');

INSERT INTO worker.user_roles (user_id, role_id)
  SELECT u.id::uuid, r.id
  FROM (VALUES
    ('00000000-0000-0000-0000-0000000000a1', 'admin'),
    ('00000000-0000-0000-0000-0000000000b2', 'piletero'),
    ('00000000-0000-0000-0000-0000000000c3', 'piletero')) AS u(id, rol)
  JOIN worker.roles r ON r.codigo = u.rol;

INSERT INTO clients.cuentas (id, nombre) VALUES
  ('10000000-0000-0000-0000-00000000000a', 'Cuenta A contrato'),
  ('10000000-0000-0000-0000-00000000000b', 'Cuenta B contrato');

INSERT INTO worker.user_cuentas (user_id, cuenta_id) VALUES
  ('00000000-0000-0000-0000-0000000000b2', '10000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000c3', '10000000-0000-0000-0000-00000000000b');

INSERT INTO pileteria.piscinas (id, cuenta_id, nombre) OVERRIDING SYSTEM VALUE VALUES
  (9001, '10000000-0000-0000-0000-00000000000a', 'Piscina A contrato'),
  (9002, '10000000-0000-0000-0000-00000000000b', 'Piscina B contrato');
