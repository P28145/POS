# KC Banabana POS

This static site is hosted with GitHub Pages. Supabase provides authentication
and PostgreSQL; GitHub is not the POS database.

## Deployment

The `Deploy POS to GitHub Pages` workflow publishes the login and POS application
files whenever a commit is pushed to `main`. It deliberately does not publish
the working drafts or inventory CSV in the project root.

After the first successful workflow run, the site URL is:

`https://p28145.github.io/POS/`

In Supabase Authentication URL Configuration, set the Site URL to that address
and allow the redirect URL pattern `https://p28145.github.io/POS/**`.

## Important

The Supabase publishable key in `supabase-config.js` is intended to be visible
in the browser. Never add a Supabase secret or `service_role` key to this repo.
Database access must remain protected by Supabase Row Level Security.

The POS currently displays demo sales and inventory and is not yet connected
to live product, stock, purchase, or sale data. Do not use it to record real
transactions until that integration is complete and verified.
