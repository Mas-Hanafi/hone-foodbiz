-- H One FoodBiz: P0 security hardening, concurrency guards, atomic RPCs, and accurate refund reporting.

-- ───────────────────────── PIN lockout table ─────────────────────────
create table if not exists public.pin_attempts (
  membership_id uuid primary key references public.memberships on delete cascade,
  failed_count  integer not null default 0 check (failed_count >= 0),
  locked_until  timestamptz,
  updated_at    timestamptz not null default now()
);
alter table public.pin_attempts enable row level security;
-- No policies on pin_attempts: accessible only by SECURITY DEFINER functions.

create or replace function public.check_approver_pin(p_outlet uuid, p_user uuid, p_pin text)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare
  v_mem_id  uuid;
  v_hash    text;
  v_locked  timestamptz;
begin
  select m.id, mp.pin_hash
    into v_mem_id, v_hash
  from public.memberships m
  join public.outlets o on o.business_id = m.business_id
  join public.member_pins mp on mp.membership_id = m.id
  where o.id = p_outlet and m.user_id = p_user and m.active
    and m.role in ('owner', 'manager')
    and (m.outlet_id is null or m.outlet_id = p_outlet)
  limit 1;

  if not found then
    return false;
  end if;

  select locked_until into v_locked from public.pin_attempts where membership_id = v_mem_id;
  if v_locked is not null and v_locked > now() then
    raise exception 'pin locked' using errcode = '42501';
  end if;

  if v_hash = extensions.crypt(p_pin, v_hash) then
    update public.pin_attempts
    set failed_count = 0, locked_until = null, updated_at = now()
    where membership_id = v_mem_id;
    return true;
  end if;

  return false;
end $$;
revoke execute on function public.check_approver_pin(uuid, uuid, text) from public, anon, authenticated;

-- Called by the app server action when record_refund fails with 'approval failed' so failed attempts
-- persist across rolled-back refund transactions and enforce a 15-minute lockout after 5 failures.
create or replace function public.record_pin_failure(p_outlet uuid, p_user uuid)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare
  v_mem_id uuid;
  v_count  integer;
begin
  if not public.can_access_outlet(p_outlet) then
    raise exception 'no access to outlet' using errcode = '42501';
  end if;

  select m.id into v_mem_id
  from public.memberships m
  join public.outlets o on o.business_id = m.business_id
  where o.id = p_outlet and m.user_id = p_user and m.active
    and m.role in ('owner', 'manager')
    and (m.outlet_id is null or m.outlet_id = p_outlet)
  limit 1;

  if not found then
    return;
  end if;

  insert into public.pin_attempts (membership_id, failed_count, locked_until, updated_at)
  values (v_mem_id, 1, null, now())
  on conflict (membership_id) do update
    set failed_count = case
          when public.pin_attempts.locked_until is not null and public.pin_attempts.locked_until <= now() then 1
          else public.pin_attempts.failed_count + 1
        end,
        locked_until = case
          when (case
                  when public.pin_attempts.locked_until is not null and public.pin_attempts.locked_until <= now() then 1
                  else public.pin_attempts.failed_count + 1
                end) >= 5 then now() + interval '15 minutes'
          else public.pin_attempts.locked_until
        end,
        updated_at = now()
  returning failed_count into v_count;
end $$;
revoke execute on function public.record_pin_failure(uuid, uuid) from public, anon;

