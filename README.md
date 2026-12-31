# Dragonwilds Exchange — full-stack starter

A private, responsive trading marketplace for a RuneScape: Dragonwilds community. This project replaces the earlier browser-only demo with a Next.js application backed by Supabase.

## Included

- Discord OAuth sign-in through Supabase Auth
- Invitation-code registration and administrator approval
- Private marketplace listings shared between approved members
- Player-to-player offers and counteroffers
- Accept / reject workflow; accepting locks the listing to one agreed trade
- Grand Exchange meetup guidance and two-sided completion confirmation
- In-app notifications for received offers, counteroffers, acceptances, and completion
- Admin dashboard for member approval and invite-code creation
- PostgreSQL schema, functions, indexes, and Row Level Security policies
- Responsive dark fantasy / gold styling

## Requirements

- Node.js 20.9 or newer
- A Supabase project
- A Discord application for OAuth
- A Vercel account (or another Next.js host) for deployment

## 1. Create the Supabase project

1. Create a project at https://supabase.com/dashboard.
2. Open **Project Settings → API** and copy the Project URL and anon/publishable key.
3. In the Supabase SQL Editor, run `supabase/migrations/202612300001_initial_schema.sql`.
4. In **Authentication → URL Configuration**, set your Site URL and add these redirect URLs:
   - `http://localhost:3000/auth/callback`
   - `https://YOUR-DOMAIN/auth/callback`

## 2. Configure Discord OAuth

1. Create an application in the Discord Developer Portal: https://discord.com/developers/applications.
2. Under **OAuth2**, copy the Client ID and create/copy a Client Secret.
3. In Supabase, open **Authentication → Providers → Discord**, enable Discord, and enter the Client ID and Client Secret.
4. Copy the Supabase callback URL shown in that provider panel (it normally looks like `https://YOUR-PROJECT.supabase.co/auth/v1/callback`) into the Discord application's OAuth2 redirect URLs.
5. Save the provider configuration.

Discord server/guild membership verification is intentionally not enabled in this build. It can be added later without changing the marketplace login flow.

## 3. Configure the app

```bash
cp .env.example .env.local
```

Set:

```env
NEXT_PUBLIC_SUPABASE_URL=https://YOUR_PROJECT.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
NEXT_PUBLIC_SITE_URL=http://localhost:3000
```

Do not put a Supabase service-role key or Discord client secret in `NEXT_PUBLIC_*` variables or browser code. The OAuth client secret belongs in the Supabase provider settings.

## 4. Bootstrap the first administrator

The database intentionally does not grant administrator privileges automatically. First:

1. Sign in to the app with the Discord account you want to own the marketplace.
2. In Supabase **Authentication → Users**, copy that user's UUID.
3. In SQL Editor, run the following, replacing the UUID:

```sql
update public.profiles
set role = 'admin', status = 'approved', username = 'ServerAdmin', updated_at = now()
where id = 'PASTE-YOUR-AUTH-USER-UUID-HERE';
```

4. Sign out and back in, then open `/admin`.
5. Create one or more invite codes in the admin dashboard and share them with your community.

New players sign in with Discord, enter an invite code and in-game username, then wait for administrator approval.

## 5. Run locally

```bash
npm install
npm run dev
```

Open http://localhost:3000.

Before deploying, run:

```bash
npm run build
```

## 6. Deploy

1. Push this folder to a private Git repository.
2. Import the repository into Vercel.
3. Add the same three environment variables in Vercel project settings, changing `NEXT_PUBLIC_SITE_URL` to the production URL.
4. Add the production `/auth/callback` URL to Supabase Auth's allowed redirect URLs.
5. Deploy.

## Security model

- The marketplace is private: only approved authenticated members can read listings and offers.
- RLS is enabled on every application table.
- Membership and admin decisions are checked in the database, not just hidden in the UI.
- Invite redemption is atomic and checks usage limits under a row lock.
- Offer acceptance and counteroffers use database functions to prevent a listing from being accepted twice.
- The app never stores or transfers in-game items. Players meet and complete the trade inside the game.

## Notes / production checklist

- Discord OAuth must be configured in Supabase before login can work.
- The first administrator must be bootstrapped with the SQL above.
- Guild membership verification is a later optional integration; `DISCORD_GUILD_ID` and `DISCORD_BOT_TOKEN` are placeholders only and are not read by this version.
- In-app notification rows are created in the database. Supabase Realtime push subscriptions, email delivery, and Discord bot messages are not enabled in this initial full-stack build.
- Add your community's privacy policy, terms, moderation rules, backup schedule, and abuse-report handling before opening registration broadly.


## Owner listing controls (added in update 202612300002)

To enable **My listings**, **Take down**, and **Restore listing** on an already-connected Supabase project:

1. In Supabase, open **SQL Editor** and create a new query.
2. Copy and run `supabase/migrations/202612300002_owner_listing_controls.sql`.
3. Restart the local website (`Ctrl+C`, then `npm run dev`).
4. Open **My listings** from the top navigation.

Taking down a listing changes its status to `cancelled`; it is hidden from the public Marketplace but remains in the database. The owner can restore it later. Listings with an agreed or completed trade cannot be taken down or restored through these controls.
