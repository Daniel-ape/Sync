# Spola

App för iPhone och iPad (iOS 16+) som samlar filmer och serier och spelar dem från källor du själv lägger till.
Läser provider-paket i Synclers öppna format (Express och Kosmos) och Stremio-tillägg. Fristående projekt utan koppling till Syncler.

## Få en IPA utan Mac
1. Koden pushas till GitHub, även mappen `.github`.
2. Öppna **Actions → Bygg IPA** och vänta tills bygget är grönt.
3. Ladda ner **Spola**, packa upp och installera `Spola.ipa` med Sideloadly. **Skarmbilder** visar appen i simulatorn.

## Delar
- `App/UI` skärmar och spelare (VLC för MKV med mera, Apples spelare för AirPlay)
- `App/Core` katalog, källval, debrid, Trakt, bibliotek och paket
- `engine` JavaScript-motorn för paketen
- `Tests` logiktest för kärnan

## Stöds inte
- Paket som kräver Synclers signerade `jwtToken`. Den lämnas tom.
- Kosmos-paket från före `providerPackage`-formatet.

VLCKit (LGPL 2.1) hämtas vid bygget.
