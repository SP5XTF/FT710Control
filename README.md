# FT-710 Control

**A native macOS station program for the Yaesu FT-710** – rig control, RF scope and waterfall, FT8/FT4,
logbook with QSL confirmations and awards, DX Cluster, POTA, contests, CW/RTTY/SSTV and remote operation
from an iPhone or iPad browser.

> **Version 1.0.** Test transmitting into a dummy load with low power first, and please report problems in
> [Issues](https://github.com/sp5xtf/FT710Control/issues). The program checks for new versions itself
> (menu **FT710Control → Check for updates…**).

Documentation: **[Wiki](https://github.com/sp5xtf/FT710Control/wiki)** (the in-app help, English and Polish).
Polish version below – [wersja polska](#po-polsku).


<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 05 00" src="https://github.com/user-attachments/assets/3b3eb914-02ce-41b8-9f7b-5607347f241e" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 03 24" src="https://github.com/user-attachments/assets/10b7d808-04a0-488d-bdd0-8e6720e51f36" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 03 18" src="https://github.com/user-attachments/assets/8988dca3-e13c-416c-9308-dbffb58059f8" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 03 05" src="https://github.com/user-attachments/assets/34c97ca4-3436-4525-8023-0c1faddcc12a" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 02 49" src="https://github.com/user-attachments/assets/d7fc6051-f84d-4ae5-9039-77975de3575b" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 00 31" src="https://github.com/user-attachments/assets/6d512e59-e731-409d-8c05-54710854cb29" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 18 59 57" src="https://github.com/user-attachments/assets/29b7176a-e6d6-4bcc-a8f5-7290c052a42b" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 06 21" src="https://github.com/user-attachments/assets/af325795-f8d3-4d45-9e3f-2e4e52abebb4" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 05 54" src="https://github.com/user-attachments/assets/6d85c8af-c9fe-4c1a-ad7f-3816b4a7881b" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 05 38" src="https://github.com/user-attachments/assets/b1ebc9d2-9b4a-46ad-85e8-e4e6f35d0f13" />
<img width="621" height="671" alt="Zrzut ekranu 2026-10-30 o 19 10 28" src="https://github.com/user-attachments/assets/3211982e-0cd6-4ba8-97d3-d564f7692deb" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 09 18" src="https://github.com/user-attachments/assets/5666d3fb-fb16-4806-bda9-4e9fdf933a16" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 07 51" src="https://github.com/user-attachments/assets/65813009-bb0b-4af2-b0fd-641add9c9f92" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 07 17" src="https://github.com/user-attachments/assets/53a27090-705e-4c0f-b545-6531d66a3471" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 06 49" src="https://github.com/user-attachments/assets/1a3ab00d-cb62-4566-96ac-147819e1db8e" />
<img width="1920" height="1200" alt="Zrzut ekranu 2026-10-30 o 19 06 35" src="https://github.com/user-attachments/assets/7b8640c1-5546-4dd8-bd30-c4e9a4f4c2be" />


## Features

- **Rig control (CAT over USB)**: VFO A/B, split, modes, filters (width, shift, notch, contour), NB/NR/DNF,
  AGC, ATT/IPO, power, MIC/PROC/AMC, tuner, radio memory messages, S/PO/SWR/COMP/ALC meters.
- **RF scope and waterfall** (FT4222 USB link): click to tune, DX Cluster and POTA call signs on the scope,
  Turbo/Inferno and other palettes, a **Yaesu style** (as on the FT-710 screen), palette-coloured fill, peak
  hold, dB scale, time stamps, IARU R1 band plan strip, 3D view with a 2D/3D switch on the scope bar, and a
  draggable line between the spectrum and the waterfall.
- **FT8/FT4**: decoding and transmitting, auto-sequencing, caller choice (strongest / farthest…), call
  limit, **Fox/Hound (DXpedition) mode** including combined Fox messages, **Tune** with an **ALC meter**,
  late start within your cycle (as in WSJT-X), PSKReporter, and **GridTracker / JTAlert** support (UDP in the
  WSJT-X format: decodes, logged QSOs, double-click to call).
- **Logbook**: filters and sorting, statistics, 3D QSO map, **manual QSO entry** (e.g. a second radio on 2 m / 70 cm /
  23 cm, with propagation mode and satellite), QRZ.com / **HamQTH** lookups, uploads to LoTW,
  eQSL, QRZ Logbook, Club Log, HRDLog, Cloudlog, confirmation downloads, ADIF import/export (whole log,
  selected or filtered QSOs), iCloud backup. The QSO form shows the station's flag, distance, bearing, local
  time and earlier QSOs, and the list below narrows to the call being typed.
- **Awards**: DXCC, WAZ, WPX, VUCC, POTA, IOTA, SOTA, WWFF, PGA.
- **DX Cluster** (arrow keys tune the radio, up to 3 extra nodes such as RBN in one list without duplicates),
  **POTA spots** with band tiles, **alerts** (someone calling you, new DXCC…), propagation maps.
- **Contests** with a separate log, scoring, dupes on the scope and Cabrillo export (CQ WW, CQ WPX, SP DX
  and others), plus the weekly CW mini-contests **CWT, SST, MST and TTC** with call history.
- **CW, RTTY, SSTV and PSK31/PSK63** decoders and transmitters, each with a logging panel; CW sidetone on the
  Mac.
- **Listening filter** on the Mac: steep band-pass (SSB, CW 500/200/100 Hz, data) with draggable edges and
  manual notches, shown on the audio spectrum and on the RF scope.
- **Configuration window** (⌘,): every setting in one place, with a description of each section.
- **Windows your way**: any tab under the scope (DX Cluster, FT8, CW, POTA, propagation…) can open in its own
  window, e.g. on a second display; windows can be grouped as tabs, and **window layouts** are saved and
  switched with ⌥⌘1…9.
- **Antenna SWR sweep** across a band (low-power carriers, SWR curve, saved and compared measurements) and a
  **"Who hears me" map** from PSKReporter and the **Reverse Beacon Network** (live) with the night side and the
  day/night line (grayline).
- **Audio**: noise reduction (incl. AI), ANF, NB, APF, 8-band receive equalizer, **12-band transmit
  equalizer** for the Mac microphone.
- **Remote operation from a browser** (iPhone, iPad, any computer): audio both ways, PTT, scope, VFO,
  filters, CW, **FT8**, log, cluster – over **Tailscale** or a **Cloudflare tunnel** (no app on the phone).
- **CAT Share** (rigctld) for WSJT-X, JTDX, JS8Call and other programs. **Settings backup/restore** and a
  one-click **diagnostic report**. Polish and English interface.

## Requirements

- A Mac with **macOS 13 Ventura or later** (Apple Silicon; an Intel build can be made from source).
- A **Yaesu FT-710** connected with a USB cable. The CAT port driver is built into macOS.
- The RF scope needs nothing extra: the FTDI libraries (D2XX, LibFT4222) are built into the app in the .dmg
  (building from source: install them in `/usr/local/lib` – `build_app.sh` copies them into the app).
- Optional: TQSL for LoTW uploads, `cloudflared` for the
  Cloudflare tunnel (`brew install cloudflared`). Details are in the in-app help (**Help → FT-710 Control
  Help**, ⌘?).

## Installation

1. Download the latest `FT710Control-….dmg` from [Releases](https://github.com/sp5xtf/FT710Control/releases).
2. Open it and drag **FT710Control** to **Applications**.
3. **First launch** – the program is not yet signed with an Apple Developer ID, so macOS blocks it once:
   - **macOS 15 Sequoia and later:** open the program, click *Done*, then **System Settings → Privacy &
     Security**, scroll to *Security* and click **Open Anyway** next to FT710Control.
   - **macOS 13–14:** right-click FT710Control → **Open** → **Open**.
   - Or in Terminal: `xattr -dr com.apple.quarantine /Applications/FT710Control.app`
4. Allow microphone access (this is the radio's USB audio), keychain access and – if you use remote
   operation or CAT Share – local network access. Enter your call and locator.

## Building from source

Xcode 15 or later (Swift 5.9):

```sh
git clone https://github.com/sp5xtf/FT710Control.git
cd FT710Control
swift build                 # or open Package.swift in Xcode; tests: swift test / ⌘U
./build_app.sh              # build/FT710Control.app  (--install copies it to /Applications)
./make_dmg.sh               # dist/FT710Control-<version>.dmg  (--universal: Apple Silicon + Intel)
```

Developer notes (in Polish): [DEVELOPMENT.md](DEVELOPMENT.md).

## Reporting bugs

Open an [Issue](https://github.com/sp5xtf/FT710Control/issues) with the program version, macOS version, Mac
model, what you did, what happened and a screenshot. For radio problems add the contents of the **Help → CAT log**
window; for the scope – **USB diagnostics** and the scope **Log**. Easiest: **Help → Save diagnostic report…** – one file with all of this, without passwords. If the program quits, attach the crash
report (**Console → Crash Reports → FT710Control-….ips**).

## License

FT-710 Control is free software under the **GNU General Public License v3.0** – see [LICENSE](LICENSE).
Third-party components and their licences: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

**Additional permission (GPL-3 section 7):** the FT-710 Control licensors grant permission to convey the
program combined with the FTDI D2XX and LibFT4222 libraries (covered by the FTDI licence; used only with
genuine FTDI parts – the FT4222 in the FT-710). The .dmg includes these libraries; the source repository
does not. Full text: `THIRD_PARTY_NOTICES.md`.

Yaesu and FT-710 are trademarks of Yaesu Musen Co., Ltd. FT-710 Control is an independent program, not
affiliated with Yaesu.

73 de **SP5XTF**

---

## Po polsku

**FT-710 Control** – program stacyjny dla Yaesu FT-710 na macOS: sterowanie radiem, skop RF i waterfall,
FT8/FT4 (z trybem Fox/Hound, Tune i wskaźnikiem ALC), dziennik z potwierdzeniami QSL i dyplomami, DX Cluster
(z dodatkowymi węzłami, np. RBN), POTA, zawody (także cotygodniowe CWT, SST, MST i TTC), CW/RTTY/SSTV/PSK31,
pomiar SWR anteny, mapa „kto mnie słyszy” (PSKReporter i RBN) oraz praca zdalna z przeglądarki iPhone'a lub
iPada (Tailscale albo tunel Cloudflare). Współpraca z GridTrackerem i JTAlert (UDP jak WSJT-X), zakładki w
osobnych oknach, karty okien i zapisywane układy okien (⌥⌘1…9), styl skopu Yaesu, eksport ADIF zaznaczonych
łączności. Interfejs po polsku i angielsku.

**Wersja 1.0** – nadawanie najpierw na sztuczne obciążenie i z małą mocą; błędy proszę zgłaszać w
[Issues](https://github.com/sp5xtf/FT710Control/issues). Program sam sprawdza nowe wersje.

**Instalacja:** pobierz `FT710Control-….dmg` z [Releases](https://github.com/sp5xtf/FT710Control/releases),
przeciągnij program do Aplikacji. Przy pierwszym uruchomieniu macOS zablokuje program (brak podpisu Apple):
w macOS 15 – Ustawienia systemowe → Prywatność i ochrona → „Otwórz mimo to”; w macOS 13–14 – prawy przycisk
→ Otwórz → Otwórz; albo w Terminalu `xattr -dr com.apple.quarantine /Applications/FT710Control.app`.
Pełna pomoc w programie: menu Pomoc (⌘?), a także w [Wiki](https://github.com/sp5xtf/FT710Control/wiki).

Licencja: GNU GPL v3.0, z dodatkowym zezwoleniem na łączenie z bibliotekami FTDI (D2XX, LibFT4222) wbudowanymi w program z obrazu .dmg – szczegóły w `THIRD_PARTY_NOTICES.md`.
