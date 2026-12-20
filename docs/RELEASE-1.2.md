# MacRelay 1.2 (bygg 3)

Denne sikkerhetsutgivelsen forbedrer håndteringen av lagrede passord, sertifikater og lokal historikk. Mac-appen er bygget for Apple Silicon og Intel og krever macOS 14 eller nyere.

## Før du oppgraderer

Ta vare på tidligere app og lokale data. Bruker du et selvsignert sertifikat, må du hente SHA-256-fingeravtrykket fra serveransvarlig gjennom en uavhengig kanal. Kontroller vert og port før du bekrefter bruk av eldre passord i serverinnstillingene. Vanlige, betrodde sertifikater krever ingen manuell binding.

## Endringer

- Lagrede passord krever TLS og følger riktig serverprofil. Nye serveradresser får en separat profil.
- Klienten avviser ugyldige linjer og begrenser mottaksbufferen. Hendelser fra en avsluttet forbindelse påvirker ikke neste tilkobling.
- Profilsynkronisering bruker egne revisjoner per profil. Avbrutt redigering beholder gjeldende innstillinger.
- ZNC-avspilling skiller meldinger med meldings-ID og fullstendig tid. Indeksering, samlet historikkskriving og færre sorteringer reduserer arbeid ved stor avspilling.
- Tidligere Mac-logger beholdes i den gamle loggmappen. Ny historikk lagres separat for hver profil.
- Kildekoden inkluderer iPhone- og iPad-appen, MacRelayCore, tester og personvernmanifest. Bygg iOS-appen med eget team i Xcode.

Se [installasjonsveiledningen](https://github.com/kurtern84/MacRelay#installere-på-mac) for kontroll av nedlastingen og oppgradering.

## Signering og kontrollsum

Mac-appen og diskbildet er signert med Developer ID Application. Apple har notarisert diskbildet, og notariseringsbilletten følger med. Gatekeeper har godkjent både appen og diskbildet på Mac.

SHA-256 for `MacRelay.dmg` (1.2, bygg 3)

```text
6db9fa351323dd81ba6409094755c1a1580a04ed36a748f622fedf4814e6c60a
```

[MacRelay hos Varion](https://varion.no/macrelay) og denne utgivelsen distribuerer samme diskbilde.
