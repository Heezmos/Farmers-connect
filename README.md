# Farmers Connect

Farmers Connect is an independent agricultural operations and marketplace application by Ecofarms Limited.

## Development

- Install dependencies: `npm install`
- Start locally: `npm run dev`
- Build for production: `npm run build`
- Preview production build: `npm run preview`

## Environment variables

Configure these in the deployment environment:

- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_PUBLISHABLE_KEY`

The application uses the DVL Projects Supabase backend (project ref `dadjxxjqqprzlroltpra`, region `eu-west-2`). The public publishable key is intended for browser use. Never add a service-role key or other secret to a `VITE_*` variable.

## Shared Ecofarms integration

The Ecofarms public website remains a separate application. It can link to this app through the Farmers Connect button and continues to use the existing public marketplace and inquiry RPCs. The applications share the existing Supabase backend; this repository does not create a duplicate backend.

## Operational notes

- Supabase authentication and organization onboarding are implemented.
- Organization-scoped farm, farmer, production, harvest, marketplace, buyer-demand, order, fulfillment and AI-context modules are present.
- The first organization must be registered before operational listings and orders can be created.
- Payment entries record payment information only; they do not process money.
- No outbound SMS/email provider is configured.
- Test real organization workflows before describing the service as fully operational.
