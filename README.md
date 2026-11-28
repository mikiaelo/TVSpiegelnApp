# TV Spiegeln 2.0: iPhone → Philips 55OLED707/12 mit Ton und geringer Verzögerung

Zwei Apps, die direkt miteinander sprechen:

* **iPhone-App** nimmt Bildschirm und Ton auf, kodiert das Bild mit dem Hardware-Encoder (H.264)
  und schickt beides sofort per WLAN an den Fernseher.
* **Fernseher-App** (Android TV) empfängt den Strom und zeigt jedes Bild sofort an.
  Der Ton läuft mit kleinem Puffer.

Erwartete Verzögerung: etwa **0,2 bis 0,4 Sekunden** (abhängig vom WLAN).

```
iPhone (Broadcast-Extension)                     Philips TV (App „TV Spiegeln“)
 Bildschirm → drehen/skalieren → H.264 ──┐        ┌─→ Hardware-Decoder → Bild
 App-Ton → PCM 16 Bit ───────────────────┴─ TCP ──┴─→ AudioTrack → Ton
            findet den TV automatisch per Bonjour (_tvspiegeln._tcp)
```

## Ordner

```
App/, Broadcast/, Config/, project.yml   iPhone-App (wird von GitHub auf einem Mac gebaut)
tv-app/                                  Fernseher-App (Android, wird von GitHub gebaut)
.github/workflows/build.yml              baut beide Apps
```

## Bauen (GitHub)

1. In `project.yml` `meinname` an allen 3 Stellen **genauso wie in der alten Version** ersetzen.
   Dann ersetzt Sideloadly die alte App, statt eine zweite anzulegen.
2. Alles in ein **neues** GitHub-Repository hochladen. Danach `.github/workflows/build.yml` von Hand anlegen
   (Add file → Create new file) und den Inhalt hineinkopieren.
3. Unter **Actions** laufen zwei Jobs. Unten im Lauf gibt es zwei Downloads:
   * **TVSpiegeln-iPhone**: enthält `TVSpiegeln.ipa`, die mit Sideloadly aufs iPhone kommt
   * **TVSpiegeln-Fernseher**: enthält `TVSpiegeln-TV.apk` für den Fernseher

## Fernseher-App installieren (per USB-Stick)

1. `TVSpiegeln-TV.apk` auf einen USB-Stick kopieren (FAT32 oder exFAT).
2. Am Fernseher im **Google Play Store** einen Dateimanager installieren, z. B. **„X-plore File Manager“** oder „File Commander“.
3. USB-Stick in den Fernseher stecken, im Dateimanager die APK öffnen.
4. Der Fernseher fragt nach **„Unbekannte Apps installieren“**. Für den Dateimanager **erlauben**, zurück, nochmals öffnen, **Installieren**.
   (Alternativ: *Einstellungen → Geräteeinstellungen → Sicherheit & Einschränkungen → Unbekannte Quellen*.)
5. „TV Spiegeln“ erscheint bei den Apps des Fernsehers.

## Benutzung

1. Am Fernseher **TV Spiegeln** öffnen. Dort steht „Bereit zum Empfangen“.
2. Am iPhone **TV Spiegeln** öffnen. Der Fernseher erscheint unter „Fernseher gefunden“.
3. **Übertragung starten** → im System-Dialog **Übertragung starten**.
4. Zum Beenden auf die rote Statusleiste bzw. in der Kontrollzentrale auf die Bildschirmaufnahme tippen.

## Tipps & Grenzen

* **Ton**: Das iPhone spielt den Ton womöglich zusätzlich selbst ab. Dann das iPhone leise stellen.
* **WLAN**: Am besten 5-GHz-WLAN, oder den Fernseher per LAN-Kabel an den Router anschließen.
  Ruckelt es, in `Broadcast/StreamConfig.swift` `bitrate` auf `6_000_000` senken.
* Stürzt die Übertragung sofort ab: dort `width/height` auf `1280`/`720` setzen.
* Netflix, Disney+ usw. bleiben schwarz und stumm (iOS-Sperre).
* Mehrere Fernseher mit geöffneter App: Das iPhone verbindet sich mit dem ersten gefundenen.
* Die iPhone-App läuft mit kostenloser Apple-ID 7 Tage (siehe Sideloadly). Die Fernseher-App läuft unbegrenzt.