-- ───────────────────────── Hardened record_sale ─────────────────────────
-- Enforces open shift, authoritative catalog/outlet prices, outlet tax/service rates,
-- cashier discount cap, and payment integrity directly inside Postgres so direct RPC calls
-- cannot tamper with prices, discounts, taxes, or closed shifts.
create or replace function public.record_sale(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id            uuid := (p ->> 'id')::uuid;
  v_outlet        public.outlets;
  v_shift         public.shifts;
  v_terminal_id   uuid := (p ->> 'terminal_id')::uuid;
  v_shift_id      uuid := (p ->> 'shift_id')::uuid;
  v_subtotal      numeric(14,2) := 0;
  v_discount      numeric(14,2) := coalesce((p ->> 'discount_total')::numeric, 0);
  v_tax_rate      numeric(5,2)  := coalesce((p ->> 'tax_rate')::numeric, 0);
  v_tax_inc       boolean       := coalesce((p ->> 'tax_inclusive')::boolean, false);
  v_tax_total     numeric(14,2) := coalesce((p ->> 'tax_total')::numeric, 0);
  v_service_rate  numeric(5,2)  := coalesce((p ->> 'service_rate')::numeric, 0);
  v_service_total numeric(14,2) := coalesce((p ->> 'service_total')::numeric, 0);
  v_rounding      numeric(14,2) := coalesce((p ->> 'rounding')::numeric, 0);
  v_total         numeric(14,2) := (p ->> 'total')::numeric;
  v_paid          numeric(14,2);
  v_cash_count    integer;
  v_is_manager    boolean;
  v_max_disc      numeric(14,2);
  v_item          jsonb;
  v_prod          public.products;
  v_var           public.product_variants;
  v_base_price    numeric(14,2);
  v_override      numeric(14,2);
  v_mod_sum       numeric(14,2);
  v_mod           jsonb;
  v_mod_price     numeric(14,2);
  v_expected_unit numeric(14,2);
  v_qty           numeric(10,3);
  v_item_disc     numeric(14,2);
  v_line_total    numeric(14,2);
  v_net           numeric(14,2);
  v_exp_service   numeric(14,2);
  v_exp_tax       numeric(14,2);
begin
  select * into v_outlet from public.outlets where id = (p ->> 'outlet_id')::uuid;
  if not found or not public.can_access_outlet(v_outlet.id) then
    raise exception 'no access to outlet' using errcode = '42501';
  end if;
  if v_id is null then raise exception 'sale id required'; end if;
  if exists (select 1 from public.sales where id = v_id) then return v_id; end if; -- idempotent replay

  -- Shift must exist, belong to this outlet & terminal, and still be open.
  select * into v_shift from public.shifts
  where id = v_shift_id and outlet_id = v_outlet.id and terminal_id = v_terminal_id;
  if not found or v_shift.closed_at is not null then
    raise exception 'shift is closed or invalid' using errcode = '42501';
  end if;

  if coalesce(jsonb_array_length(p -> 'items'), 0) = 0 then raise exception 'sale has no items'; end if;
  if coalesce(jsonb_array_length(p -> 'payments'), 0) = 0 then raise exception 'sale has no payments'; end if;

  -- Validate every line item against authoritative catalog prices and modifiers.
  for v_item in select value from jsonb_array_elements(p -> 'items')
  loop
    v_qty        := (v_item ->> 'qty')::numeric;
    v_item_disc  := coalesce((v_item ->> 'discount')::numeric, 0);
    v_line_total := (v_item ->> 'line_total')::numeric;

    if v_qty is null or v_qty <= 0 then
      raise exception 'invalid item qty';
    end if;
    if v_item_disc < 0 then
      raise exception 'invalid item discount';
    end if;

    select * into v_prod from public.products
    where id = (v_item ->> 'product_id')::uuid and business_id = v_outlet.business_id;
    if not found then
      raise exception 'product not found for business';
    end if;

    if (v_item ->> 'variant_id') is not null then
      select * into v_var from public.product_variants
      where id = (v_item ->> 'variant_id')::uuid and product_id = v_prod.id and business_id = v_outlet.business_id;
      if not found then
        raise exception 'variant not found for product';
      end if;
      select op.price into v_override from public.outlet_prices op
      where op.outlet_id = v_outlet.id and op.product_id = v_prod.id and op.variant_id = v_var.id;
      v_base_price := coalesce(v_override, v_var.price);
    else
      select op.price into v_override from public.outlet_prices op
      where op.outlet_id = v_outlet.id and op.product_id = v_prod.id and op.variant_id is null;
      v_base_price := coalesce(v_override, v_prod.price);
    end if;

    v_mod_sum := 0;
    for v_mod in select value from jsonb_array_elements(coalesce(v_item -> 'modifiers', '[]'::jsonb))
    loop
      select m.price into v_mod_price
      from public.modifiers m
      join public.product_modifiers pm on pm.modifier_id = m.id
      where pm.product_id = v_prod.id
        and m.business_id = v_outlet.business_id
        and m.name = (v_mod ->> 'name')
      limit 1;
      if not found then
        raise exception 'invalid modifier % for product', v_mod ->> 'name';
      end if;
      if (v_mod ->> 'price')::numeric <> v_mod_price then
        raise exception 'modifier price mismatch';
      end if;
      v_mod_sum := v_mod_sum + v_mod_price;
    end loop;

    v_expected_unit := v_base_price + v_mod_sum;
    if (v_item ->> 'unit_price')::numeric <> v_expected_unit then
      raise exception 'unit_price does not match catalog price';
    end if;
    if round(v_qty * v_expected_unit - v_item_disc, 2) <> v_line_total then
      raise exception 'line_total does not match qty x unit_price - discount';
    end if;
    v_subtotal := v_subtotal + v_line_total;
  end loop;

  -- Enforce outlet tax and service configuration.
  if v_tax_rate <> v_outlet.tax_rate or v_tax_inc <> v_outlet.tax_inclusive or v_service_rate <> v_outlet.service_rate then
    raise exception 'tax or service rate does not match outlet settings';
  end if;

  -- Enforce cashier discount limit directly in Postgres.
  v_is_manager := public.has_outlet_role(v_outlet.id, '{owner,manager}');
  if not v_is_manager then
    v_max_disc := round((v_subtotal * v_outlet.max_cashier_discount_pct) / 100.0, 0);
    if v_discount > v_max_disc then
      raise exception 'discount exceeds cashier limit' using errcode = '42501';
    end if;
  end if;

  -- Validate service & tax totals (within 1 rupiah rounding tolerance).
  v_net         := v_subtotal - v_discount;
  v_exp_service := round((v_net * v_outlet.service_rate) / 100.0, 0);
  if abs(v_service_total - v_exp_service) > 1 then
    raise exception 'service_total mismatch';
  end if;
  if v_outlet.tax_inclusive then
    v_exp_tax := round((v_net + v_service_total) - ((v_net + v_service_total) / (1 + v_outlet.tax_rate / 100.0)), 0);
  else
    v_exp_tax := round(((v_net + v_service_total) * v_outlet.tax_rate) / 100.0, 0);
  end if;
  if abs(v_tax_total - v_exp_tax) > 1 then
    raise exception 'tax_total mismatch';
  end if;

  -- Validate rounding bounds.
  if v_outlet.cash_rounding = 0 and v_rounding <> 0 then
    raise exception 'rounding not enabled for outlet';
  elsif v_outlet.cash_rounding > 0 and abs(v_rounding) > v_outlet.cash_rounding then
    raise exception 'rounding out of bounds';
  end if;

  insert into public.sales (
    id, business_id, outlet_id, terminal_id, shift_id, receipt_no, business_date, order_type,
    table_label, customer_name, note, subtotal, discount_total, tax_rate, tax_inclusive,
    tax_total, service_rate, service_total, rounding, total, cashier_id, created_at)
  values (
    v_id, v_outlet.business_id, v_outlet.id, v_terminal_id, v_shift_id,
    p ->> 'receipt_no', (p ->> 'business_date')::date,
    coalesce((p ->> 'order_type')::public.order_type, 'takeaway'),
    p ->> 'table_label', p ->> 'customer_name', p ->> 'note', v_subtotal,
    v_discount, v_tax_rate, v_tax_inc, v_tax_total, v_service_rate, v_service_total,
    v_rounding, v_total, auth.uid(),
    coalesce((p ->> 'created_at')::timestamptz, now()));

  insert into public.sale_items (
    sale_id, business_id, outlet_id, product_id, variant_id, product_name, variant_name,
    modifiers, qty, unit_price, discount, line_total, cost_price, note)
  select v_id, v_outlet.business_id, v_outlet.id, pr.id, (i ->> 'variant_id')::uuid,
         i ->> 'product_name', i ->> 'variant_name', coalesce(i -> 'modifiers', '[]'),
         (i ->> 'qty')::numeric, (i ->> 'unit_price')::numeric,
         coalesce((i ->> 'discount')::numeric, 0), (i ->> 'line_total')::numeric,
         pr.cost_price, i ->> 'note'
  from jsonb_array_elements(p -> 'items') as t(i)
  left join public.products pr
    on pr.id = (i ->> 'product_id')::uuid and pr.business_id = v_outlet.business_id;

  insert into public.payments (sale_id, business_id, outlet_id, method, amount, tendered, reference)
  select v_id, v_outlet.business_id, v_outlet.id, (x ->> 'method')::public.payment_method,
         (x ->> 'amount')::numeric, coalesce((x ->> 'tendered')::numeric, (x ->> 'amount')::numeric),
         x ->> 'reference'
  from jsonb_array_elements(p -> 'payments') as t(x);

  select count(*) into v_cash_count from public.payments where sale_id = v_id and method = 'cash';
  if v_cash_count > 1 then
    raise exception 'at most one cash payment line allowed';
  end if;

  select sum(amount) into v_paid from public.payments where sale_id = v_id;
  if v_paid <> v_total then
    raise exception 'payments (%) do not equal total (%)', v_paid, v_total;
  end if;

  insert into public.stock_movements (business_id, outlet_id, product_id, qty_delta, kind, sale_id, created_by)
  select v_outlet.business_id, v_outlet.id, pr.id, -sum((i ->> 'qty')::numeric), 'sale', v_id, auth.uid()
  from jsonb_array_elements(p -> 'items') as t(i)
  join public.products pr
    on pr.id = (i ->> 'product_id')::uuid and pr.business_id = v_outlet.business_id and pr.track_stock
  group by pr.id;

  return v_id;
end $$;
revoke execute on function public.record_sale(jsonb) from public, anon;

-- ───────────────────────── Hardened record_refund (FOR UPDATE + open shift) ─────────────────────────
create or replace function public.record_refund(
  p_id uuid, p_sale_id uuid, p_kind public.refund_kind, p_amount numeric,
  p_method public.payment_method, p_shift_id uuid, p_reason text, p_approver uuid, p_pin text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_sale     public.sales;
  v_done     numeric(14,2);
  v_voided   boolean;
  v_closed   timestamptz;
  v_ref_open boolean;
begin
  -- Row lock prevents concurrent double-refund race conditions (TOCTOU).
  select * into v_sale from public.sales where id = p_sale_id for update;
  if not found or not public.can_access_outlet(v_sale.outlet_id) then
    raise exception 'no access to sale' using errcode = '42501';
  end if;
  if exists (select 1 from public.refunds where id = p_id) then return p_id; end if; -- replay
  if not public.check_approver_pin(v_sale.outlet_id, p_approver, p_pin) then
    raise exception 'approval failed' using errcode = '42501';
  end if;

  select coalesce(sum(amount), 0), coalesce(bool_or(kind = 'void'), false)
  into v_done, v_voided from public.refunds where sale_id = p_sale_id;
  if v_voided then raise exception 'sale already voided'; end if;

  if p_kind = 'void' then
    if v_done > 0 then raise exception 'sale already refunded, cannot void'; end if;
    select closed_at into v_closed from public.shifts where id = v_sale.shift_id;
    if v_closed is not null then raise exception 'shift is closed, use a refund'; end if;
    p_amount   := v_sale.total;
    p_method   := null;
    p_shift_id := v_sale.shift_id;
  else
    if p_amount is null or p_amount <= 0 or p_amount > v_sale.total - v_done then
      raise exception 'refund amount must be between 0 and %', v_sale.total - v_done;
    end if;
    if p_method = 'cash' then
      select exists (
        select 1 from public.shifts
        where id = p_shift_id and outlet_id = v_sale.outlet_id and closed_at is null
      ) into v_ref_open;
      if not v_ref_open then
        raise exception 'cash refund requires an open shift at this outlet' using errcode = '42501';
      end if;
    end if;
  end if;

  insert into public.refunds (id, sale_id, business_id, outlet_id, kind, amount, method, shift_id,
                              reason, approved_by, created_by)
  values (p_id, p_sale_id, v_sale.business_id, v_sale.outlet_id, p_kind, p_amount, p_method,
          p_shift_id, p_reason, p_approver, auth.uid());

  if p_kind = 'void' then
    insert into public.stock_movements (business_id, outlet_id, product_id, qty_delta, kind, sale_id, created_by)
    select business_id, outlet_id, product_id, -qty_delta, 'void', sale_id, auth.uid()
    from public.stock_movements where sale_id = p_sale_id and kind = 'sale';
  end if;

  return p_id;
end $$;
revoke execute on function public.record_refund(uuid, uuid, public.refund_kind, numeric, public.payment_method, uuid, text, uuid, text) from public, anon;

-- ───────────────────────── Atomic Stock Opname & Product Modifiers RPCs ─────────────────────────
create or replace function public.record_stock_opname(
  p_outlet_id uuid, p_product_id uuid, p_physical_qty numeric, p_note text default null)
returns numeric language plpgsql security definer set search_path = '' as $$
declare
  v_business_id uuid;
  v_current     numeric(12,3);
  v_delta       numeric(12,3);
begin
  if not public.has_outlet_role(p_outlet_id, '{owner,manager}') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_physical_qty is null or p_physical_qty < 0 then
    raise exception 'invalid physical quantity';
  end if;

  select o.business_id into v_business_id
  from public.outlets o
  join public.products pr on pr.business_id = o.business_id
  where o.id = p_outlet_id and pr.id = p_product_id;
  if not found then
    raise exception 'product or outlet not found';
  end if;

  select qty into v_current
  from public.stock_balances
  where outlet_id = p_outlet_id and product_id = p_product_id
  for update;

  v_delta := p_physical_qty - coalesce(v_current, 0);
  if v_delta <> 0 then
    insert into public.stock_movements (business_id, outlet_id, product_id, qty_delta, kind, note, created_by)
    values (
      v_business_id, p_outlet_id, p_product_id, v_delta, 'adjustment',
      coalesce(nullif(trim(p_note), ''), format('Stock opname: hitung fisik %s', p_physical_qty)),
      auth.uid()
    );
  end if;

  return v_delta;
end $$;
revoke execute on function public.record_stock_opname(uuid, uuid, numeric, text) from public, anon;

-- ───────────────────────── Block cash_movements / expenses on closed shifts ─────────────────────────
alter policy "staff add cash movements" on public.cash_movements
  with check (
    public.can_access_outlet(outlet_id)
    and created_by = auth.uid()
    and exists (
      select 1 from public.shifts sh
      where sh.id = shift_id and sh.outlet_id = outlet_id and sh.closed_at is null
    )
  );

alter policy "staff add expenses" on public.expenses
  with check (
    public.can_access_outlet(outlet_id)
    and created_by = auth.uid()
    and (
      shift_id is null
      or exists (
        select 1 from public.shifts sh
        where sh.id = shift_id and sh.outlet_id = outlet_id and sh.closed_at is null
      )
    )
  );

-- ───────────────────────── Accurate sales_report (net of refunds) ─────────────────────────
create or replace function public.sales_report(p_from date, p_to date, p_outlet uuid default null)
returns jsonb
language sql stable set search_path = '' as $$
  with s as (
    select * from public.sales_with_status
    where business_date between p_from and p_to
      and (p_outlet is null or outlet_id = p_outlet)
  ),
  live as (select * from s where status <> 'voided'),
  -- Exclude fully refunded sales from item-level top products and COGS/gross-profit metrics.
  active_sales as (select * from live where status <> 'refunded'),
  items as (
    select i.* from public.sale_items i join active_sales a on a.id = i.sale_id
  ),
  refunds as (
    select r.amount, r.method from public.refunds r join live on live.id = r.sale_id where r.kind = 'refund'
  ),
  exp as (
    select amount from public.expenses
    where spent_on between p_from and p_to and (p_outlet is null or outlet_id = p_outlet)
  ),
  method_net as (
    select method, sum(delta) as amt
    from (
      select p.method, p.amount as delta from public.payments p join live on live.id = p.sale_id
      union all
      select r.method, -r.amount as delta from refunds r where r.method is not null
    ) m
    group by method
  )
  select jsonb_build_object(
    'count',     (select count(*) from live),
    'voided',    (select count(*) from s where status = 'voided'),
    'gross',     coalesce((select sum(total) from live), 0),
    'refunds',   coalesce((select sum(amount) from refunds), 0),
    'discounts', coalesce((select sum(discount_total) from live), 0),
    'service',   coalesce((select sum(service_total) from live), 0),
    'tax',       coalesce((select sum(tax_total) from live), 0),
    'expenses',  coalesce((select sum(amount) from exp), 0),
    'costed_revenue', coalesce((select sum(line_total) from items where cost_price is not null), 0),
    'cogs',      coalesce((select sum(qty * cost_price) from items where cost_price is not null), 0),
    'uncosted_revenue', coalesce((select sum(line_total) from items where cost_price is null), 0),
    'by_day', coalesce((
      select jsonb_agg(jsonb_build_object('date', d, 'net', net, 'count', n) order by d)
      from (select business_date as d, sum(total - refunded_amount) as net, count(*) as n from live group by business_date) x
    ), '[]'),
    'by_method', coalesce((
      select jsonb_agg(jsonb_build_object('method', method, 'amount', amt) order by amt desc)
      from method_net where amt <> 0
    ), '[]'),
    'top_products', coalesce((
      select jsonb_agg(jsonb_build_object('name', name, 'qty', q, 'revenue', rev) order by rev desc)
      from (
        select product_name as name, sum(qty) as q, sum(line_total) as rev
        from items group by product_name order by sum(line_total) desc limit 10
      ) x
    ), '[]')
  );
$$;
revoke execute on function public.sales_report(date, date, uuid) from public, anon;
