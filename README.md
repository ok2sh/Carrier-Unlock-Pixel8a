# Carrier-Unlock-Pixel8a

Shell-based carrier-unlock toolkit for supported Google Pixel builds, with build-specific temporary-root profiles for the Pixel 8a (`akita`).

## Supported Builds

| Build ID | Device | Root profile | Carrier unlock | Documentation |
| --- | --- | --- | --- | --- |
| `CP2A.260805.005` | Pixel 8a (`akita`) | Included | Supported | [docs/CP2A.260805.005.md](docs/CP2A.260805.005.md) |
| `CP3A.261005.005` | Pixel 8a (`akita`) | Included | Supported | [docs/CP3A.261005.005.md](docs/CP3A.261005.005.md) |
| `CD1A.260905.001.A1` | Pixel 11 Pro (`grizzly`) | External root required | Verified | [docs/CD1A.260905.001.A1.md](docs/CD1A.260905.001.A1.md) |

The unlock script refuses unsupported device/build combinations. Validate new transaction IDs, parcel layouts, and NVRAM paths before adding another build.

## Repository Structure

```text
Carrier-Unlock-Pixel8a/
├── README.md
├── .gitignore
├── scripts/
│   ├── get_root.sh                 # Entry point for included akita root profiles
│   ├── unlock_sim.sh               # Shared, verified carrier unlock script
│   └── lib/
│       └── common.sh               # Shared shell helpers (adb, logging, reboot, KSU check)
├── builds/                         # Self-contained per-build root profiles
│   ├── CP2A.260805.005/
│   │   ├── root.sh
│   │   ├── akita-CP2A.260805.005.ksym.tsv
│   │   └── exploit/
│   └── CP3A.261005.005/
│       ├── root.sh
│       ├── akita-CP3A.261005.005.ksym.tsv
│       └── exploit/
├── tools/                          # Shared utilities
│   ├── patcher.sh
│   ├── parse_carrier_lock.sh
│   ├── parse_parcel.py
│   └── rollback.sh
├── third_party/                    # Shared third-party components
│   └── kernelsu-next/
│       ├── bin/ksud-pixel
│       └── modules/android14-6.1_kernelsu_v3.3.0.ko
└── docs/                           # Per-build notes and verification results
    ├── CD1A.260905.001.A1.md
    ├── CP2A.260805.005.md
    └── CP3A.261005.005.md
```

## Usage

1. For Pixel 8a, list and run the available root profiles:
   ```bash
   ./scripts/get_root.sh --list
   ./scripts/get_root.sh
   # or select a build explicitly:
   ./scripts/get_root.sh --build CP3A.261005.005
   ```
   For Pixel 11 Pro, obtain temporary root separately and ensure `ksud-pixel` is available at `/data/local/tmp/ksud-pixel` (or set `KSUD_REMOTE`).
2. Run the shared unlock script:
   ```bash
   ./scripts/unlock_sim.sh
   ```
3. After the automatic reboot and verification, test service with a SIM that was outside the original carrier allowlist.

The script stores verified original PackageManager and modem backups under `backups/` and operation logs under `logs/`. Set `BACKUP_DIR` or `RUN_DIR` to override those locations. Keep the backup for recovery.

## Adding a New Build

1. If adding a root profile, create `builds/<BUILD_ID>/` with:
   - `root.sh` (executable)
   - `<device>-<BUILD_ID>.ksym.tsv`
   - `exploit/` (build-specific binaries/helpers)
2. Validate the carrier-unlock prerequisites and add the device/build pair to `scripts/unlock_sim.sh`.
3. Add notes in `docs/<BUILD_ID>.md` and list the build in the table above.

## Test Environment

- Pixel 8a root profiles: Debian GNU/Linux 12 (bookworm)
- Pixel 11 Pro carrier unlock: macOS with Android platform-tools
- Root-stage dependencies: `adb`, `readelf`, `xxd`, `dd`
- Unlock-stage dependencies: `adb`, `python3`, `shasum`

## Credits

- Root-My-Pixel: https://github.com/alex193a/Root-My-Pixel
- Root-My-Pixel-Pixel6a: https://github.com/DurkaEbanaya/Root-My-Pixel-Pixel6a
- Pixel-Timer: https://github.com/Sirpixelalittle/Pixel-Timer/tree/main
