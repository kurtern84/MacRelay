# MacRelay

MacRelay er en klassisk IRC-klient for macOS, med en native companion-app for iPhone og iPad, bygget i Swift og SwiftUI.

Målet er en enkel, rask og helt native Mac-opplevelse som gjenskaper følelsen av tradisjonelle IRC-klienter – uten et Discord-lignende grensesnitt eller tunge rammeverk.

MacRelay fokuserer på moderne IRCv3-støtte, sømløs ZNC-integrasjon og klienter som føles hjemme på både macOS og iOS.

**MacRelay 1.2 · bygg 3** · macOS 14+ · iOS og iPadOS 17+

[Last ned MacRelay.dmg](https://github.com/kurtern84/MacRelay/releases/download/v1.2/MacRelay.dmg) · [Utgivelsesnotater](docs/RELEASE-1.2.md) · [MacRelay hos Varion](https://varion.no/macrelay)

Mac-appen og diskbildet er signert med Developer ID Application. Apple har notarisert diskbildet, og notariseringsbilletten følger med. Gatekeeper har godkjent både appen og diskbildet på Mac.

SHA-256 for `MacRelay.dmg` (1.2, bygg 3)

```text
6db9fa351323dd81ba6409094755c1a1580a04ed36a748f622fedf4814e6c60a
```

![MacRelay kanalvisning](docs/screenshots/main-chat.png)

---

# Hvorfor MacRelay?

MacRelay er laget for brukere som ønsker en moderne, native IRC-klient uten å gi slipp på den klassiske IRC-opplevelsen.

Fokus er på:

- Native SwiftUI-grensesnitt
- Moderne IRCv3-støtte
- Sømløs ZNC-integrasjon
- Lokal historikk og logging
- Rask oppstart
- Ingen Electron
- Ingen abonnement
- Native macOS-app og egen iOS companion-app

---

# Nøkkelfunksjoner

- IRC over vanlig TCP eller TLS
- Favorittservere og flere serverprofiler
- Automatisk tilkobling og kanal-join
- IRC PASS for ZNC og passordbeskyttede IRC-servere via TLS
- Automatisk ZNC-gjenkjenning
- Automatisk IRCv3 capability-forhandling
- ZNC-playback med nøyaktig `server-time`
- Automatisk deduplisering av replayede meldinger
- Sømløs bruk av flere MacRelay-klienter mot samme ZNC-instans
- Automatisk forsøk på gjenoppkobling etter macOS-dvale og midlertidige nettverksbrudd
- Automatisk Away basert på systemets inaktivitetstid
- Fast Away ved tilkobling (valgfritt)
- Alternativt nick
- Eget NickServ-passord i nøkkelringen
- Kanal-topic
- Klassisk brukerstatus (`@`, `%`, `+`)
- Sortert brukerliste
- Private samtaler
- WHOIS
- Ignoreringsliste
- Diskré markering av uleste meldinger og omtaler
- Valgfri native menylinjemodus med tilkoblingsstatus og uleste samtaler
- Valgfritt skjult Dock-ikon, kjøring etter lukket hovedvindu og oppstart ved innlogging
- Native macOS-varsler
- Valgfri IRC-varsellyd
- Lokal UTF-8-logging av kanaler og private samtaler
- Lokal kanalhistorikk
- Diskrete markeringer for ny økt og reconnect
- Automatisk gjenoppretting av:
  - server
  - åpne kanaler
  - private samtaler
  - aktiv samtale
- Registrering av innkommende DCC SEND-tilbud

---

# Nytt i 1.2

- Lagrede passord krever TLS og knyttes til riktig profil og server. For selvsignerte sertifikater må du bekrefte et kontrollert SHA-256-fingeravtrykk.
- Klienten avviser ugyldige IRC-linjer, begrenser mottaksbufferen og forkaster forsinkede hendelser fra tidligere forbindelser. Rå IRC-linjer skrives ikke lenger til feilsøkingskonsollen.
- Profilene holder samtaler, historikk og ventende kanalvalg adskilt. Avbryt forkaster endringer i serverinnstillingene. iCloud lagrer revisjoner per profil.
- ZNC-avspilling bruker meldings-ID og fullstendige tidsstempler for å skille meldinger. Klienten gjenbruker tidsformatering og sorterer brukerlisten én gang per kombinert modusendring.
- iOS samler historikkendringer før skriving til beskyttede filer. Mac skriver nye logger på en egen kø. Begge appene inkluderer et [personvernmanifest](PrivacyInfo.xcprivacy).

---

# Installere på Mac

1. Velg versjon 1.2 (bygg 3) på [Varion](https://varion.no/macrelay) eller i [GitHub Releases](https://github.com/kurtern84/MacRelay/releases). Last ned `MacRelay.dmg` for macOS.
2. Kontroller filen før du åpner den. Kjør `shasum -a 256 ~/Downloads/MacRelay.dmg` i Terminal og sammenlign alle 64 tegn med kontrollsummen for samme utgivelse. Filen kan ha et annet navn hvis du har lastet den ned flere ganger.
3. Avslutt MacRelay og ta vare på den tidligere appen og lokale data før oppgradering. Åpne DMG-filen, dra **MacRelay** til **Programmer** og løs ut diskbildet.
4. Start **MacRelay** fra Programmer. Stopp hvis kontrollsummen avviker eller macOS avviser appen. Sjekk utgivelsens signeringsinformasjon før du går videre.
5. Ved oppgradering fra en profil med sertifikatunntak følger du veiledningen for [ZNC](#znc) før du kobler til.

---

# ZNC

MacRelay har innebygget støtte for ZNC.

Bruk feltet **IRC PASS (valgfritt)** med formatet:

```text
bruker/nettverk:passord
```

I 1.2 lagres IRC PASS og NickServ-passord samlet i nøkkelringen, bundet til profil, vert, port, TLS og eventuelt sertifikat. Lagrede passord krever TLS. Ved første bruk av eldre profiler må du kontrollere serveren før du bekrefter overføring av passord. Et tidligere sertifikatunntak krever vanlig systemtillit eller et uavhengig bekreftet SHA-256-fingeravtrykk av serverens sertifikat. Ved bytte av serveradresse, port eller TLS opprettes en egen profil uten de gamle passordene.

For selvsignert TLS må du få SHA-256 for sertifikatet direkte fra serveransvarlig via en uavhengig kanal. Kontroller vert og port, lim inn fingeravtrykket under **Bruk TLS**, bekreft bruk av de lagrede passordene, lagre og velg **Koble til**. Kontroller fingeravtrykket på nytt hvis sertifikatet endres. Med et vanlig, offentlig betrodd sertifikat lar du feltet stå tomt.

MacRelay oppdager ZNC automatisk gjennom dokumenterte IRCv3-capabilities.

Ingen egen «ZNC-modus» trenger å aktiveres.

Når ZNC tilbyr relevante capabilities aktiveres automatisk:

- `server-time`
- `echo-message`
- `znc.in/self-message`

Dette gir:

- korrekte tidsstempler på playback
- deduplisering av meldinger
- egne meldinger sendt fra andre MacRelay-klienter
- sømløs bruk av flere Mac-er

For å bruke flere MacRelay-installasjoner samtidig må ZNC-brukeren ha **MultiClients** aktivert.

Da kan flere Mac-er dele den samme IRC-tilkoblingen uten å ende opp med alternativt nick.

MacRelay kobler kun klientvinduet fra. Selve IRC-økten holdes levende av ZNC.

---

# Skjermbilder

## Kanalvisning

![MacRelay kanalvisning](docs/screenshots/main-chat.png)

## Native IRC-meny

![MacRelay IRC-meny](docs/screenshots/irc-menu.png)

## Server og identitet

| Server | Identitet |
| --- | --- |
| ![Server](docs/screenshots/server-settings.png) | ![Identitet](docs/screenshots/identity-settings.png) |

## Logging og varsling

![Logging](docs/screenshots/logging-settings.png)

## Menylinjestatus

![MacRelay menylinjestatus](docs/screenshots/menu-bar-status.png)

## iPhone og iPad

| Samtaleliste | Kanalvisning |
| --- | --- |
| ![MacRelay på iPhone](docs/screenshots/ios-overview-blurred.png) | ![Kanalvisning på iPhone](docs/screenshots/ios-channel-blurred.png) |

Samtaleinnholdet i iOS-skjermbildene er anonymisert.

---

# Installere på iPhone og iPad

iOS-appen bygges fra kildekoden med ditt eget Apple Developer-team. DMG-filen inneholder bare Mac-appen.

1. Installer Xcode på en Mac. Klon [prosjektet](https://github.com/kurtern84/MacRelay) og åpne `MacRelay.xcodeproj`.
2. Legg til din egen Apple-konto i **Xcode → Settings → Accounts**. Velg prosjektet, deretter målet **MacRelayiOS → Signing & Capabilities**. Velg ditt eget team og **Automatically manage signing**.
3. Velg en unik **Bundle Identifier** som teamet ditt kontrollerer, for eksempel `com.example.minirc.ios` med ditt eget domenenavn. Kontroller at teamet og profilen støtter **iCloud → Key-value storage** og **Keychain Sharing**. Se [Apples oversikt over tilgjengelige rettigheter](https://developer.apple.com/help/account/reference/supported-capabilities-ios/).
4. Tilpass iCloud-identifikatoren og nøkkelringgruppen i [iOS-rettighetene](MacRelayiOS/MacRelayiOS.entitlements) til egne identifikatorer. Behold prefiksene `$(TeamIdentifierPrefix)` og `$(AppIdentifierPrefix)`. For deling med egen Mac-app må samme team, iCloud-lager og nøkkelringgruppe brukes i [Mac-rettighetene](MacRelay/MacRelay.entitlements). Et eget team gir separate data og har ikke tilgang til utgiverens grupper.
5. Koble til en iPhone eller iPad, godkjenn sammenkoblingen og aktiver utviklermodus hvis iOS ber om det. Velg **MacRelayiOS** som scheme og enheten som mål. Trykk **⌘R**. Xcode bygger, installerer og starter appen. Du kan også velge en iOS-simulator for lokal testing.

Ved spørsmål om signering, se [Apples veiledning for egne enheter](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices). Behold samme team og identifikatorer ved oppgradering for å bevare tilgang til lokale data.

På en kompakt iPhone åpnes brukerlisten med brukerknappen. På brede iPhone-skjermer med regulær høyde og bredde vises den ved siden av chatten. iPad bruker delt visning.

---

# Bygge og teste fra kildekode

For macOS velger du **MacRelay** og **My Mac** i Xcode, konfigurerer eget team og egne identifikatorer som beskrevet over og trykker **⌘R**. For iPhone og iPad velger du **MacRelayiOS**. Begge mål bygger `MacRelayCore` automatisk.

Kjør kjernetestene fra prosjektmappen på en Mac med Xcode valgt som utviklerverktøy.

```sh
swift test --package-path MacRelayCore
```

Testene dekker blant annet IRC-parsing, TLS-krav, profilbinding, historikk, deduplisering og synkroniseringskonflikter. De bruker syntetiske data.

Kjør `bash Tests/regression.sh` på macOS med Xcode, Python 3 og OpenSSL for å teste lokale TCP- og TLS-forbindelser, gjenoppkobling og profilisolasjon. Testene bruker isolerte lagre og en midlertidig sertifikatnøkkel. Bruk `bash Tests/regression.sh tsan` for å kjøre med Thread Sanitizer.

---

# IRC-kommandoer

MacRelay støtter blant annet:

```text
/join #kanal
/part [melding]
/msg nick melding
/query nick
/me handling
/nick nyttnick
/whois nick
/ignore nick
/unignore nick
/quote RAW IRC-LINJE
/quit [melding]
```

---

# Logger

I 1.2 ligger Mac-logger i appens Application Support under `MacRelay/ProfileLogs/<profil-ID>`. Tidligere logger i `MacRelay/Logs` beholdes og kan åpnes fra loggmappen. De kobles ikke automatisk til en profil, fordi flere profiler kan ha brukt samme navn.

iOS bruker beskyttede historikkfiler i appens Application Support. Deaktivering stanser ny lagring. Eksisterende historikk beholdes. Ved bekreftet sletting av en profil fjernes den tilhørende lokale profilhistorikken på enheten som utfører slettingen.

---

# Kjente begrensninger

- DCC SEND-tilbud oppdages og vises, men direkte filoverføring er foreløpig ikke implementert.
- Én aktiv IRC-server om gangen. Flere serverprofiler støttes, men bare én servertilkobling kan være aktiv samtidig.
- På iOS kobler appen fra i bakgrunnen og prøver å gjenoppta forbindelsen når du kommer tilbake. Lokale varsler for omtaler krever at klienten er tilkoblet. Historikk fra fraværet avhenger av serverens avspilling.
- Profiler og passord kan synkroniseres via iCloud og nøkkelringen. Samtalehistorikk lagres lokalt.

---

# Kildekode

[MacRelay på GitHub](https://github.com/kurtern84/MacRelay) inneholder begge appene og den delte Swift-pakken MacRelayCore.
