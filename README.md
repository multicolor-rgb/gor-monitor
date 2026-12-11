# gor-monitor

Lekki, jednoplikowy monitor systemu w terminalu — bash, zero bibliotek.
A lightweight, single-file terminal system monitor — bash, no libraries.

![gor-monitor](docs/screenshot.png)

**[Polski](#polski)** · **[English](#english)**

---

## Polski

### Co to jest

`gor-monitor.sh` to dashboard systemowy działający w terminalu. Rysuje ramki,
kolorowe paski zajętości i sparkline historii, a dane czyta wyłącznie z
`/proc`, `/sys` oraz kilku opcjonalnych narzędzi. Nie wymaga `sudo` i niczego
nie zapisuje do systemu.

### Funkcje

- **Procesor (CPU)** — użycie ogólne i per rdzeń, częstotliwość, temperatura, historia na sparkline
- **Pamięć (RAM)** — RAM i Swap z paskami, wartości w GiB, historia użycia
- **Dyski** — wszystkie zamontowane systemy plików, procent zajętości, użyte/razem, wolne miejsce, typ nośnika (SSD/HDD)
- **Temperatury (Temps)** — CPU, GPU, NVMe, płyta główna; kolory progowe (zielony < 65 °C, żółty 65–79 °C, czerwony ≥ 80 °C)
- **Sieć (Net)** — interfejsy, adresy IPv4 i bieżący transfer ↓/↑
- **TOP procesy** — największe zużycie CPU (własne procesy pomocnicze są filtrowane)
- **Responsywność** — od 78×16 do 200×50; poniżej 31 linii włącza się tryb kompaktowy
- **Klawisze** — pauza, zmiana interwału, czyste wyjście
- **Bezpieczny dla terminala** — alternatywny ekran, ukryty kursor, przywracanie stanu po `q`/Ctrl-C
- **Odporne na locale** — parsowanie w `LC_ALL=C`, ramki liczone w UTF-8

### Wymagania

- Linux z bash ≥ 5
- `coreutils` i `procps` (zawsze dostępne)
- Opcjonalnie:
  - `lm-sensors` — temperatury (`sensors`)
  - `util-linux` — lista dysków (`lsblk`, `lscpu`)
  - `iproute2` — interfejsy sieciowe (`ip`)
  - `pciutils` — nazwa GPU (`lspci`)

Brak narzędzia opcjonalnego nie wywala skryptu — sekcja pokaże `n/a` lub
zostanie pominięta, a temperatury mają fallback na `/sys/class/hwmon`.

### Instalacja

```bash
git clone https://github.com/multicolor-rgb/gor-monitor.git
cd gor-monitor
chmod +x gor-monitor.sh
./gor-monitor.sh
```

Możesz też po prostu skopiować `gor-monitor.sh` w dowolne miejsce i uruchomić.

### Użycie

```bash
./gor-monitor.sh                 # tryb live, odświeżanie 1 s
./gor-monitor.sh -i 2            # odświeżanie co 2 s
./gor-monitor.sh --once          # jedna klatka i wyjście (np. do screena)
./gor-monitor.sh --no-color      # bez kolorów
./gor-monitor.sh -h              # pomoc
```

| Opcja | Opis |
|---|---|
| `-i, --interval SEK` | interwał odświeżania w sekundach (domyślnie `1`, minimum `0.5`) |
| `--once` | wypisz jedną klatkę i zakończ |
| `--no-color` | wyłącz kolory ANSI |
| `-h, --help` | pomoc |

| Klawisz | Akcja |
|---|---|
| `q` | wyjście |
| `p` | pauza / wznowienie (dane zostają zamrożone) |
| `+` / `-` | zwiększ / zmniejsz interwał |

### Co pokazuje

- **Nagłówek** — host, zegar, wersja jądra, uptime, data, load average
- **PROCESOR** — model, liczba rdzeni/wątków, GHz, temperatura; pasek ogólny z historią i siatka wszystkich rdzeni
- **PAMIĘĆ** — paski RAM/Swap, użyte/razem, wolne, sparkline
- **DYSKI** — montowania (m.in. `/`, partycje NTFS), typ systemu plików, procent, rozmiary, SSD/HDD; najbardziej zapełnione na górze
- **TEMPERATURY / SIEĆ** — dwa panele obok siebie
- **TOP PROCESY** — PID, CPU%, MEM%, nazwa

### Dostosowanie

Wszystko jest w jednym pliku, bez plików konfiguracyjnych:

- **Progi kolorów pasków** — funkcja `grade()` (domyślnie żółty od 70 %, czerwony od 90 %); dyski używają `grade "$pct" 80 92`
- **Progi temperatur** — w `draw_tempnet()`: `65` (żółty) i `80` (czerwony)
- **Długość historii** — `HIST_MAX` (domyślnie 60 próbek)
- **Szerokości pasków** — w `draw_overall()`, `draw_ram()`, `draw_disks()`
- **Paleta** — sekcja „kolory” na początku pliku
- **Rozmiar do testów** — zmienne środowiskowe `GOR_WIDTH` i `GOR_HEIGHT`, np.:

```bash
GOR_WIDTH=120 GOR_HEIGHT=40 ./gor-monitor.sh --once
```

### Rozwiązywanie problemów

| Problem | Rozwiązanie |
|---|---|
| Puste temperatury | `sudo apt install lm-sensors && sudo sensors-detect`, potem `sensors` |
| Brak sekcji DYSKI | doinstaluj `util-linux` (`lsblk`) |
| Brak sekcji SIEĆ | doinstaluj `iproute2` (`ip`) |
| Brak temperatur dysków SATA | potrzebny `smartmontools` + uprawnienia; obecnie pokazywane są temperatury NVMe przez `sensors` |
| Terminal „rozjeżdża się” | wymagane minimum 78 kolumn; zalecane 100×30 lub więcej |
| Brak kolorów | kolory działają tylko w TTY; `--no-color` je wyłącza, a pipe automatycznie przełącza na tryb bez kolorów |
| Polskie znaki/ramki się rozjeżdżają | skrypt wymusza UTF-8 dla rysowania; parsery i tak działają w `LC_ALL=C` |

### Jak to działa

Dane pochodzą z:

- `/proc/stat`, `/proc/meminfo`, `/proc/loadavg`, `/proc/uptime` — CPU, RAM, load, uptime
- `/proc/net/dev` + `ip -br addr` — transfer i adresy IP
- `/sys/class/hwmon/*` i `sensors` — temperatury, moc i obroty wentylatora GPU
- `lsblk -P` + `stat -f` — dyski i zajętość (odporne na spacje w ścieżkach)
- `ps` — TOP procesy

Skrypt tylko czyta dane. Nie modyfikuje systemu i nie wymaga roota.

### Rozwój

PR-y i zgłoszenia są mile widziane. Przed commitem warto sprawdzić:

```bash
bash -n gor-monitor.sh
GOR_WIDTH=80  GOR_HEIGHT=24 ./gor-monitor.sh --once --no-color
GOR_WIDTH=120 GOR_HEIGHT=40 ./gor-monitor.sh --once --no-color
```

---

## English

### What it is

`gor-monitor.sh` is a terminal system dashboard written in a single bash
script. It draws boxes, colored usage bars and history sparklines, and reads
data only from `/proc`, `/sys` and a few optional tools. No `sudo`, no writes
to the system.

### Features

- **CPU** — overall and per-core usage, frequency, temperature, sparkline history
- **Memory** — RAM and Swap bars, GiB values, usage history
- **Disks** — every mounted filesystem, usage percentage, used/total, free space, SSD/HDD
- **Temps** — CPU, GPU, NVMe, motherboard; threshold colors (green < 65 °C, yellow 65–79 °C, red ≥ 80 °C)
- **Network** — interfaces, IPv4 addresses and live ↓/↑ throughput
- **Top processes** — highest CPU usage (own helper processes are filtered out)
- **Responsive** — from 78×16 up to 200×50; compact mode below 31 rows
- **Keys** — pause, change interval, clean exit
- **Terminal-safe** — alternate screen, hidden cursor, state restored on `q`/Ctrl-C
- **Locale-proof** — parsers run in `LC_ALL=C`, box drawing is measured in UTF-8

### Requirements

- Linux with bash ≥ 5
- `coreutils` and `procps` (always present)
- Optional:
  - `lm-sensors` — temperatures (`sensors`)
  - `util-linux` — disk list (`lsblk`, `lscpu`)
  - `iproute2` — network interfaces (`ip`)
  - `pciutils` — GPU name (`lspci`)

A missing optional tool never breaks the script — the section shows `n/a` or
is hidden, and temperatures fall back to `/sys/class/hwmon`.

### Install

```bash
git clone https://github.com/multicolor-rgb/gor-monitor.git
cd gor-monitor
chmod +x gor-monitor.sh
./gor-monitor.sh
```

You can also just copy `gor-monitor.sh` anywhere and run it.

### Usage

```bash
./gor-monitor.sh                 # live mode, 1 s refresh
./gor-monitor.sh -i 2            # refresh every 2 s
./gor-monitor.sh --once          # one frame and exit (great for screenshots)
./gor-monitor.sh --no-color      # disable colors
./gor-monitor.sh -h              # help
```

| Option | Description |
|---|---|
| `-i, --interval SEC` | refresh interval in seconds (default `1`, minimum `0.5`) |
| `--once` | print a single frame and exit |
| `--no-color` | disable ANSI colors |
| `-h, --help` | help |

| Key | Action |
|---|---|
| `q` | quit |
| `p` | pause / resume (data is frozen) |
| `+` / `-` | increase / decrease interval |

### What it shows

- **Header** — host, clock, kernel, uptime, date, load average
- **CPU** — model, cores/threads, GHz, temperature; overall bar with history and a grid of all cores
- **Memory** — RAM/Swap bars, used/total, free, sparkline
- **Disks** — mounts (including `/` and NTFS partitions), filesystem type, percentage, sizes, SSD/HDD; fullest first
- **Temps / Network** — two panels side by side
- **Top processes** — PID, CPU%, MEM%, name

### Customization

Everything lives in one file, no config files:

- **Bar color thresholds** — `grade()` (yellow from 70 %, red from 90 % by default); disks use `grade "$pct" 80 92`
- **Temperature thresholds** — in `draw_tempnet()`: `65` (yellow) and `80` (red)
- **History length** — `HIST_MAX` (default 60 samples)
- **Bar widths** — in `draw_overall()`, `draw_ram()`, `draw_disks()`
- **Palette** — the “colors” section at the top of the file
- **Test size** — environment variables `GOR_WIDTH` and `GOR_HEIGHT`, e.g.:

```bash
GOR_WIDTH=120 GOR_HEIGHT=40 ./gor-monitor.sh --once
```

### Troubleshooting

| Problem | Fix |
|---|---|
| No temperatures | `sudo apt install lm-sensors && sudo sensors-detect`, then run `sensors` |
| Disks section missing | install `util-linux` (`lsblk`) |
| Network section missing | install `iproute2` (`ip`) |
| SATA drive temperatures missing | requires `smartmontools` and privileges; NVMe temps are shown via `sensors` today |
| Layout breaks | minimum 78 columns; 100×30 or larger recommended |
| No colors | colors are TTY-only; `--no-color` disables them, piping switches to plain output automatically |
| Broken Polish characters / borders | the script forces UTF-8 for drawing; parsers still run in `LC_ALL=C` |

### How it works

Data comes from:

- `/proc/stat`, `/proc/meminfo`, `/proc/loadavg`, `/proc/uptime` — CPU, RAM, load, uptime
- `/proc/net/dev` + `ip -br addr` — throughput and IP addresses
- `/sys/class/hwmon/*` and `sensors` — temperatures, GPU power and fan speed
- `lsblk -P` + `stat -f` — disks and usage (safe for paths with spaces)
- `ps` — top processes

The script is read-only. It does not modify the system and does not need root.

### Contributing

PRs and issues are welcome. Before committing:

```bash
bash -n gor-monitor.sh
GOR_WIDTH=80  GOR_HEIGHT=24 ./gor-monitor.sh --once --no-color
GOR_WIDTH=120 GOR_HEIGHT=40 ./gor-monitor.sh --once --no-color
```
