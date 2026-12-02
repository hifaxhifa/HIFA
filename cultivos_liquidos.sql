-- Batch Tracker - cultivos_liquidos.sql
-- Inventario y trazabilidad de CULTIVOS LÍQUIDOS (LC).
--
-- Requiere schema.sql (usa mn_strains y mn_batches). Ejecútelo DESPUÉS de
-- schema.sql en el SQL Editor de Supabase. Se puede volver a ejecutar sin
-- errores ni duplicados (todo va con IF NOT EXISTS / OR REPLACE).
--
-- Flujo físico que modela:
--   origen (placa de agar, jeringa LC, esporas, tejido, comprado)
--     -> FRASCO BIORREACTOR  (mn_lc_batches)    incubando -> listo
--     -> paso a JERINGAS     (mn_lc_syringes)   se guardan en refrigeradora
--     -> USO de cada jeringa (mn_lc_uses)       inocula spawn / bloques / otro LC
--   + CONTROLES en cualquier punto (mn_lc_checks): visual, prueba en agar...
--
-- Códigos (los asigna la base de datos, nunca cambian):
--   Frasco   LC-AADDD-LL      p.ej. LC-26336-01  (2.º dígito año + día juliano
--                                                 de producción + n.º del día)
--   Jeringa  LC-AADDD-LL-JJ   p.ej. LC-26336-01-04 (jeringa 4 de ese frasco)

-- ================= TABLAS =================

