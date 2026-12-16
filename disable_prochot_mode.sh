#!/usr/bin/env bash
# apply_ryzen5_3600_profile.sh
#
# Apply the user-supplied Ryzen 5 3600 (Matisse) SMU profile through
# the ryzen_smu sysfs interface.
#
# Profile values from the supplied script:
#   PPT = 1000 W
#   TDC = 114 A
#   EDC = 168 A
#   All-core frequency = 3600 MHz
#   CPU VID index = 103 (nominal VID formula: 1.55 - VID * 0.00625)
#
# SAFETY NOTES:
#   * PROCHOT is intentionally LEFT ENABLED. This script does not disable
#     the CPU's thermal-protection mechanism.
#   * PPT=1000 W is an extremely permissive ceiling, not a sensible target
#     power draw. The script requires --allow-high-ppt to apply values above
#     250 W. TDC/EDC, firmware limits, motherboard VRM, PSU and cooling still
#     constrain actual operation.
#   * VID is a requested SMU voltage ID, not a guarantee of measured Vcore.
#     Verify actual voltage, temperature, stability and power with suitable
#     monitoring before relying on this profile.
#   * Settings are volatile and normally need to be reapplied after reboot.
#
# REQUIREMENTS:
#   - Ryzen 5 3600 / Matisse system (or explicitly override with --force-model)
#   - ryzen_smu kernel module loaded
#   - root privileges
#   - xxd, fold, tac, tr, awk, grep
#
# ryzen_smu documentation:
#   https://github.com/leogx9r/ryzen_smu
#   https://github.com/leogx9r/ryzen_smu/blob/master/docs/rsmu_commands.md

set -Eeuo pipefail

# ----------------------------------------------------------------------
# Defaults — values from the supplied profile
# ----------------------------------------------------------------------
FREQ=3600
VID=103
PPT_W=1000
TDC_A=114
EDC_A=168
SKIP_TEST=0
ALLOW_HIGH_PPT=0
FORCE_MODEL=0

# Guardrails
MAX_FREQ=4200
MIN_VID=40
MAX_VID=255
MAX_PPT_W=1000
MAX_CURRENT_A=500
HIGH_PPT_CONFIRM_THRESHOLD=250

# Recommended VID table, anchored to the supplied baseline.
REC_FREQS=(3600 3700 3800 3900 4000 4100 4200)
REC_VIDS=(103 95 87 79 71 63 55)

DRV="/sys/kernel/ryzen_smu_drv"

# ----------------------------------------------------------------------
# Helpers
# ----------------------------------------------------------------------
log() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

vid_to_voltage() {
    awk -v vid="$1" 'BEGIN { printf "%.5f", 1.55 - vid * 0.00625 }'
}

show_vid_table() {
    printf '%s\n' "Recommended VID table for Ryzen 5 3600 (Matisse):"
    printf '  %-10s %-5s %-12s %s\n' "Freq(MHz)" "VID" "Nominal VID" "Note"
    local i f v volt note
    for i in "${!REC_FREQS[@]}"; do
        f="${REC_FREQS[$i]}"
        v="${REC_VIDS[$i]}"
        volt="$(vid_to_voltage "$v")"
        note=""
        if (( v < MIN_VID )); then
            note="(blocked by VID floor)"
        fi
        printf '  %-10s %-5s %-12s %s\n' "$f" "$v" "${volt} V" "$note"
    done
    printf '\n%s\n' "Table is a reference, not a stability guarantee. VID is a requested SMU value;"
    printf '%s\n' "measured Vcore may differ. The configured VID floor is ${MIN_VID}."
}

