# Inventario y trazabilidad de cultivos líquidos

Base de datos pequeña para seguir cada cultivo líquido (LC) desde su origen
hasta el spawn o los bloques que inoculó. Está en
[`cultivos_liquidos.sql`](cultivos_liquidos.sql) y usa las mismas cepas
(`mn_strains`) y lotes (`mn_batches`) que ya tiene la app.

**Instalación:** en Supabase -> SQL Editor, ejecute primero `schema.sql` (si
no lo ha hecho) y luego `cultivos_liquidos.sql`. Puede volver a ejecutarlo
cuando quiera: no borra ni duplica nada.

## El flujo que registra

```
Origen (placa agar / esporas / tejido / comprado / jeringa LC propia)
   │
   ▼
FRASCO BIORREACTOR  LC-26314-01        mn_lc_batches
   incubating → ready → transferred      (o contaminated / discarded)
   │  paso a jeringas
   ▼
JERINGAS  LC-26314-01-01 … -04         mn_lc_syringes   (en la refrigeradora)
   stored → in_use → empty               (o quarantine / contaminated / expired / discarded)
   │  cada uso
   ▼
USOS                                    mn_lc_uses
   → spawn o bloques (mn_batches), otro frasco LC, o destino libre (placa, venta…)

CONTROLES en cualquier punto            mn_lc_checks  (visual, prueba en agar, microscopio…)
```

## Códigos automáticos

| Qué | Formato | Ejemplo | Significado |
|---|---|---|---|
| Frasco | `LC-AADDD-LL` | `LC-26314-01` | 1.er frasco producido el día 314 de 2026 (10 nov) |
| Jeringa | `LC-AADDD-LL-JJ` | `LC-26314-01-03` | jeringa 3 de ese frasco |

Los asigna la base de datos y no cambian aunque se corrija una fecha. Los
números de jeringa no se reutilizan. Si al crear un frasco se escribe un
código (p.ej. los `CL###` que ya usaba), se respeta tal cual y sus jeringas
quedan `CL717-01`, `CL717-02`…

## Inventario actual (carga inicial)

[`cultivos_liquidos_inventario_inicial.sql`](cultivos_liquidos_inventario_inicial.sql)
carga los 9 frascos y las 43 jeringas que ya tenía registrados (ejecútelo una
vez, después de `cultivos_liquidos.sql`). Como antes solo se anotaba tipo,
código, fecha y n.º de jeringas, se asumió: 10 ml por jeringa, fecha de
llenado = fecha de producción, frasco en estado `transferred` y el "Tipo"
(TT, GL, HE…) en `lc_type`. Enlácelo con su cepa (`strain_code`) cuando la
tenga en Settings -> Strains.

**Versión Excel:** [`Inventario_cultivos_liquidos.xlsx`](Inventario_cultivos_liquidos.xlsx)
tiene la misma estructura (hojas Frascos, Jeringas, Usos, Controles) con el
inventario actual ya cargado, listas desplegables y cálculos automáticos de
ml restantes, jeringas disponibles y vencimiento.

## Qué guarda cada tabla

### `mn_lc_batches` — frasco biorreactor (lote de LC)
| Campo | Para qué |
|---|---|
| `strain_code` | ID Cepa (de `mn_strains`) |
| `generation` | 1 = desde agar/esporas; sube 1 en cada paso LC → LC (automático) |
| `lc_type` | "Tipo" como se anotaba antes (TT, GL, HE…) |
| `origin_type`, `source_ref` | origen: `agar`, `spores`, `tissue`, `purchased`, `other` + código de placa o lote del proveedor |
| `source_syringe_id` | si viene de una jeringa propia (hereda cepa y generación solo) |
| `medium`, `medium_batch`, `volume_ml`, `vessel` | receta del medio, su lote, volumen, cuál frasco |
| `sterilization_method/date/min/psi` | esterilización del medio |
| `prod_date`, `inoculated_by` | **fecha de producción** y quién inoculó |
| `incubation_place`, `incubation_temp_c`, `agitation` | condiciones de incubación |
| `transfer_date`, `transferred_by` | paso a jeringas (se llena solo con la primera jeringa) |
| `state`, `state_date`, `contamination_type` | **estado**; tipo de contaminante si aplica |

