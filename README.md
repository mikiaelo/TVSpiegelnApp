# TV Spiegeln – iPhone-Bildschirm auf dem Philips 55OLED707/12

Spiegelt den Bildschirm deines iPhone 15 (iOS 17 bis iOS 27) über **Google Cast** auf den Fernseher.
Der Philips 55OLED707/12 läuft mit Android TV und hat **Chromecast built-in**, deshalb muss auf dem TV
nichts installiert werden. Die App nutzt den Standard-Empfänger von Google Cast, der auf jedem Chromecast vorhanden ist.

## So funktioniert es

```
iPhone                                              Philips TV (Chromecast)
┌─────────────────────────────┐                     ┌──────────────────────┐
│ Broadcast-Extension         │  HTTP (WLAN)        │ Default Media        │
│  ReplayKit → H.264 → HLS    │ ──────────────────▶ │ Receiver spielt      │
│  Mini-Webserver :8080       │   live.m3u8 + .m4s  │ den Live-Stream      │
└─────────────────────────────┘                     └──────────────────────┘
┌─────────────────────────────┐   Google Cast       ▲
│ App: TV wählen, Stream an   │ ────────────────────┘
│ den TV senden               │
└─────────────────────────────┘
```

## Was du brauchst

* einen **Mac** mit **Xcode** (aktuelle Version, damit iOS 27 unterstützt wird)
* eine **Apple-ID** (eine kostenlose reicht; die App läuft dann 7 Tage und muss danach neu installiert werden. Mit dem bezahlten Developer Program (99 €/Jahr) läuft sie 1 Jahr.)
* [XcodeGen](https://github.com/yonaskolb/XcodeGen) und [CocoaPods](https://cocoapods.org):
  ```bash
  brew install xcodegen cocoapods
  ```

## Installation

1. Diesen Ordner auf den Mac kopieren und im Terminal öffnen.
2. In `project.yml` die Bundle-IDs `de.meinname…` durch etwas Eigenes ersetzen
   (die Extension muss `<App-ID>.broadcast` heißen).
3. Projekt erzeugen und Google-Cast-SDK installieren:
   ```bash
   xcodegen generate
   pod install
   open TVSpiegeln.xcworkspace      # wichtig: .xcworkspace, nicht .xcodeproj
   ```
4. In Xcode bei **beiden Targets** (TVSpiegeln und TVSpiegelnBroadcast) unter
   *Signing & Capabilities* dein Team auswählen.
5. iPhone per Kabel anschließen. Am iPhone unter *Einstellungen → Datenschutz & Sicherheit → Entwicklermodus*
   den Entwicklermodus aktivieren. Dann in Xcode das iPhone als Ziel wählen und auf ▶ klicken.
6. Bei einer kostenlosen Apple-ID: am iPhone unter *Einstellungen → Allgemein → VPN & Geräteverwaltung*
   dem Entwickler vertrauen.

## Benutzung

1. Fernseher einschalten. iPhone und TV müssen im **selben WLAN** sein.
2. App **TV Spiegeln** öffnen und den Zugriff auf das **lokale Netzwerk erlauben**.
3. **„TV suchen“** antippen und den Philips-Fernseher wählen.
4. **„Übertragung starten“** antippen, dann **„Übertragung starten“** im System-Dialog bestätigen.
5. Nach etwa 3 Sekunden erscheint dein Bildschirm auf dem TV. Jetzt kannst du jede beliebige App öffnen.
6. Zum Beenden auf die rote Statusleiste bzw. in der Kontrollzentrale auf die Bildschirmaufnahme tippen.

Tipp: Die Bildschirmaufnahme lässt sich auch direkt aus der **Kontrollzentrale** starten:
Bildschirmaufnahme-Symbol lange drücken und „TV Spiegeln“ wählen.

## Gut zu wissen / Grenzen

* **Verzögerung von etwa 2 bis 4 Sekunden.** Das liegt am Live-Stream-Format (HLS), das der Standard-Cast-Empfänger
  versteht. Für Fotos, Videos, Präsentationen und Surfen passt das, für schnelle Spiele nicht.
* **Kein Ton** in dieser Version. Bei Videos gilt: Am besten den Ton über das iPhone oder Bluetooth abspielen.
* Geschützte Inhalte (Netflix, Disney+, Apple TV+ usw.) erscheinen bei jeder Bildschirmaufnahme **schwarz**. Das ist eine iOS-Sperre.
  Solche Apps haben meist einen eigenen Cast-Knopf.
* Wenn das iPhone gesperrt wird, stoppt iOS die Übertragung. Eventuell *Automatische Sperre* hochsetzen.
* Hochformat-Inhalte erscheinen mittig mit schwarzen Rändern. Querformat-Videos und -Apps füllen den TV.
* Stürzt die Übertragung sofort ab (iOS gibt Extensions nur ca. 50 MB Speicher), in
  `Broadcast/StreamConfig.swift` die Auflösung auf `1280 × 720` und die Bitrate auf `3_000_000` senken.

## Fehlerbehebung

| Problem | Lösung |
|---|---|
| TV wird nicht gefunden | Selbes WLAN? Lokales Netzwerk erlaubt (*Einstellungen → Datenschutz → Lokales Netzwerk*)? TV-Einstellung „Chromecast built-in“ aktiv? Kein Gast-WLAN bzw. keine „Client-Isolation“ im Router. |
| TV zeigt nur das Cast-Symbol / Fehler | VPN am iPhone ausschalten. Router-Firewall darf Port 8080 im WLAN nicht blockieren. In der App auf „Erneut an TV senden“ tippen. |
| „Übertragung starten“ zeigt die App nicht an | Bundle-ID der Extension muss exakt `<App-Bundle-ID>.broadcast` sein. App neu installieren. |

## Projektstruktur

```
App/            iPhone-App (SwiftUI): TV-Auswahl, Steuerung, Google Cast
Broadcast/      Broadcast-Upload-Extension: Aufnahme, H.264/HLS-Kodierung, HTTP-Server
Config/         Info.plist-Dateien
project.yml     XcodeGen-Projektdefinition
Podfile         Google Cast SDK
```

## Alternative ohne eigene App

Wenn du lieber gar nichts programmieren möchtest: Im Google Play Store des Fernsehers gibt es Apps wie
**AirScreen**, die AirPlay auf dem TV nachrüsten. Dann geht das Spiegeln direkt über *Kontrollzentrale → Bildschirmsynchronisierung*,
ganz ohne eigene iPhone-App.
