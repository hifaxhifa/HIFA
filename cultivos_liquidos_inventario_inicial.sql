-- Carga inicial: inventario de cultivos líquidos tal como estaba registrado
-- (tipo, código, fecha de producción, n.º de jeringas). Ejecutar UNA vez,
-- después de cultivos_liquidos.sql. Si se vuelve a ejecutar no duplica nada
-- (salta los códigos que ya existen).
--
-- Supuestos (corríjalos luego en el Table Editor si no aplican):
--   - los frascos ya se pasaron a jeringas -> estado 'transferred'
--   - fecha de llenado de las jeringas = fecha de producción (no se registraba)
--   - 10 ml por jeringa, guardadas en la refrigeradora, sin posición
--   - "Tipo" se guarda en lc_type; strain_code queda vacío hasta enlazarlo
--     con una cepa de mn_strains (ID Cepa)

with data(lc_type, lc_code, prod_date, n_syringes) as (values
  ('TT',   'CL691', date '2025-12-27', 4),
  ('GL',   'CL811', date '2025-08-05', 2),
  ('BPKO', 'CL513', date '2025-05-21', 3),
  ('POBO', 'CL113', date '2025-12-27', 3),
  ('GO',   'CL716', date '2026-10-19', 7),
  ('BPKO', 'CL712', date '2026-10-19', 7),
  ('HE',   'CL717', date '2026-10-19', 6),
  ('LE',   'CL713', date '2026-10-19', 6),
  ('PO',   'CL711', date '2026-10-19', 5)
), new_batches as (
  insert into mn_lc_batches (lc_type, lc_code, prod_date, state, state_date, notes)
  select lc_type, lc_code, prod_date, 'transferred', prod_date, 'Carga inicial desde el registro anterior'
  from data
  where not exists (select 1 from mn_lc_batches b where b.lc_code = data.lc_code)
  returning id, lc_code, prod_date
)
insert into mn_lc_syringes (lc_batch_id, volume_ml, fill_date, fridge)
select nb.id, 10, nb.prod_date, 'Refrigeradora'
from new_batches nb
join data d on d.lc_code = nb.lc_code
cross join lateral generate_series(1, d.n_syringes);

-- la fecha de paso a jeringas no se conocía
update mn_lc_batches set transfer_date = null
where notes = 'Carga inicial desde el registro anterior';

-- Comprobación: 9 frascos, 43 jeringas
select count(distinct b.id) as frascos, count(s.id) as jeringas
from mn_lc_batches b join mn_lc_syringes s on s.lc_batch_id = b.id
where b.notes = 'Carga inicial desde el registro anterior';
