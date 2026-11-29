alter table public.products
add column last_purchase_at timestamptz;

create or replace function public.sync_pos_sale(
  p_sale_id uuid,
  p_store_id uuid,
  p_device_id uuid,
  p_occurred_at timestamptz,
  p_payment_method public.sale_payment_method,
  p_discount_cents bigint,
  p_tax_cents bigint,
  p_tendered_cents bigint,
  p_items jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item jsonb;
  v_line_id uuid;
  v_product_id uuid;
  v_quantity integer;
  v_unit_price_cents bigint;
  v_unit_cost_cents bigint;
  v_line_total_cents bigint;
  v_subtotal_cents bigint := 0;
  v_total_cents bigint;
  v_change_cents bigint;
  v_inserted_id uuid;
  v_existing_store_id uuid;
  v_existing_device_id uuid;
  v_existing_cashier_id uuid;
begin
  if auth.uid() is null or not public.is_store_member(p_store_id) then
    raise exception 'You are not a member of this store.';
  end if;

  if not exists (
    select 1
    from public.pos_devices as device
    where device.id = p_device_id
      and device.store_id = p_store_id
      and (device.owner_user_id = auth.uid() or public.can_manage_store(p_store_id))
  ) then
    raise exception 'This POS device is not registered for your store account.';
  end if;

  if p_sale_id is null or p_occurred_at is null
    or p_discount_cents is null or p_discount_cents < 0
    or p_tax_cents is null or p_tax_cents < 0
    or p_tendered_cents is null or p_tendered_cents < 0
    or p_payment_method is null then
    raise exception 'The sale has incomplete or invalid payment data.';
  end if;
  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Sale items must be provided as an array.';
  end if;
  if jsonb_array_length(p_items) = 0 then
    raise exception 'A sale must contain at least one item.';
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_line_id := (v_item ->> 'id')::uuid;
    v_product_id := (v_item ->> 'productId')::uuid;
    v_quantity := (v_item ->> 'quantity')::integer;
    v_unit_price_cents := (v_item ->> 'unitPriceCents')::bigint;
    v_unit_cost_cents := nullif(v_item ->> 'unitCostCents', '')::bigint;

    if v_line_id is null or v_product_id is null or v_quantity is null or v_quantity <= 0
      or v_unit_price_cents is null or v_unit_price_cents < 0
      or (v_unit_cost_cents is not null and v_unit_cost_cents < 0)
      or nullif(trim(v_item ->> 'sku'), '') is null
      or nullif(trim(v_item ->> 'name'), '') is null
      or nullif(trim(v_item ->> 'unit'), '') is null then
      raise exception 'A sale item has incomplete or invalid data.';
    end if;
    if not exists (
      select 1 from public.products as product
      where product.id = v_product_id and product.store_id = p_store_id
    ) then
      raise exception 'A sale item does not belong to this store.';
    end if;

    v_line_total_cents := v_quantity::bigint * v_unit_price_cents;
    v_subtotal_cents := v_subtotal_cents + v_line_total_cents;
  end loop;

  if p_discount_cents > v_subtotal_cents then
    raise exception 'Discount cannot exceed the sale subtotal.';
  end if;
  v_total_cents := v_subtotal_cents - p_discount_cents + p_tax_cents;
  if p_tendered_cents < v_total_cents then
    raise exception 'Tendered amount cannot be less than the sale total.';
  end if;
  if p_payment_method <> 'cash' and p_tendered_cents <> v_total_cents then
    raise exception 'Non-cash payments must match the sale total.';
  end if;
  v_change_cents := p_tendered_cents - v_total_cents;

  insert into public.pos_sales (
    id, store_id, device_id, cashier_id, status, payment_method,
    subtotal_cents, discount_cents, tax_cents, total_cents,
    tendered_cents, change_cents, occurred_at
  )
  values (
    p_sale_id, p_store_id, p_device_id, auth.uid(), 'completed', p_payment_method,
    v_subtotal_cents, p_discount_cents, p_tax_cents, v_total_cents,
    p_tendered_cents, v_change_cents, p_occurred_at
  )
  on conflict (id) do nothing
  returning id into v_inserted_id;

  if v_inserted_id is null then
    select sale.store_id, sale.device_id, sale.cashier_id
    into v_existing_store_id, v_existing_device_id, v_existing_cashier_id
    from public.pos_sales as sale
    where sale.id = p_sale_id;

    if v_existing_store_id is distinct from p_store_id
      or v_existing_device_id is distinct from p_device_id
      or v_existing_cashier_id is distinct from auth.uid() then
      raise exception 'Sale ID is already in use by a different transaction.';
    end if;
    return p_sale_id;
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_line_id := (v_item ->> 'id')::uuid;
    v_product_id := (v_item ->> 'productId')::uuid;
    v_quantity := (v_item ->> 'quantity')::integer;
    v_unit_price_cents := (v_item ->> 'unitPriceCents')::bigint;
    v_unit_cost_cents := nullif(v_item ->> 'unitCostCents', '')::bigint;
    v_line_total_cents := v_quantity::bigint * v_unit_price_cents;

    insert into public.sale_items (
      id, store_id, sale_id, product_id, sku_snapshot, name_snapshot,
      unit_snapshot, quantity, unit_price_cents, unit_cost_cents, line_total_cents
    )
    values (
      v_line_id, p_store_id, p_sale_id, v_product_id, trim(v_item ->> 'sku'),
      trim(v_item ->> 'name'), trim(v_item ->> 'unit'), v_quantity,
      v_unit_price_cents, v_unit_cost_cents, v_line_total_cents
    );

    insert into public.stock_movements (
      id, store_id, product_id, device_id, recorded_by, movement_type,
      quantity_delta, unit_cost_cents, unit_price_cents, reference_id, occurred_at
    )
    values (
      v_line_id, p_store_id, v_product_id, p_device_id, auth.uid(), 'sale',
      -v_quantity, v_unit_cost_cents, v_unit_price_cents, p_sale_id, p_occurred_at
    );
  end loop;

  return p_sale_id;
end;
$$;

create or replace function public.sync_purchase(
  p_purchase_id uuid,
  p_store_id uuid,
  p_device_id uuid,
  p_supplier_name text,
  p_occurred_at timestamptz,
  p_items jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item jsonb;
  v_line_id uuid;
  v_product_id uuid;
  v_quantity integer;
  v_total_cost_cents bigint;
  v_unit_cost_cents bigint;
  v_purchase_total_cents bigint := 0;
  v_inserted_id uuid;
  v_existing_store_id uuid;
  v_existing_device_id uuid;
  v_existing_recorder_id uuid;
begin
  if auth.uid() is null or not public.is_store_member(p_store_id) then
    raise exception 'You are not a member of this store.';
  end if;

  if not exists (
    select 1
    from public.pos_devices as device
    where device.id = p_device_id
      and device.store_id = p_store_id
      and (device.owner_user_id = auth.uid() or public.can_manage_store(p_store_id))
  ) then
    raise exception 'This POS device is not registered for your store account.';
  end if;

  if p_purchase_id is null or p_occurred_at is null then
    raise exception 'The purchase has incomplete or invalid data.';
  end if;
  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'Purchase items must be provided as an array.';
  end if;
  if jsonb_array_length(p_items) = 0 then
    raise exception 'A purchase must contain at least one item.';
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_line_id := (v_item ->> 'id')::uuid;
    v_product_id := (v_item ->> 'productId')::uuid;
    v_quantity := (v_item ->> 'quantity')::integer;
    v_total_cost_cents := (v_item ->> 'totalCostCents')::bigint;
    if v_line_id is null or v_product_id is null or v_quantity is null or v_quantity <= 0
      or v_total_cost_cents is null or v_total_cost_cents < 0
      or nullif(trim(v_item ->> 'sku'), '') is null
      or nullif(trim(v_item ->> 'name'), '') is null
      or nullif(trim(v_item ->> 'unit'), '') is null then
      raise exception 'A purchase item has incomplete or invalid data.';
    end if;
    if not exists (
      select 1 from public.products as product
      where product.id = v_product_id and product.store_id = p_store_id
    ) then
      raise exception 'A purchase item does not belong to this store.';
    end if;
    v_purchase_total_cents := v_purchase_total_cents + v_total_cost_cents;
  end loop;

  insert into public.purchases (
    id, store_id, device_id, recorded_by, supplier_name, total_cost_cents, occurred_at
  )
  values (
    p_purchase_id, p_store_id, p_device_id, auth.uid(),
    nullif(trim(p_supplier_name), ''), v_purchase_total_cents, p_occurred_at
  )
  on conflict (id) do nothing
  returning id into v_inserted_id;

  if v_inserted_id is null then
    select purchase.store_id, purchase.device_id, purchase.recorded_by
    into v_existing_store_id, v_existing_device_id, v_existing_recorder_id
    from public.purchases as purchase
    where purchase.id = p_purchase_id;

    if v_existing_store_id is distinct from p_store_id
      or v_existing_device_id is distinct from p_device_id
      or v_existing_recorder_id is distinct from auth.uid() then
      raise exception 'Purchase ID is already in use by a different transaction.';
    end if;
    return p_purchase_id;
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    v_line_id := (v_item ->> 'id')::uuid;
    v_product_id := (v_item ->> 'productId')::uuid;
    v_quantity := (v_item ->> 'quantity')::integer;
    v_total_cost_cents := (v_item ->> 'totalCostCents')::bigint;
    v_unit_cost_cents := round(v_total_cost_cents::numeric / v_quantity)::bigint;

    insert into public.purchase_items (
      id, store_id, purchase_id, product_id, sku_snapshot, name_snapshot,
      unit_snapshot, quantity, total_cost_cents, unit_cost_cents
    )
    values (
      v_line_id, p_store_id, p_purchase_id, v_product_id, trim(v_item ->> 'sku'),
      trim(v_item ->> 'name'), trim(v_item ->> 'unit'), v_quantity,
      v_total_cost_cents, v_unit_cost_cents
    );

    insert into public.stock_movements (
      id, store_id, product_id, device_id, recorded_by, movement_type,
      quantity_delta, unit_cost_cents, reference_id, occurred_at
    )
    values (
      v_line_id, p_store_id, v_product_id, p_device_id, auth.uid(), 'purchase',
      v_quantity, v_unit_cost_cents, p_purchase_id, p_occurred_at
    );

    update public.products
    set last_unit_cost_cents = v_unit_cost_cents,
        last_purchase_at = p_occurred_at,
        updated_at = now()
    where id = v_product_id
      and store_id = p_store_id
      and (last_purchase_at is null or last_purchase_at <= p_occurred_at);
  end loop;

  return p_purchase_id;
end;
$$;

revoke all on function public.sync_pos_sale(uuid, uuid, uuid, timestamptz, public.sale_payment_method, bigint, bigint, bigint, jsonb) from public;
revoke all on function public.sync_purchase(uuid, uuid, uuid, text, timestamptz, jsonb) from public;
grant execute on function public.sync_pos_sale(uuid, uuid, uuid, timestamptz, public.sale_payment_method, bigint, bigint, bigint, jsonb) to authenticated;
grant execute on function public.sync_purchase(uuid, uuid, uuid, text, timestamptz, jsonb) to authenticated;
