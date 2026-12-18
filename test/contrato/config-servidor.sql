-- Configuración de servidor del carril de contrato (como supabase_admin: `postgres` no puede fijar parámetros app.*).
-- Host de imágenes permitido (el CDN de R2 en el servidor real: ver README de backend-supabase, «Imágenes de reportes»).
-- Cualquier otro host (p. ej. evil.contrato.test) lo rechaza submit_reporte. Aplica a las conexiones nuevas: PostgREST arranca después.
ALTER DATABASE postgres SET app.settings.imagenes_hosts_permitidos = 'cdn.contrato.test';

-- PostgREST entra como `authenticator`: se le pone la clave de la corrida (la pasa compose como variable psql `pw`).
ALTER ROLE authenticator WITH PASSWORD :'pw';

-- La imagen de Postgres trae auth.uid() con la forma vieja (solo `request.jwt.claim.sub`). PostgREST publica los claims
-- completos en `request.jwt.claims` (JSON); Supabase real lee los dos. Se iguala acá, igual que en producción.
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;
CREATE OR REPLACE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role')
  )::text
$$;
