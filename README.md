# Shareview — MoneyMoney-Erweiterung

Shareview-Portfolio in MoneyMoney.

Version: **1.07**
Repository: https://github.com/rosch100/Shareview-MoneyMoney
Gemeinsame Infos: https://github.com/rosch100/moneymoney-extensions

## Installation

Website-Download (signiert, Version **1.05**):
[moneymoney.app/extensions](https://moneymoney.app/extensions/)

Aus diesem Repository (unsigniert, Version **1.07**, Signatur ausstehend):
[Shareview.lua](https://raw.githubusercontent.com/rosch100/Shareview-MoneyMoney/main/Shareview.lua)

Datei nach
`~/Library/Containers/com.moneymoney-app.retail/Data/Library/Application Support/MoneyMoney/Extensions`
kopieren, oder im Klon `./link_ext.sh` ausführen.

Entwicklungs-Plugins ohne gültige Signatur: MoneyMoney-**Beta**, Signaturprüfung unter
*MoneyMoney → Einstellungen → Erweiterungen* ausschalten.

## Einrichten

*Konto hinzufügen* → *Andere* → **Shareview**.

Benutzername, Passwort und Geburtsdatum; bei Nachfrage den MFA-Code eingeben.
Optional Cookie-Import (`COOKIE:…`) —
[Hub — Cookie-Import](https://github.com/rosch100/moneymoney-extensions#cookie-import-beta-extensions).

Mehrere Shareview-Logins: je einen Bankzugang mit eigenen Zugangsdaten anlegen.

## Nutzung

Neue Konten heißen nach dem Login-Namen. Bestehende Konten mit der früheren
Nummer werden weiter aktualisiert — keine Neu-Anlage nötig.

## Dokumente

Die Extension stellt Dokumente über die Kontoauszugsfunktion von MoneyMoney
bereit (*Konto → Kontoauszüge* bzw. Dokumentenabruf). Quelle ist *My documents*
auf Shareview (`ShareStatements.aspx`): CSN-Statements, AGM-Notices und weitere
PDFs.

Der Abruf erweitert den Datumsfilter auf die volle Historie (ab 01/01/2000) und
lädt alle Zeilen. Bereits in MoneyMoney vorhandene Dokumente werden anhand ihrer
`identifier` (Shareview-Dokument-ID) übersprungen. Neue PDFs kommen von
`ViewPDFdocuments.aspx?s=<id>`.

## Fehler & Ideen

Issues bitte über GitHub melden:
[Neues Issue](https://github.com/rosch100/Shareview-MoneyMoney/issues/new/choose).
Keine MoneyMoney-Logdateien anhängen — Details stehen im Bug-Formular.

## Buy me a coffee

Gefällt dir diese Erweiterung? Dann lade mich gerne auf einen Kaffee ein! ☕ Deine Unterstützung hilft mir dabei, weiter an coolen Features zu arbeiten.

[![Buy Me A Coffee](https://img.buymeacoffee.com/button-api/?text=Buy%20me%20a%20coffee&emoji=&slug=rosch100&button_colour=FFDD00&font_colour=000000&font_family=Cookie&outline_colour=000000&coffee_colour=ffffff)](https://buymeacoffee.com/rosch100)

## Lizenz

MIT — siehe [LICENSE](LICENSE).
