# AMD Ryzen 5 3600 (Matisse) — SMU Profile with PROCHOT Disable

[![Ryzen 5 3600](https://i.postimg.cc/CKf1Hpc0/ryzen.jpg)](https://postimg.cc/nspppg8S)

This repository contains `apply_ryzen5_3600_profile.sh`, a Bash script that applies a manual SMU profile to an AMD Ryzen 5 3600 (Matisse / Zen 2) through the third-party [`ryzen_smu`](https://github.com/leogx9r/ryzen_smu) Linux kernel module.

> **Critical thermal warning:** This profile intentionally sends the Matisse `SetPROCHOTStatus Disabled` command. PROCHOT is a thermal-throttling protection signal; disabling it removes that protection path. The default PPT ceiling is 1000 W (a permissive limit, not a target power draw), with TDC 114 A and EDC 168 A. This is not an AMD-validated preset. Use it only if you specifically intend this behavior, understand the risk, and can continuously monitor CPU and VRM temperatures. Verify cooling, motherboard VRM, PSU, measured voltage and stability before use.

## What the script does

The script:

1. Checks that it is running as root, that `ryzen_smu` is loaded, and that the expected sysfs files are available.
2. Checks the CPU model string and, by default, only proceeds on a Ryzen 5 3600.
3. Validates the requested frequency, VID, PPT, TDC and EDC values before sending commands to the SMU.
4. Resets the previous manual-overclock state, enables manual overclocking, and applies the configured power/current limits, VID and all-core frequency.
5. Sends `SetPROCHOTStatus Disabled` (`0x5A`, argument `0x01000000`) as requested by this profile.
6. Optionally runs a short 10-second `stress-ng` sample if `stress-ng` is installed.

The profile settings are volatile and normally need to be reapplied after reboot.

## Default profile

| Parameter | Default | SMU argument / meaning |
|---|---:|---|
| PPT | 1000 W | `1000000` mW, sent to command `0x53` |
| TDC | 114 A | `114000` mA, sent to command `0x54` |
| EDC | 168 A | `168000` mA, sent to command `0x55` |
| All-core frequency | 3600 MHz | Sent to command `0x5C` |
| CPU VID index | 103 | Sent to command `0x61` |
| Nominal VID-derived voltage | 0.90625 V | `1.55 - (103 × 0.00625)` |
| PROCHOT | Disabled | Sends `SetPROCHOTStatus Disabled` (`0x5A`, argument `16777216` / `0x01000000`) |

The VID formula is the encoding documented by `ryzen_smu`; it is **not a guarantee of the actual measured Vcore**. Actual voltage and behavior depend on the CPU, motherboard, firmware and SMU. Check the voltage under load with suitable monitoring software.

The 3600 MHz all-core setting is a fixed manual frequency request. It can replace normal per-core boost behavior; it is not equivalent to leaving the CPU on its stock automatic boost curve.

### Recommended VID reference table

The script includes this reference table, derived from the supplied 3600 MHz / VID 103 baseline in 8-VID steps per 100 MHz:

| Frequency | VID | Nominal VID-derived voltage |
|---:|---:|---:|
| 3600 MHz | 103 | 0.90625 V |
| 3700 MHz | 95 | 0.95625 V |
| 3800 MHz | 87 | 1.00625 V |
| 3900 MHz | 79 | 1.05625 V |
| 4000 MHz | 71 | 1.10625 V |
| 4100 MHz | 63 | 1.15625 V |
| 4200 MHz | 55 | 1.20625 V |

These are reference values, **not validated stability recommendations**. The script's VID floor is 40, and its maximum allowed all-core frequency is 4200 MHz. A lower VID index requests a higher nominal voltage according to the formula. Do not assume that a value stable on one Ryzen 5 3600 will be stable on another.

## PROCHOT and thermal protection

PROCHOT (“Processor Hot”) is a thermal-protection signal used to request thermal throttling. **This script intentionally disables PROCHOT** as part of the requested profile. It sends the Matisse `SetPROCHOTStatus` command (`0x5A`) with the documented `Disabled` argument (`0x01000000`, decimal `16777216`).

This is deliberate and matches the original behavior of `disable_prochot_mode.sh`; it is not an accidental side effect of `DisableOverclocking (cleanup)`. The cleanup command (`0x5B`) is separate. `EnableOverclocking` and `SetPROCHOTStatus` share command ID `0x5A` but use different argument values.

The profile is intended for a specific Ryzen 5 3600 system where a prior thermal event left the CPU persistently stuck at a very low clock and the owner deliberately wants to apply this SMU state. That experience is not a guarantee that the same procedure is appropriate for every CPU or that it repairs physical degradation. Disabling PROCHOT does not fix a failed cooler, damaged silicon, motherboard fault or other underlying hardware problem.

With PROCHOT disabled, do not rely on that signal to reduce CPU clocks when temperatures become unsafe. Other firmware, motherboard, VRM or emergency shutdown protections may still exist, but their behavior is platform-dependent and they must not be treated as a substitute for PROCHOT. Monitor temperatures continuously and be prepared to stop the load or shut down the system.

## Risks and precautions

The profile has unusually permissive power/current ceilings. The configured PPT value is a ceiling supplied to the SMU; it does not force the CPU to consume 1000 W. Nevertheless, it removes a meaningful package-power constraint if the platform permits the CPU to approach it. TDC and EDC also affect current limits.

Possible risks include:

- Excessive CPU or VRM temperature if the cooler, thermal interface, case airflow or motherboard power delivery is inadequate.
- Instability, calculation errors, application crashes or unexpected reboots from an unsuitable frequency/VID combination.
- Accelerated silicon or motherboard VRM degradation when operating outside rated limits.
- Loss of warranty coverage where damage results from operation outside the manufacturer's specifications.

Before applying the profile:

- Confirm that the CPU cooler is correctly mounted and that fans/pumps operate normally.
- Check motherboard VRM cooling and PSU capability.
- Monitor CPU temperature, package power, current and measured voltage throughout testing.
- Start with conservative settings when tuning an unfamiliar CPU.
- Do not leave an initial stress test unattended.
- Treat the built-in 10-second `stress-ng` run as a brief load sample, **not** as a stability test.

## Requirements

- AMD Ryzen 5 3600 (Matisse / Zen 2), unless compatibility has been independently verified for another processor.
- Linux with a compatible kernel and headers.
- The [`ryzen_smu`](https://github.com/leogx9r/ryzen_smu) kernel module loaded.
- Root privileges.
- `xxd`, `fold`, `tac`, `tr`, `awk` and `grep`.
- Optional: `stress-ng` for the short load sample.

## Install the `ryzen_smu` module

The following is the upstream project's basic build/install workflow. Check the module repository for current instructions and compatibility notes before installing it:

```bash
sudo apt update
sudo apt install -y git build-essential linux-headers-$(uname -r) dkms

git clone https://github.com/leogx9r/ryzen_smu.git
cd ryzen_smu
make -j"$(nproc)"
sudo make install
sudo modprobe ryzen_smu
```

Verify that the module is loaded and that the expected interface exists:

```bash
lsmod | grep ryzen_smu
ls -l /sys/kernel/ryzen_smu_drv/
```

A plain `make install` may need to be repeated after a kernel upgrade. To load the module automatically at boot for the currently installed kernel:

```bash
echo ryzen_smu | sudo tee /etc/modules-load.d/ryzen_smu.conf
sudo depmod -a
```

If the upstream checkout provides a working `dkms.conf`, DKMS can be used to rebuild the module for later kernels. Follow the upstream DKMS instructions for the checked-out module version; do not assume a version number or DKMS package layout.

## Install and run the profile script

From the directory containing `apply_ryzen5_3600_profile.sh`:

```bash
chmod +x apply_ryzen5_3600_profile.sh
```

The default profile applies the configured values and sends the PROCHOT-disable command:

```bash
sudo ./apply_ryzen5_3600_profile.sh
```

To skip the optional 10-second test:

```bash
sudo ./apply_ryzen5_3600_profile.sh --no-test
```

To inspect the available options:

```bash
./apply_ryzen5_3600_profile.sh --help
```

To print the VID reference table without applying settings:

```bash
./apply_ryzen5_3600_profile.sh --list-vid
```

### Command-line options

| Option | Description | Default |
|---|---|---:|
| `--freq MHZ` | Requested all-core frequency; accepted range is 1–4200 MHz | `3600` |
| `--vid VID` | Requested CPU VID index; accepted range is 40–255 | `103` |
| `--ppt W` | PPT ceiling in watts; accepted range is 1–1000 W | `1000` |
| `--tdc A` | TDC limit in amps; accepted range is 1–500 A | `114` |
| `--edc A` | EDC limit in amps; accepted range is 1–500 A | `168` |
| `--no-test` | Skip the optional `stress-ng` sample | Off |
| `--force-model` | Bypass the Ryzen 5 3600 model-string check; use only after independently verifying compatibility | Off |
| `--list-vid` | Print the VID reference table and exit | — |
| `--help` | Show help and exit | — |

Example with a different frequency and VID:

```bash
sudo ./apply_ryzen5_3600_profile.sh --freq 3800 --vid 87
```

The script prints a warning before applying the profile because PROCHOT is disabled and the PPT ceiling is unusually permissive. The warning does not validate the motherboard, PSU or cooling system.

## SMU commands used by the script

The command IDs below are the Matisse/Vermeer entries documented by the `ryzen_smu` project. This script sends every command listed below, including the PROCHOT-disable command.

| Function | Command ID | Argument sent by default | Purpose |
|---|---:|---:|---|
| `DisableOverclocking` (cleanup) | `0x5B` | `16777216` (`0x01000000`) | Clears the previous manual-overclock state before applying the profile |
| `EnableOverclocking` | `0x5A` | `0` | Enables manual overclocking mode |
| `SetPPTLimit` | `0x53` | `1000000` mW | Sets the PPT ceiling to 1000 W |
| `SetTDCLimit` | `0x54` | `114000` mA | Sets the TDC limit to 114 A |
| `SetEDCLimit` | `0x55` | `168000` mA | Sets the EDC limit to 168 A |
| `SetOverclockCPUVID` | `0x61` | `103` | Sends the requested VID index |
| `SetOverclockFreqAllCores` | `0x5C` | `3600` MHz | Requests the fixed all-core frequency |
| `SetPROCHOTStatus` — Disabled | `0x5A` | `16777216` (`0x01000000`) | Disables the PROCHOT thermal-throttling signal; this command is sent by the script |

`EnableOverclocking` and `SetPROCHOTStatus` share command ID `0x5A` but use different argument values, as documented by `ryzen_smu`. Do not reuse these command IDs or arguments on a different CPU family without verifying the applicable SMU documentation.

The script writes the six-argument SMU buffer in little-endian byte order, issues the command through `rsmu_cmd`, and checks the returned status. A failed command causes the script to stop.

## Autostart at boot

**Automatic application of this profile at every boot is not recommended by default.** The 1000 W PPT ceiling is deliberately permissive, and a boot-time service can apply tuning before a user has checked current temperatures, cooling or other GPU/CPU workloads.

The previous `disable_prochot_mode.service` unit is for the older script and should not be installed unchanged. It may refer to the old filename; update its `ExecStart` to the new script path before enabling it.

If you decide to create a systemd unit, review its `ExecStart` carefully, use the new script path, and ensure the service starts after the module is loaded. The service will also disable PROCHOT on every boot. Do not enable unattended boot-time application unless you deliberately want that behavior and have validated the profile manually.

## Troubleshooting

### `/sys/kernel/ryzen_smu_drv/` does not exist

The module is not loaded, did not build for the running kernel, or does not support the detected platform. Check:

```bash
uname -r
lsmod | grep ryzen_smu
dmesg | tail -n 80
```

### The script reports a CPU model mismatch

By default, the script only proceeds when `/proc/cpuinfo` contains `Ryzen 5 3600`. Do not use `--force-model` merely to bypass this check; verify that the SMU command interface and command semantics apply to the exact processor first.

### An SMU command returns a failure status

The script stops when the response is not `01000000`. Do not repeatedly retry unknown command/argument combinations. Record the CPU model, kernel version, module version and full output, then compare the command with the upstream Matisse documentation.

### The system is unstable after applying the profile

Reboot to clear volatile settings, or use a known-good firmware/BIOS procedure to restore normal CPU settings. If the machine cannot boot reliably, reset BIOS/UEFI settings according to the motherboard manufacturer's instructions. Do not increase voltage or frequency blindly to compensate. Remember that this profile disables PROCHOT; stop the workload immediately if temperatures rise unexpectedly.

## References

- [`ryzen_smu` source repository](https://github.com/leogx9r/ryzen_smu)
- [`ryzen_smu` RSMU command reference](https://github.com/leogx9r/ryzen_smu/blob/master/docs/rsmu_commands.md)
- [AMD Ryzen 5 3600 product page](https://www.amd.com/en/products/processors/desktops/ryzen/3000-series/amd-ryzen-5-3600.html)

## Disclaimer

This script is provided as-is for users who understand Linux kernel modules, AMD SMU controls and the risks of manual CPU tuning. It is not an official AMD utility or an AMD-approved profile. No guarantee is made about stability, measured voltage, temperature, performance or hardware lifespan. You are responsible for verifying compatibility and monitoring the system.
