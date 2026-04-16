# retroDE Atari 2600

Atari 2600 (Video Computer System) core for the retroDE FPGA platform.
Real hardware logic on modern silicon — not software emulation.

---

## About

This is the Atari 2600 core for **retroDE**, an open-source FPGA retro
gaming platform targeting the Terasic DE25-Nano (Intel Agilex 5). The
RTL is a DE25-Nano port of the MiSTer Atari 2600 core, which derives
from Retromaster's `A2601` project. See [CREDITS.md](CREDITS.md) for
full attribution.

For the overall platform, main entry point, and the list of available
cores, see the top-level project: **https://github.com/Thejayman77/retroDE**

## Status

Working on real hardware. Boots cartridges, runs the major mappers,
outputs HDMI video and audio through the retroDE platform shell.
Active development — working does not mean finished.

## Features

- 6502/6507 CPU (T65 OpenCores core)
- TIA (Television Interface Adapter) — Retromaster's A2601 implementation
- 2-clause BSD audio module (Juha Turunen, 2014)
- Standard 4 KiB / 8 KiB / 16 KiB / 32 KiB cartridge support, plus
  bankswitched mappers (F8, F6, F4, FE, E0, E7, 3F, FA, etc.)
- NTSC and PAL timing
- HPS-loadable ROM via the retrodesd ROM browser
- Manifest-driven core entry — selectable from the retroDE supervisor menu

## Repository layout

```
retroDE_Atari2600/
├── retroDE_a2600.sv          # Top-level
├── retroDE_a2600.qsf / .qpf  # Quartus project
├── retroDE_a2600.sdc         # Timing constraints
├── compile_a2600.sh          # Build + bitstream packaging
├── post_flow.tcl             # Post-assembler HPS-first bootloader merge
├── rtl/a2600/                # 2600 wrapper + bridge
│   └── vendor/               # Upstream A2601 + T65 + audio (BSD/GPL)
├── rtl/platform/             # Local platform glue
├── ip/                       # Agilex 5 PLLs
├── qsys/                     # Platform Designer subsystems (HPS, peripheral)
├── software/a2600_loader.c   # HPS-side standalone loader
├── CREDITS.md                # Upstream attribution
├── COPYING / LICENSE         # GPLv3
└── README.md                 # This file
```

## Build prerequisites

- **Intel Quartus Prime Pro 26.1** (or set `QUARTUS_ROOTDIR` to match)
- **Terasic DE25-Nano** board
- **retroDE_splash** checked out as a sibling directory (see below)

### Expected directory layout

This core shares RTL and the u-boot SPL with the retroDE platform shell.
Clone `retroDE_splash` next to `retroDE_Atari2600`:

```
your-workspace/
├── retroDE_splash/         # Platform chassis — must be present
└── retroDE_Atari2600/      # This repo
```

Files referenced from `../retroDE_splash/` during build include the
shared platform RTL and the u-boot SPL hex for the combined bitstream.
Override the location with `RETRODE_ROOT=/path/to/workspace` if your
layout differs.

## Building

```sh
# Defaults: assumes ../retroDE_splash is a sibling, quartus_sh on PATH
./compile_a2600.sh

# Clean build artifacts
./compile_a2600.sh clean

# Override locations
QUARTUS_ROOTDIR=/opt/intel/quartus_pro/26.1/quartus \
UBOOT_HEX=/custom/path/u-boot-spl-dtb.hex \
./compile_a2600.sh
```

Atari 2600 is one of the smaller cores — expect **~5–7 minutes** per
full compile on a modern machine.

Output bitstreams land in `output_files/`:

- `retroDE_a2600.core.rbf` — runtime FPGA fabric bitstream (deploy this)
- `retroDE_a2600.hps.rbf` — HPS-merged RBF (rarely used; splash JIC handles QSPI)

## Manifest entry

Add this section to `~/cores/manifest.cfg` on your DE25 to register the
Atari 2600 core with `retrodesd`:

```ini
[a2600]
name=Atari 2600
rbf=/home/terasic/cores/retroDE_a2600.core.rbf
backend=rom_simple
core_id=0x30363241          # "A260"
min_abi=0x00000100          # ABI v1.0
extensions=.a26,.bin,.rom
rom_dir=/home/terasic/roms/a2600
media=rom
```

See the [umbrella SETUP.md](https://github.com/Thejayman77/retroDE/blob/main/SETUP.md#manifestcfg)
for the full list of manifest options.

## ROMs

The Atari 2600 has **no system BIOS or boot ROM** — game cartridges are
the entire program. No proprietary firmware is needed to build or run
this core. Bring your own cartridge dumps (or homebrew / public-domain
titles) and place them in `~/roms/a2600/` on the DE25.

## License

**GPLv3 or later** on the combined work — see [LICENSE](LICENSE) and
[COPYING](COPYING).

The A2601 RTL (Retromaster) inherits GPLv3-or-later. The T65 CPU carries
a BSD-style OpenCores license; the audio module is BSD-2. Both are
GPL-compatible. Do not strip original copyright headers from any file.

See [CREDITS.md](CREDITS.md) for the full author list and licensing notes.
