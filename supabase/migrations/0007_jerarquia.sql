-- 0007 (v0.3.21, S2): jerarquía categoria + tipo + subtipo en producto.
-- Aplicar en el SQL Editor de Supabase ANTES de sincronizar dos
-- dispositivos con jerarquía cargada (ambas columnas son TEXT NULL,
-- sin default, igual que la migración local v6).

ALTER TABLE producto ADD COLUMN tipo text;
ALTER TABLE producto ADD COLUMN subtipo text;
