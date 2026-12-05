# Meråker Casino

Felles webapp for sju deltakere og to administratorer. Appen bruker Supabase for innlogging, lagring og tilgangskontroll.

## Test på egen maskin

1. Installer Node.js 20 eller nyere.
2. Kjør `npm install`.
3. Kopier `.env.example` til `.env` og fyll inn Supabase Project URL og den offentlige publishable/anon-nøkkelen.
4. Kjør `npm run dev` og åpne adressen Vite viser.

## Tilgang for Kristian og Daniel fra hver sin plass

For at begge skal kunne åpne appen samtidig, må byggesettet publiseres på en HTTPS-adresse (for eksempel Vercel). Sett `VITE_SUPABASE_URL` og `VITE_SUPABASE_ANON_KEY` som prosjektvariabler før publisering. Legg deretter den publiserte adressen inn i Supabase Authentication → URL Configuration → Redirect URLs.

Administratorene skriver inn sin registrerte e-postadresse uten passord eller lenke. Dette bekrefter ikke at personen eier innboksen; den som kjenner adressen kan åpne administratorvisningen. Deltakerne velger navnet sitt uten PIN, og identiteten bindes til den første enheten de bruker. Anonymous Sign-Ins må være aktivert. Administratorene kan nullstille en enhetskobling under Administrasjon → Enheter hvis noen bytter telefon. Deltakere kan velge hverandres navn, så dette er en enkel tillitsbasert innlogging for privat bruk.

## Database

`schema.sql` er grunnoppsettet for en tom database. Kjør deretter `migrations/2026-11-24-betting.sql` for bettingfunksjoner og oppgavene. Den ferdige deltakerlisten er Adrian, Magnus, Andreas, Petter W, Petter S, Edvard og Bendik. Nye spillere får 150 startmynter. `migrations/2026-11-25-remove-eivind.sql` fjerner Eivind og tilknyttede testposter fra en database som allerede hadde seedet åtte deltakere. Kjør `migrations/2026-11-26-name-login.sql` for deltakerinnlogging med navnevalg uten PIN, og `migrations/2026-11-26-email-only-admin.sql` for administratorinnlogging med e-post alene.

## Spillregler i appen

- Hver deltaker kan satse maks 20 mynter samlet per konkurranse.
- Deltakere ser egen saldo og egne bets. Kristian og Daniel, som administratorer, ser alles saldoer og bets.
- Oppgavetekst og odds holdes skjult til administrator åpner aktiviteten.
- Bettingpremier rundes til nærmeste hele mynt; hvert medlem av vinnerlaget får hele lagpremien.
- Oppgaver kan endres og odds og premier settes før betting åpnes. Gruppene settes av administratorene.
- Noen odds står blanke fordi de ikke ble oppgitt; fyll dem inn før konkurransen åpnes.

Bruk bare Supabase sin offentlige nøkkel i nettappen. `service_role`-nøkkelen må aldri legges i klienten eller i GitHub.