-- Un frasco biorreactor = un lote de cultivo líquido.
create table if not exists mn_lc_batches (
  id uuid primary key default gen_random_uuid(),
  lc_code text unique,                       -- LC-AADDD-LL (automático) o el código que ya usaba (CL691)
  lc_type text,                              -- "Tipo" tal como se anotaba (TT, GL, HE...)
  lc_seq integer,                            -- n.º del día (automático)
  strain_code text references mn_strains(code) on update cascade,  -- ID Cepa
  generation integer,                        -- 1 = desde agar/esporas; +1 por cada paso LC->LC

  -- origen
  origin_type text not null default 'agar'
    check (origin_type in ('agar','lc_syringe','spores','tissue','purchased','other')),
  source_syringe_id uuid,                    -- si viene de una jeringa LC propia (FK abajo)
  source_ref text,                           -- código de placa, lote del proveedor, etc.

  -- medio y recipiente
  medium text,                               -- receta, p.ej. 'Miel 4 %', 'LME 2 % + 0,1 % levadura'
  medium_batch text,                         -- lote / fecha de preparación del medio
  volume_ml numeric,                         -- volumen de medio en el frasco
  vessel text,                               -- identificación del frasco biorreactor

  -- esterilización
  sterilization_method text,                 -- autoclave, olla a presión...
  sterilization_date date,
  sterilization_min integer,
  sterilization_psi numeric,

  -- producción e incubación
  prod_date date not null default current_date,   -- fecha de producción / inoculación
  inoculated_by text,
  incubation_place text,
  incubation_temp_c numeric,
  agitation text,                            -- p.ej. 'agitador magnético 200 rpm', 'manual 2x día'

  -- paso a jeringas
  transfer_date date,                        -- fecha en que se fraccionó a jeringas
  transferred_by text,

  -- estado
  state text not null default 'incubating'
    check (state in ('incubating','ready','transferred','contaminated','discarded')),
  state_date date not null default current_date,
  contamination_type text,                   -- bacteria, Trichoderma, levadura...
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Una jeringa llenada desde un frasco y guardada en refrigeración.
create table if not exists mn_lc_syringes (
  id uuid primary key default gen_random_uuid(),
  lc_batch_id uuid not null references mn_lc_batches(id) on delete cascade,
  syringe_no integer,                        -- automático, nunca se reutiliza
  syringe_code text unique,                  -- LC-AADDD-LL-JJ (automático)
  volume_ml numeric not null default 10,     -- volumen con que se llenó
  fill_date date not null default current_date,
  filled_by text,
  fridge text,                               -- refrigeradora
  fridge_position text,                      -- estante / caja / posición
  expiry_date date,                          -- por defecto fill_date + mn_strains.lc_shelf_days (o 90 días)
  state text not null default 'stored'
    check (state in ('stored','in_use','empty','quarantine','contaminated','expired','discarded')),
  state_date date not null default current_date,
  notes text,
  created_at timestamptz not null default now(),
  unique (lc_batch_id, syringe_no)
);

alter table mn_lc_batches drop constraint if exists mn_lc_batches_source_syringe_fk;
alter table mn_lc_batches add constraint mn_lc_batches_source_syringe_fk
  foreign key (source_syringe_id) references mn_lc_syringes(id) on delete set null;

-- Cada vez que se usa una jeringa (una jeringa puede inocular varios lotes).
create table if not exists mn_lc_uses (
  id uuid primary key default gen_random_uuid(),
  syringe_id uuid not null references mn_lc_syringes(id) on delete cascade,
  use_date date not null default current_date,
  ml_used numeric not null check (ml_used > 0),
  target_batch_id uuid references mn_batches(id) on delete set null,      -- spawn o bloques
  target_lc_batch_id uuid references mn_lc_batches(id) on delete set null, -- otro frasco LC
  target_ref text,                           -- otro destino (venta, placa de agar...)
  units_inoculated integer,                  -- n.º de bolsas/frascos inoculados
  used_by text,
  notes text,
  created_at timestamptz not null default now()
);

-- Controles de calidad / observaciones del frasco o de una jeringa.
create table if not exists mn_lc_checks (
  id uuid primary key default gen_random_uuid(),
  lc_batch_id uuid references mn_lc_batches(id) on delete cascade,
  syringe_id uuid references mn_lc_syringes(id) on delete cascade,
  check_date date not null default current_date,
  check_type text not null default 'visual'
    check (check_type in ('visual','agar_test','microscopy','smell','other')),
  result text not null default 'ok'
    check (result in ('ok','suspect','contaminated')),
  checked_by text,
  notes text,
  created_at timestamptz not null default now(),
  check (lc_batch_id is not null or syringe_id is not null)
);

alter table mn_lc_batches add column if not exists lc_type text;

-- días que una jeringa de esta cepa puede estar refrigerada (vencimiento)
alter table mn_strains add column if not exists lc_shelf_days integer;

create index if not exists idx_mn_lc_batches_strain on mn_lc_batches(strain_code);
create index if not exists idx_mn_lc_batches_source_syringe on mn_lc_batches(source_syringe_id);
create index if not exists idx_mn_lc_syringes_batch on mn_lc_syringes(lc_batch_id);
create index if not exists idx_mn_lc_uses_syringe on mn_lc_uses(syringe_id);
create index if not exists idx_mn_lc_uses_target on mn_lc_uses(target_batch_id);
create index if not exists idx_mn_lc_uses_target_lc on mn_lc_uses(target_lc_batch_id);
create index if not exists idx_mn_lc_checks_batch on mn_lc_checks(lc_batch_id);
create index if not exists idx_mn_lc_checks_syringe on mn_lc_checks(syringe_id);

-- ================= SEGURIDAD (igual que el resto de la app) =================
do $$
declare
  t text;
begin
  foreach t in array array['mn_lc_batches','mn_lc_syringes','mn_lc_uses','mn_lc_checks']
  loop
    execute format('alter table %I enable row level security', t);
    execute format('drop policy if exists "authenticated_full_access" on %I', t);
    execute format(
      'create policy "authenticated_full_access" on %I for all to authenticated using (true) with check (true)',
      t
    );
  end loop;
end $$;

-- ================= REGLAS AUTOMÁTICAS =================

-- Frasco nuevo: código LC-AADDD-LL; si viene de una jeringa propia, hereda
-- la cepa y sube una generación. El código no cambia después.
create or replace function mn_lc_batch_before_write() returns trigger
language plpgsql as $$
declare
  src record;
begin
  if tg_op = 'INSERT' then
    -- si se da un código (p.ej. los CL### anteriores), se respeta tal cual
    if new.lc_code is null then
      perform pg_advisory_xact_lock(hashtext('mn_lc_batches_code'));
      new.lc_seq := coalesce((select max(lc_seq) from mn_lc_batches where prod_date = new.prod_date), 0) + 1;
      if new.lc_seq > 99 then
        raise exception 'Ya hay 99 frascos producidos el % (máximo por día)', new.prod_date;
      end if;
      new.lc_code := 'LC-' || to_char(new.prod_date, 'YY') || to_char(new.prod_date, 'DDD') || '-' || lpad(new.lc_seq::text, 2, '0');
    else
      new.lc_seq := null;
    end if;
  else
    new.lc_code := old.lc_code;
    new.lc_seq := old.lc_seq;
  end if;

  if new.source_syringe_id is not null then
    select b.strain_code, b.generation into src
      from mn_lc_syringes s join mn_lc_batches b on b.id = s.lc_batch_id
      where s.id = new.source_syringe_id;
    new.origin_type := 'lc_syringe';
    new.strain_code := src.strain_code;
    new.generation := coalesce(src.generation, 1) + 1;
  else
    new.generation := coalesce(new.generation, 1);
  end if;

  if tg_op = 'UPDATE' and new.state is distinct from old.state and new.state_date = old.state_date then
    new.state_date := current_date;
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists mn_lc_batches_before_write on mn_lc_batches;
create trigger mn_lc_batches_before_write before insert or update on mn_lc_batches
  for each row execute function mn_lc_batch_before_write();

-- Frasco contaminado o descartado: las jeringas que aún están en la
-- refrigeradora pasan a CUARENTENA para que no se usen sin revisar.
create or replace function mn_lc_batch_after_state() returns trigger
language plpgsql as $$
begin
  if new.state = 'contaminated' and old.state is distinct from 'contaminated' then
    update mn_lc_syringes set state = 'quarantine', state_date = current_date
      where lc_batch_id = new.id and state in ('stored','in_use');
  end if;
  return null;
end $$;

drop trigger if exists mn_lc_batches_after_state on mn_lc_batches;
create trigger mn_lc_batches_after_state after update of state on mn_lc_batches
  for each row execute function mn_lc_batch_after_state();

-- Jeringa nueva: número y código automáticos, vencimiento por defecto, y el
-- frasco queda como "transferred" (pasado a jeringas) con su fecha de paso.
create or replace function mn_lc_syringe_before_write() returns trigger
language plpgsql as $$
declare
  b mn_lc_batches%rowtype;
begin
  select * into b from mn_lc_batches where id = new.lc_batch_id;
  if tg_op = 'INSERT' then
    if b.state in ('contaminated','discarded') then
      raise exception 'El frasco % está %: no se pueden llenar jeringas de él', b.lc_code, b.state;
    end if;
    perform pg_advisory_xact_lock(hashtext('mn_lc_syringes:' || new.lc_batch_id::text));
    new.syringe_no := coalesce((select max(syringe_no) from mn_lc_syringes where lc_batch_id = new.lc_batch_id), 0) + 1;
    new.syringe_code := b.lc_code || '-' || lpad(new.syringe_no::text, 2, '0');
    new.state_date := new.fill_date;
    if new.expiry_date is null then
      new.expiry_date := new.fill_date + coalesce(
        (select lc_shelf_days from mn_strains where code = b.strain_code), 90);
    end if;
  else
    new.syringe_no := old.syringe_no;
    new.syringe_code := old.syringe_code;
    new.lc_batch_id := old.lc_batch_id;
  end if;
  return new;
end $$;

create or replace function mn_lc_syringe_after_insert() returns trigger
language plpgsql as $$
begin
  update mn_lc_batches
    set state = 'transferred',
        transfer_date = coalesce(transfer_date, new.fill_date)
    where id = new.lc_batch_id and state in ('incubating','ready');
  return null;
end $$;

drop trigger if exists mn_lc_syringes_before_write on mn_lc_syringes;
create trigger mn_lc_syringes_before_write before insert or update on mn_lc_syringes
  for each row execute function mn_lc_syringe_before_write();
drop trigger if exists mn_lc_syringes_after_insert on mn_lc_syringes;
create trigger mn_lc_syringes_after_insert after insert on mn_lc_syringes
  for each row execute function mn_lc_syringe_after_insert();

-- Uso de una jeringa: sólo si está disponible y le queda volumen; luego
-- queda "in_use" o "empty" según lo que le quede.
create or replace function mn_lc_use_before_insert() returns trigger
language plpgsql as $$
declare
  s mn_lc_syringes%rowtype;
  used numeric;
begin
  select * into s from mn_lc_syringes where id = new.syringe_id for update;
  if s.state not in ('stored','in_use') then
    raise exception 'La jeringa % no está disponible (%)', s.syringe_code, s.state;
  end if;
  select coalesce(sum(ml_used), 0) into used from mn_lc_uses where syringe_id = s.id;
  if used + new.ml_used > s.volume_ml then
    raise exception 'A la jeringa % sólo le quedan % ml', s.syringe_code, s.volume_ml - used;
  end if;
  update mn_lc_syringes
    set state = case when used + new.ml_used >= s.volume_ml then 'empty' else 'in_use' end,
        state_date = new.use_date
    where id = s.id;
  return new;
end $$;

drop trigger if exists mn_lc_uses_before_insert on mn_lc_uses;
create trigger mn_lc_uses_before_insert before insert on mn_lc_uses
  for each row execute function mn_lc_use_before_insert();

-- ================= VISTAS (consultas listas) =================
-- se recrean en cada ejecución para poder añadirles columnas
drop view if exists mn_lc_batch_summary;
drop view if exists mn_lc_trace;
drop view if exists mn_lc_syringe_stock;

-- Inventario de la refrigeradora: cada jeringa con lo que le queda,
-- días refrigerada y si ya venció.
create or replace view mn_lc_syringe_stock with (security_invoker = true) as
select
  s.syringe_code,
  b.lc_code,
  b.lc_type,
  b.strain_code,
  st.species,
  st.variety,
  b.generation,
  b.medium,
  s.fill_date,
  s.expiry_date,
  (current_date - s.fill_date) as days_in_fridge,
  (s.expiry_date < current_date) as is_expired,
  s.volume_ml,
  s.volume_ml - coalesce((select sum(u.ml_used) from mn_lc_uses u where u.syringe_id = s.id), 0) as ml_left,
  s.state,
  s.fridge,
  s.fridge_position,
  b.state as batch_state,
  s.id as syringe_id,
  b.id as lc_batch_id
from mn_lc_syringes s
join mn_lc_batches b on b.id = s.lc_batch_id
left join mn_strains st on st.code = b.strain_code;

-- Trazabilidad hacia adelante: qué se inoculó con cada jeringa/frasco.
-- Si un frasco sale contaminado, filtre por lc_code para ver todo lo afectado.
create or replace view mn_lc_trace with (security_invoker = true) as
select
  b.lc_code,
  b.lc_type,
  b.strain_code,
  b.generation,
  b.state as batch_state,
  s.syringe_code,
  u.use_date,
  u.ml_used,
  u.units_inoculated,
  coalesce(tb.batch_code, tlc.lc_code, u.target_ref) as target_code,
  case when tb.id is not null then tb.kind
       when tlc.id is not null then 'lc'
       else 'other' end as target_kind,
  u.used_by,
  u.notes
from mn_lc_uses u
join mn_lc_syringes s on s.id = u.syringe_id
join mn_lc_batches b on b.id = s.lc_batch_id
left join mn_batches tb on tb.id = u.target_batch_id
left join mn_lc_batches tlc on tlc.id = u.target_lc_batch_id;

-- Resumen por frasco: jeringas llenadas, disponibles y ml que quedan.
create or replace view mn_lc_batch_summary with (security_invoker = true) as
select
  b.lc_code,
  b.lc_type,
  b.strain_code,
  b.generation,
  b.origin_type,
  coalesce(src.syringe_code, b.source_ref) as source,
  b.medium,
  b.prod_date,
  b.transfer_date,
  (coalesce(b.transfer_date, current_date) - b.prod_date) as incubation_days,
  b.state,
  b.state_date,
  count(s.id) as syringes_total,
  count(s.id) filter (where s.state in ('stored','in_use')) as syringes_available,
  coalesce(sum(k.ml_left) filter (where s.state in ('stored','in_use')), 0) as ml_available,
  (select max(c.check_date) from mn_lc_checks c where c.lc_batch_id = b.id) as last_check,
  b.id as lc_batch_id
from mn_lc_batches b
left join mn_lc_syringes src on src.id = b.source_syringe_id
left join mn_lc_syringes s on s.lc_batch_id = b.id
left join mn_lc_syringe_stock k on k.syringe_id = s.id
group by b.id, src.syringe_code;
