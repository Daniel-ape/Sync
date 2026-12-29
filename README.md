# Sync

App för iPhone och iPad (iOS 16+) som samlar filmer och serier och spelar dem från källor du själv lägger till.
Källorna kommer från Stremio-tillägg (addons) och din egen molntjänst.

## Få en IPA utan Mac
1. Koden pushas till GitHub, även mappen `.github`.
2. Öppna **Actions → Bygg IPA** och vänta tills bygget är grönt.
3. Ladda ner **Sync**, packa upp och installera `Sync.ipa` med Sideloadly. **Skarmbilder** visar appen i simulatorn.

## Delar
- `App/UI` skärmar och spelare (VLC för MKV med mera, Apples spelare för AirPlay)
- `App/Core` katalog, källval, debrid, Trakt och bibliotek
- `Tests` logiktest för kärnan

VLCKit (LGPL 2.1) hämtas vid bygget.
