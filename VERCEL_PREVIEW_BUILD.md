# Vercel Preview build

Set the Vercel project **Build Command** to `npm run build` and **Output Directory** to `dist`. The project root should remain the repository root. No install command or additional package is required.

In Vercel, add these variables to the **Preview** environment only:

- `SUPABASE_URL` = `https://hysbhtdjasgpcieutyeg.supabase.co`
- `SUPABASE_PUBLISHABLE_KEY` = the public publishable/anon key for that test project

The build fails if either variable is missing, if the URL differs from the authorized test project, or if the key is recognized as a secret/service-role key. The build writes `dist/fk-supabase-config.js`, then deploys the complete `index.html` and `assets/` tree from `dist`. The browser config contains only `url` and `anonKey`. Keep database credentials, CA certificates, and service-role keys out of these variables.

After changing Preview variables or build settings, start a **Preview** deployment from the intended branch/commit. Do not set Production variables for this build.
