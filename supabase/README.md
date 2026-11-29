# Supabase database setup

## Where the data lives

- **Supabase PostgreSQL** is the live source of truth for products, stock, purchases, and sales.
- **GitHub** should contain the application source, this schema migration, and future migrations. It should not contain live POS records, database passwords, or a Supabase `service_role` key.
- The browser will use Supabase Auth and a publishable/anon key with row-level security (RLS). Never put a `service_role` key in browser code.

## Initial schema

The timestamped migrations define:

- stores, user profiles, roles, and memberships;
- products with integer-cent selling prices and last purchase cost per unit;
- purchase and purchase-item records;
- sales and immutable sale-item price/cost snapshots;
- stock movements and a balance updated from those movements;
- restock requests and POS device identity.
- authenticated, idempotent `sync_pos_sale` and `sync_purchase` RPCs for atomic transaction sync.

Prices are stored as integer cents to avoid floating-point currency rounding. Stock is a ledger of movements; the balance is derived from those movements. Offline transactions should use a UUID created on the register before saving locally, and reuse that UUID when syncing so retrying does not duplicate the sale. The chosen first deployment is one register per store. Negative stock is permitted in the schema so an offline sale is not discarded if a stock discrepancy is found during sync; discrepancies must be surfaced for reconciliation.

## Create the hosted database

1. Create a Supabase project and keep its database in Supabase, not in this GitHub repository.
2. In Supabase, open **SQL Editor** and run both migration files in timestamp order.
3. Create the first user in **Authentication → Users**.
4. Create the store and make that user its owner from the SQL Editor. Replace the sample values with your store name and the user UUID shown in Supabase:

   ```sql
   insert into public.stores (name)
   values ('KC Banabana Store')
   returning id;

   insert into public.store_memberships (store_id, user_id, role)
   values ('<store-uuid-from-step-4>', '<auth-user-uuid>', 'owner');
   ```

5. Add real products and opening stock only after checking the entries. The existing values in the standalone page are sample data and should not be imported as actual sales or accounting records.

## Configure sign-in

1. Copy the project URL and **publishable** key from the Supabase project settings into `../supabase-config.js`. That file is browser-visible: never put a `service_role` or secret key there.
2. Serve the site over HTTPS (or `localhost` during development). For a local-only preview, run `python3 -m http.server --bind 127.0.0.1 8000` in the project folder and open `http://localhost:8000`; opening the files directly with `file://` does not provide a valid Supabase web origin.
3. Add the deployed HTTPS origin to Supabase Auth's allowed redirect URLs. Keep public sign-up disabled; create staff accounts through the trusted Supabase dashboard, then add each user's store membership.
4. Require email confirmation and a strong password policy in Supabase Auth. Enable MFA for owner/manager accounts where available, and review Auth rate limits.

## Deploy the static website

The repository's GitHub Actions workflow publishes the login and POS files to
GitHub Pages. After the first successful deployment, add the Pages site URL to
the Supabase Auth Site URL and allowed redirect URLs as described in the
repository's top-level `README.md`.

The login uses Supabase email/password Auth, keeps the browser session in `sessionStorage`, and checks that the account belongs to exactly one store before opening the POS. Store membership is checked again by the POS, and database access must continue to rely on RLS and the authenticated RPCs—not on hiding pages in JavaScript. Keep the Supabase publishable key public; never expose a database password or secret/service-role key.

`index.html` is the session-checking entry point, `login.html` is the sign-in page, and `pos.html` is the POS workspace. The POS checks the session and store membership even when opened directly.

## Offline POS design

The browser must keep a local IndexedDB cache of products and an outbox of pending sales/purchases. A sale is completed locally first, then synced when connectivity returns. Call `sync_pos_sale` or `sync_purchase` with client-generated UUIDs; each RPC checks store membership and the registered device, and writes the transaction, line snapshots, and stock movements atomically. Retrying the same transaction ID is safe. Do not write sales, purchases, or stock movements as several independent browser requests. The movement trigger updates the shared stock balance.

The login is connected to Supabase Auth once configured, but the POS is still a standalone HTML demo and its displayed sales/inventory values are **not yet connected** to this database. The next integration work is to add authenticated product/stock loading, the IndexedDB outbox and sync-status UI, and a stock-adjustment RPC. A client-side login gate does not protect static demo data from someone who can inspect the page; RLS protects live database rows. Deploy the site over HTTPS; the app currently loads Tailwind and some assets from external URLs, so those assets also need to be cached or bundled for a useful offline screen.

## Applying future changes

Add a new, timestamped SQL file under `supabase/migrations/` for each schema change. Keep credentials and real store data out of migration files and GitHub commits.