show_help() {
    cat <<HELP
Usage: sudo $0 [options]

Apply the supplied Ryzen 5 3600 SMU profile through ryzen_smu.

Options:
  --freq MHZ       All-core frequency (default: ${FREQ}, maximum: ${MAX_FREQ})
  --vid VID        CPU VID index (default: ${VID}, allowed: ${MIN_VID}-${MAX_VID})
  --ppt W          PPT limit in watts (default: ${PPT_W})
  --tdc A          TDC limit in amps (default: ${TDC_A})
  --edc A          EDC limit in amps (default: ${EDC_A})
  --allow-high-ppt  Required when PPT exceeds ${HIGH_PPT_CONFIRM_THRESHOLD} W
  --no-test         Skip the optional 10-second stress-ng test
  --force-model     Allow execution if CPU model string is not Ryzen 5 3600
  --list-vid        Print the recommended VID table and exit
  -h, --help        Show this help

Safety:
  PROCHOT remains enabled. PPT values above ${HIGH_PPT_CONFIRM_THRESHOLD} W
  require the explicit --allow-high-ppt option.
HELP
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

is_uint() {
    [[ "$1" =~ ^[0-9]+$ ]]
}

show_freqs() {
    printf '%s\n' "CPU frequencies from /proc/cpuinfo:"
    grep -m 12 'cpu MHz' /proc/cpuinfo 2>/dev/null || true
    printf '\n'
}

# Write one 32-bit argument into the 24-byte (six-argument) SMU argument
# buffer in little-endian byte order, issue the command, and verify status.
send_smu_cmd() {
    local arg_dec="$1"
    local cmd_hex="$2"
    local label="$3"
    local status

    printf '%0*x' 48 "$arg_dec" \
        | fold -w2 \
        | tac \
        | tr -d '\n' \
        | xxd -r -p > "$DRV/smu_args" \
        || die "Failed to write SMU arguments for: $label"

    printf "\\x${cmd_hex}" > "$DRV/rsmu_cmd" \
        || die "Failed to issue SMU command for: $label"

    status="$(xxd -p "$DRV/rsmu_cmd" | tr -d '\n' | tr '[:upper:]' '[:lower:]')"

    if [[ "$status" == "01000000" ]]; then
        printf '[OK]   %-43s arg=%s cmd=0x%s\n' "$label" "$arg_dec" "$cmd_hex"
        return 0
    fi

    printf '[FAIL] %-43s arg=%s cmd=0x%s status=0x%s\n' \
        "$label" "$arg_dec" "$cmd_hex" "${status:-unreadable}" >&2
    return 1
}

validate_uint_range() {
    local name="$1" value="$2" min="$3" max="$4"
    is_uint "$value" || die "$name must be a non-negative integer (got: $value)"
    (( value >= min && value <= max )) \
        || die "$name must be between $min and $max (got: $value)"
}

# ----------------------------------------------------------------------
# Argument parsing
# ----------------------------------------------------------------------
while (($#)); do
    case "$1" in
        --freq)
            (($# >= 2)) || die "--freq requires a value"
            FREQ="$2"; shift 2 ;;
        --freq=*)
            FREQ="${1#*=}"; shift ;;
        --vid)
            (($# >= 2)) || die "--vid requires a value"
            VID="$2"; shift 2 ;;
        --vid=*)
            VID="${1#*=}"; shift ;;
        --ppt)
            (($# >= 2)) || die "--ppt requires a value"
            PPT_W="$2"; shift 2 ;;
        --ppt=*)
            PPT_W="${1#*=}"; shift ;;
        --tdc)
            (($# >= 2)) || die "--tdc requires a value"
            TDC_A="$2"; shift 2 ;;
        --tdc=*)
            TDC_A="${1#*=}"; shift ;;
        --edc)
            (($# >= 2)) || die "--edc requires a value"
            EDC_A="$2"; shift 2 ;;
        --edc=*)
            EDC_A="${1#*=}"; shift ;;
        --allow-high-ppt)
            ALLOW_HIGH_PPT=1; shift ;;
        --no-test)
            SKIP_TEST=1; shift ;;
        --force-model)
            FORCE_MODEL=1; shift ;;
        --list-vid)
            show_vid_table; exit 0 ;;
        -h|--help)
            show_help; exit 0 ;;
        *)
            die "Unknown argument: $1 (use --help)" ;;
    esac
done

# ----------------------------------------------------------------------
# Validate parameters before touching the SMU
# ----------------------------------------------------------------------
validate_uint_range "--freq" "$FREQ" 1 "$MAX_FREQ"
validate_uint_range "--vid" "$VID" "$MIN_VID" "$MAX_VID"
validate_uint_range "--ppt" "$PPT_W" 1 "$MAX_PPT_W"
validate_uint_range "--tdc" "$TDC_A" 1 "$MAX_CURRENT_A"
validate_uint_range "--edc" "$EDC_A" 1 "$MAX_CURRENT_A"

if (( PPT_W > HIGH_PPT_CONFIRM_THRESHOLD && ALLOW_HIGH_PPT == 0 )); then
    die "PPT=${PPT_W} W is an unusually high ceiling. Re-run with --allow-high-ppt only after verifying motherboard VRM, PSU and cooling."
fi

VOLTAGE="$(vid_to_voltage "$VID")"

if (( FREQ != 3600 && VID == 103 )); then
    warn "VID 103 (${VOLTAGE} V nominal) is the supplied baseline only at 3600 MHz."
    warn "A different frequency may require different voltage; verify stability carefully."