### `mn_lc_syringes` — jeringas en refrigeración
| Campo | Para qué |
|---|---|
| `volume_ml`, `fill_date`, `filled_by` | volumen y fecha de llenado |
| `fridge`, `fridge_position` | refrigeradora y estante/caja/posición |
| `expiry_date` | vencimiento; por defecto `fill_date` + `mn_strains.lc_shelf_days` (o 90 días si la cepa no lo tiene) |
| `state`, `state_date` | estado de la jeringa |

### `mn_lc_uses` — cada uso de una jeringa
`use_date`, `ml_used`, `units_inoculated`, `used_by` y el destino:
`target_batch_id` (spawn/bloques), `target_lc_batch_id` (otro frasco) o
`target_ref` (texto libre).

### `mn_lc_checks` — controles de calidad
Sobre un frasco o una jeringa: `check_type` (`visual`, `agar_test`,
`microscopy`, `smell`, `other`), `result` (`ok`, `suspect`, `contaminated`).

## Reglas que aplica la base de datos

- Al llenar la primera jeringa, el frasco pasa a `transferred` y se guarda la fecha de paso.
- No se pueden llenar jeringas de un frasco `contaminated` o `discarded`.
- Una jeringa solo se puede usar si está `stored` o `in_use` y le queda volumen; queda `in_use` o `empty` según lo que le quede.
- **Si un frasco se marca `contaminated`, todas sus jeringas que aún están en la refrigeradora pasan a `quarantine`.**

## Consultas listas (vistas)

| Vista | Uso |
|---|---|
| `mn_lc_syringe_stock` | inventario de la refrigeradora: ml que quedan, días refrigerada, `is_expired` |
| `mn_lc_batch_summary` | por frasco: días de incubación, jeringas totales/disponibles, ml disponibles, último control |
| `mn_lc_trace` | trazabilidad: qué lote, frasco o destino se inoculó con cada jeringa |

```sql
-- ¿Qué tengo disponible en la refrigeradora?
select syringe_code, strain_code, ml_left, expiry_date, fridge_position
from mn_lc_syringe_stock
where state in ('stored','in_use') and not is_expired
order by expiry_date;

-- El frasco LC-26314-01 salió contaminado: ¿qué está afectado?
select * from mn_lc_trace where lc_code = 'LC-26314-01';

-- ¿De dónde viene el spawn 26334-01? (trazabilidad hacia atrás)
select * from mn_lc_trace where target_code = '26334-01';
```

## Ejemplo completo

```sql
-- 1) Frasco nuevo (el código LC-... se asigna solo)
insert into mn_lc_batches (strain_code, origin_type, source_ref, medium, volume_ml, vessel, prod_date)
values ('HELB', 'agar', 'Placa HELB-P07', 'Miel 4 %', 500, 'Biorreactor #2', '2026-11-10');

-- 2) Paso a 4 jeringas de 10 ml a la refrigeradora
insert into mn_lc_syringes (lc_batch_id, volume_ml, fill_date, fridge, fridge_position)
select id, 10, '2026-11-24', 'Refri lab', 'Caja A'
from mn_lc_batches, generate_series(1, 4) where lc_code = 'LC-26314-01';

-- 3) Uso: 6 ml de la jeringa 01 para inocular 5 bolsas del spawn 26334-01
insert into mn_lc_uses (syringe_id, ml_used, units_inoculated, target_batch_id, use_date)
select s.id, 6, 5, b.id, '2026-11-30'
from mn_lc_syringes s, mn_batches b
where s.syringe_code = 'LC-26314-01-01' and b.batch_code = '26334-01';

-- 4) Contaminación
update mn_lc_batches set state = 'contaminated', contamination_type = 'bacteria'
where lc_code = 'LC-26314-01';
```

> Nota: por ahora esto es solo la base de datos; la app (`index.html`) aún no
> tiene pantallas para cultivos líquidos. Se puede usar desde el Table Editor
> o el SQL Editor de Supabase.
