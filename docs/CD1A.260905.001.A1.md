# CD1A.260905.001.A1 (`grizzly`)

## Scope

This build was validated on the Pixel 11 Pro (`grizzly`) with a locked bootloader and temporary KernelSU-compatible root. This repository does not include a `grizzly` root profile; obtain root separately, then run `./scripts/unlock_sim.sh`.

The carrier-unlock transaction IDs and modem NVRAM location match the Pixel 8a flow:

- `service call phone 151` sets the carrier restriction rules.
- `service call phone 152` reads them back.
- `/mnt/vendor/nvdata/md/NVRAM/NVD_DATA/USER_MERGE` changes after the airplane-mode persistence cycle.
- `com.google.android.apps.work.oobconfig` must remain disabled because its cached provisioning data and SIM-change receiver can reapply the original carrier list without a network request.

The shared script adds the safeguards required by this device: an explicit device/build allowlist, verified local backups, ABX round-trip validation, exact modem readback assertions, and `restorecon` at the final PackageManager paths. Applying `restorecon` before moving files from `/data/local/tmp` leaves them with the wrong SELinux label and can cause `system_server` restart loops.

## Verified result

The original state had nine allowed carriers, default `CARRIER_RESTRICTION_DEFAULT_NOT_ALLOWED`, and status `RESTRICTED`. After the operation and two clean reboots:

- Allowed and excluded carrier counts were both zero.
- Default policy was `CARRIER_RESTRICTION_DEFAULT_ALLOWED` (1).
- Multi-SIM policy was `MULTISIM_POLICY_NONE` (0).
- Restriction status was `NOT_RESTRICTED` (1).
- `oobconfig` reported `installed=false stopped=true notLaunched=true enabled=0`.
- SELinux was `Enforcing`.

`Use Carrier Lock Info: true` is a modem capability flag and does not indicate that restrictions remain active.

An eSIM outside the original allowlist subsequently registered on a roaming LTE network with voice, SMS, and mobile data in service. Cellular TCP connectivity succeeded. No voice call or SMS message was sent during the acceptance check.
