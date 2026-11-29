create type public.store_role as enum ('owner', 'manager', 'cashier');
create type public.sale_payment_method as enum ('cash', 'gcash', 'maya', 'other');
create type public.sale_status as enum ('completed', 'voided');
create type public.stock_movement_type as enum ('purchase', 'sale', 'adjustment', 'void');
create type public.restock_request_status as enum ('pending', 'ordered', 'received', 'cancelled');

create table public.stores (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  currency_code char(3) not null default 'PHP',
  created_at timestamptz not null default now(),
  constraint stores_name_not_blank check (length(trim(name)) > 0)
);

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.store_memberships (
  store_id uuid not null references public.stores(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.store_role not null default 'cashier',
  created_at timestamptz not null default now(),
  primary key (store_id, user_id)
);

create table public.pos_devices (
  id uuid primary key,
  store_id uuid not null references public.stores(id) on delete cascade,
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  label text not null,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  constraint pos_devices_label_not_blank check (length(trim(label)) > 0),
  unique (store_id, id)
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references public.stores(id) on delete cascade,
  sku text not null,
  name text not null,
  category_key text not null,
  unit_name text not null,
  selling_price_cents bigint not null,
  last_unit_cost_cents bigint,
  is_active boolean not null default true,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint products_sku_not_blank check (length(trim(sku)) > 0),
  constraint products_name_not_blank check (length(trim(name)) > 0),
  constraint products_unit_not_blank check (length(trim(unit_name)) > 0),
  constraint products_selling_price_nonnegative check (selling_price_cents >= 0),
  constraint products_last_cost_nonnegative check (last_unit_cost_cents is null or last_unit_cost_cents >= 0),
  constraint products_category_known check (
    category_key in (
      'cafe-milkshakes',
      'soda-beverages',
      'alcohol',
      'junk-foods',
      'cigarettes',
      'pantry',
      'household'
    )
  ),
  unique (store_id, sku),
  unique (store_id, id)
);

create table public.inventory_balances (
  product_id uuid primary key,
  store_id uuid not null,
  quantity_on_hand bigint not null default 0,
  updated_at timestamptz not null default now(),
  unique (store_id, product_id),
  foreign key (store_id, product_id)
    references public.products(store_id, id)
    on delete restrict
);

create table public.pos_sales (
  id uuid primary key,
  store_id uuid not null references public.stores(id) on delete cascade,
  device_id uuid not null,
  cashier_id uuid not null references auth.users(id) on delete restrict,
  status public.sale_status not null default 'completed',
  payment_method public.sale_payment_method not null,
  subtotal_cents bigint not null,
  discount_cents bigint not null default 0,
  tax_cents bigint not null default 0,
  total_cents bigint not null,
  tendered_cents bigint not null,
  change_cents bigint not null default 0,
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint pos_sales_amounts_nonnegative check (
    subtotal_cents >= 0 and discount_cents >= 0 and tax_cents >= 0
    and total_cents >= 0 and tendered_cents >= 0 and change_cents >= 0
  ),
  constraint pos_sales_total_matches check (
    total_cents = subtotal_cents - discount_cents + tax_cents
  ),
  constraint pos_sales_tender_matches check (
    tendered_cents - total_cents = change_cents
  ),
  unique (store_id, id),
  foreign key (store_id, device_id)
    references public.pos_devices(store_id, id)
    on delete restrict
);

create table public.sale_items (
  id uuid primary key,
  store_id uuid not null,
  sale_id uuid not null,
  product_id uuid not null,
  sku_snapshot text not null,
  name_snapshot text not null,
  unit_snapshot text not null,
  quantity integer not null,
  unit_price_cents bigint not null,
  unit_cost_cents bigint,
  line_total_cents bigint not null,
  constraint sale_items_quantity_positive check (quantity > 0),
  constraint sale_items_prices_nonnegative check (
    unit_price_cents >= 0 and (unit_cost_cents is null or unit_cost_cents >= 0)
    and line_total_cents >= 0
  ),
  constraint sale_items_line_total_matches check (line_total_cents = quantity * unit_price_cents),
  foreign key (store_id, sale_id)
    references public.pos_sales(store_id, id)
    on delete cascade,
  foreign key (store_id, product_id)
    references public.products(store_id, id)
    on delete restrict
);

create table public.purchases (
  id uuid primary key,
  store_id uuid not null references public.stores(id) on delete cascade,
  device_id uuid not null,
  recorded_by uuid not null references auth.users(id) on delete restrict,
  supplier_name text,
  total_cost_cents bigint not null,
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint purchases_total_nonnegative check (total_cost_cents >= 0),
  unique (store_id, id),
  foreign key (store_id, device_id)
    references public.pos_devices(store_id, id)
    on delete restrict
);

create table public.purchase_items (
  id uuid primary key,
  store_id uuid not null,
  purchase_id uuid not null,
  product_id uuid not null,
  sku_snapshot text not null,
  name_snapshot text not null,
  unit_snapshot text not null,
  quantity integer not null,
  total_cost_cents bigint not null,
  unit_cost_cents bigint not null,
  constraint purchase_items_quantity_positive check (quantity > 0),
  constraint purchase_items_costs_nonnegative check (
    total_cost_cents >= 0 and unit_cost_cents >= 0
  ),
  foreign key (store_id, purchase_id)
    references public.purchases(store_id, id)
    on delete cascade,
  foreign key (store_id, product_id)
    references public.products(store_id, id)
    on delete restrict
);

create table public.stock_movements (
  id uuid primary key,
  store_id uuid not null,
  product_id uuid not null,
  device_id uuid not null,
  recorded_by uuid not null references auth.users(id) on delete restrict,
  movement_type public.stock_movement_type not null,
  quantity_delta bigint not null,
  unit_cost_cents bigint,
  unit_price_cents bigint,
  reference_id uuid not null,
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint stock_movements_nonzero_delta check (quantity_delta <> 0),
  constraint stock_movements_amounts_nonnegative check (
    (unit_cost_cents is null or unit_cost_cents >= 0)
    and (unit_price_cents is null or unit_price_cents >= 0)
  ),
  foreign key (store_id, product_id)
    references public.products(store_id, id)
    on delete restrict,
  foreign key (store_id, device_id)
    references public.pos_devices(store_id, id)
    on delete restrict
);

create table public.restock_requests (
  id uuid primary key,
  store_id uuid not null references public.stores(id) on delete cascade,
  requested_by uuid not null references auth.users(id) on delete restrict,
  category_key text not null,
  item_name text not null,
  buying_from text not null,
  requested_quantity integer not null,
  status public.restock_request_status not null default 'pending',
  created_at timestamptz not null default now(),
  constraint restock_requests_quantity_positive check (requested_quantity > 0),
  constraint restock_requests_text_not_blank check (
    length(trim(item_name)) > 0 and length(trim(buying_from)) > 0
  )
);

create index store_memberships_user_id_idx on public.store_memberships(user_id);
create index products_store_active_name_idx on public.products(store_id, is_active, name);
create index stock_movements_store_product_time_idx on public.stock_movements(store_id, product_id, occurred_at desc);
create index pos_sales_store_time_idx on public.pos_sales(store_id, occurred_at desc);
create index purchases_store_time_idx on public.purchases(store_id, occurred_at desc);
create index restock_requests_store_status_idx on public.restock_requests(store_id, status, created_at desc);

create or replace function public.is_store_member(p_store_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.store_memberships as membership
    where membership.store_id = p_store_id
      and membership.user_id = auth.uid()
  );
$$;

create or replace function public.can_manage_store(p_store_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.store_memberships as membership
    where membership.store_id = p_store_id
      and membership.user_id = auth.uid()
      and membership.role in ('owner', 'manager')
  );
$$;

create or replace function public.is_store_owner(p_store_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.store_memberships as membership
    where membership.store_id = p_store_id
      and membership.user_id = auth.uid()
      and membership.role = 'owner'
  );
$$;

revoke all on function public.is_store_member(uuid) from public;
revoke all on function public.can_manage_store(uuid) from public;
revoke all on function public.is_store_owner(uuid) from public;
grant execute on function public.is_store_member(uuid) to authenticated;
grant execute on function public.can_manage_store(uuid) to authenticated;
grant execute on function public.is_store_owner(uuid) to authenticated;

create or replace function public.create_inventory_balance()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.inventory_balances (store_id, product_id)
  values (new.store_id, new.id)
  on conflict (product_id) do nothing;
  return new;
end;
$$;

create trigger products_create_inventory_balance
after insert on public.products
for each row execute function public.create_inventory_balance();

create or replace function public.apply_stock_movement()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.inventory_balances as balance (store_id, product_id, quantity_on_hand, updated_at)
  values (new.store_id, new.product_id, new.quantity_delta, now())
  on conflict (product_id) do update
    set quantity_on_hand = balance.quantity_on_hand + excluded.quantity_on_hand,
        updated_at = now();
  return new;
end;
$$;

create trigger stock_movements_update_inventory_balance
after insert on public.stock_movements
for each row execute function public.apply_stock_movement();

alter table public.stores enable row level security;
alter table public.profiles enable row level security;
alter table public.store_memberships enable row level security;
alter table public.pos_devices enable row level security;
alter table public.products enable row level security;
alter table public.inventory_balances enable row level security;
alter table public.pos_sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.purchases enable row level security;
alter table public.purchase_items enable row level security;
alter table public.stock_movements enable row level security;
alter table public.restock_requests enable row level security;

grant select on public.stores to authenticated;
grant select, insert, update on public.profiles to authenticated;
grant select, insert, update, delete on public.store_memberships to authenticated;
grant select, insert, update on public.pos_devices to authenticated;
grant select, insert, update, delete on public.products to authenticated;
grant select on public.inventory_balances to authenticated;
grant select on public.pos_sales, public.sale_items, public.purchases, public.purchase_items, public.stock_movements to authenticated;
grant select, insert, update on public.restock_requests to authenticated;

create policy stores_read_for_members
on public.stores for select to authenticated
using (public.is_store_member(id));

create policy profiles_read_self
on public.profiles for select to authenticated
using (id = auth.uid());

create policy profiles_insert_self
on public.profiles for insert to authenticated
with check (id = auth.uid());

create policy profiles_update_self
on public.profiles for update to authenticated
using (id = auth.uid())
with check (id = auth.uid());

create policy memberships_read_self_or_managers
on public.store_memberships for select to authenticated
using (user_id = auth.uid() or public.can_manage_store(store_id));

create policy memberships_manage_by_owners
on public.store_memberships for all to authenticated
using (public.is_store_owner(store_id))
with check (public.is_store_owner(store_id));

create policy devices_read_for_members
on public.pos_devices for select to authenticated
using (public.is_store_member(store_id));

create policy devices_register_for_members
on public.pos_devices for insert to authenticated
with check (
  public.is_store_member(store_id)
  and owner_user_id = auth.uid()
);

create policy devices_update_owner_or_manager
on public.pos_devices for update to authenticated
using (owner_user_id = auth.uid() or public.can_manage_store(store_id))
with check (public.is_store_member(store_id));

create policy products_read_for_members
on public.products for select to authenticated
using (public.is_store_member(store_id));

create policy products_manage_by_managers
on public.products for all to authenticated
using (public.can_manage_store(store_id))
with check (public.can_manage_store(store_id));

create policy inventory_balances_read_for_members
on public.inventory_balances for select to authenticated
using (public.is_store_member(store_id));

create policy sales_read_for_members
on public.pos_sales for select to authenticated
using (public.is_store_member(store_id));

create policy sale_items_read_for_members
on public.sale_items for select to authenticated
using (public.is_store_member(store_id));

create policy purchases_read_for_members
on public.purchases for select to authenticated
using (public.is_store_member(store_id));

create policy purchase_items_read_for_members
on public.purchase_items for select to authenticated
using (public.is_store_member(store_id));

create policy stock_movements_read_for_members
on public.stock_movements for select to authenticated
using (public.is_store_member(store_id));

create policy restock_requests_read_for_members
on public.restock_requests for select to authenticated
using (public.is_store_member(store_id));

create policy restock_requests_create_for_members
on public.restock_requests for insert to authenticated
with check (
  public.is_store_member(store_id)
  and requested_by = auth.uid()
);

create policy restock_requests_update_by_managers
on public.restock_requests for update to authenticated
using (public.can_manage_store(store_id))
with check (public.can_manage_store(store_id));