fi

# ----------------------------------------------------------------------
# Pre-flight checks
# ----------------------------------------------------------------------
if (( EUID != 0 )); then
    die "Root privileges required. Run: sudo $0 [options]"
fi

for cmd in xxd fold tac tr awk grep; do
    require_command "$cmd"
done

[[ -d "$DRV" ]] || die "$DRV not found. Is the ryzen_smu module loaded?"
[[ -w "$DRV/smu_args" ]] || die "$DRV/smu_args is not writable"
[[ -w "$DRV/rsmu_cmd" ]] || die "$DRV/rsmu_cmd is not writable"
[[ -r "$DRV/rsmu_cmd" ]] || die "$DRV/rsmu_cmd is not readable"

MODEL="$(awk -F: '/model name/ {sub(/^[[:space:]]+/, "", $2); print $2; exit}' /proc/cpuinfo)"
if [[ "$MODEL" != *"Ryzen 5 3600"* ]]; then
    if (( FORCE_MODEL == 0 )); then
        die "Detected CPU: ${MODEL:-unknown}. This profile is intended for Ryzen 5 3600. Use --force-model only if you have verified SMU compatibility."
    fi
    warn "Forcing profile on detected CPU: ${MODEL:-unknown}"
fi

printf '%s\n' "==============================================="
printf '%s\n' " Ryzen 5 3600 SMU profile"
printf '%s\n' "==============================================="
printf ' CPU:       %s\n' "${MODEL:-unknown}"
printf ' PPT:       %s W\n' "$PPT_W"
printf ' TDC:       %s A\n' "$TDC_A"
printf ' EDC:       %s A\n' "$EDC_A"
printf ' Frequency: %s MHz all-core\n' "$FREQ"
printf ' VID:       %s (nominal formula: %s V)\n' "$VID" "$VOLTAGE"
printf '%s\n' " PROCHOT:   ENABLED (thermal protection retained)"
printf '%s\n\n' "==============================================="

log "Current CPU state"
show_freqs

# ----------------------------------------------------------------------
# Apply profile
# ----------------------------------------------------------------------
log "Resetting previous manual-overclock state"
send_smu_cmd 16777216 5b "DisableOverclocking (cleanup)"

log "Enabling manual overclocking"
send_smu_cmd 0 5a "EnableOverclocking"

log "Setting PPT/TDC/EDC limits (SMU arguments use mW/mA)"
PPT_MW=$((PPT_W * 1000))
TDC_MA=$((TDC_A * 1000))
EDC_MA=$((EDC_A * 1000))
send_smu_cmd "$PPT_MW" 53 "SetPPTLimit ${PPT_W}W"
send_smu_cmd "$TDC_MA" 54 "SetTDCLimit ${TDC_A}A"
send_smu_cmd "$EDC_MA" 55 "SetEDCLimit ${EDC_A}A"

log "Setting requested CPU VID and all-core frequency"
send_smu_cmd "$VID" 61 "SetOverclockCPUVID (VID ${VID}, nominal ${VOLTAGE}V)"
send_smu_cmd "$FREQ" 5c "SetOverclockFreqAllCores ${FREQ}MHz"

# PROCHOT is intentionally NOT disabled. The ryzen_smu command 0x5A with
# argument 0x01000000 disables PROCHOT on Matisse; it is deliberately omitted.

log "Reading CPU state after applying profile"
sleep 1
show_freqs

# ----------------------------------------------------------------------
# Optional short load test
# ----------------------------------------------------------------------
printf '%s\n' "--- Optional load test ---"
if (( SKIP_TEST )); then
    log "Skipped (--no-test)."
elif command -v stress-ng >/dev/null 2>&1; then
    log "Running stress-ng on 12 CPU workers for 10 seconds. Monitor temperatures."
    set +e
    stress-ng --cpu 12 --timeout 10s --metrics-brief &
    stress_pid=$!
    sleep 4
    show_freqs
    wait "$stress_pid"
    stress_rc=$?
    set -e
    if (( stress_rc != 0 )); then
        warn "stress-ng exited with status $stress_rc. Treat the profile as unvalidated."
    else
        log "Short stress-ng test completed. This is not a full stability test."
    fi
else
    warn "stress-ng not installed; load test skipped."
fi

printf '\n%s\n' "==============================================="
printf '%s\n' " Profile commands completed."
printf '%s\n' " PROCHOT remains enabled. Settings are volatile;"
printf '%s\n' " reapply after reboot only after checking stability."
printf '%s\n' "==============================================="
