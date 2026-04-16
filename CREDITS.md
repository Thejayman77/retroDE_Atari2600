# retroDE Atari2600 — Credits and Attribution

This core is a DE25-Nano port of the MiSTer Atari 2600 core, which derives
from the A2601 project by Retromaster. Redistribution of this core is
governed by the GNU General Public License v3 or later (see `LICENSE` /
`COPYING`) on the combined work. Individual files retain their original
copyright notices; those notices must not be removed.

## Upstream authors

### A2601 core (GPLv3-or-later)

- **Retromaster** (2006-2010) — original A2601 implementation. Author of
  `TIA.vhd` (TV Interface Adapter), `Common.vhd`, and the surrounding 2600
  scaffolding under `rtl/a2600/vendor/TIA/`. Source files retain explicit
  GPLv3-or-later headers.
- **MiSTer project contributors** — DE10-Nano integration, scaler/OSD
  glue, savestate work, ongoing maintenance.

### 6502 CPU — T65 (BSD / OpenCores)

`rtl/a2600/vendor/T65/` — MOS 6502-compatible CPU core (the 2600's 6507 is
a pin-reduced 6502).

- **Daniel Wallner** (2002-2015, `jesus [at] opencores [dot] org`) —
  original author.
- **Mike Johnson** (`mikej [at] fpgaarcade [dot] com`) — maintenance.
- **Wolfgang Scherr** (`WoS [at] pin4 [dot] at`) — enhancements.
- **Morten Leikvoll** — additional fixes.

T65 is distributed under an OpenCores BSD-style license requiring
preservation of copyright notices in both source and synthesized forms.
See file headers under `rtl/a2600/vendor/T65/` for full terms.

### Audio module (BSD-2)

`rtl/a2600/vendor/TIA/audio_argh2600.vhd` — 2600 audio implementation.

- **Juha Turunen** (2014) — author. Distributed under a 2-clause BSD
  license.

## retroDE contributions

- **DE25-Nano port** — top-level wrapper, Quartus project configuration
  (`retroDE_Atari2600.sv`, `.qsf`, `.sdc`), IP instantiations for Agilex 5,
  build/deploy scripts, integration with the retroDE splash framework.

Files authored entirely by the retroDE project may carry an
`SPDX-License-Identifier: MIT` header and are available under MIT terms
in addition to the combined-work GPLv3 distribution.

## License summary

- Combined work: **GPLv3 or later** (`LICENSE` / `COPYING`).
- T65 CPU and audio module: **BSD-style** — compatible with GPL,
  attribution preserved in file headers. Do not strip the headers.
- retroDE-original files: may be **MIT** per-file (dual-hat), SPDX-tagged.

The 2600 has no system BIOS / boot ROM — game cartridges are the entire
program. No proprietary blobs are required to build or run this core.
