#!/usr/bin/env bash
# Sourced by the UI test scripts (owner decision of 2026-11-28). After
#   beaniekit_run_work="<this run's mktemp folder>"; trap beaniekit_cleanup EXIT
# the folder is removed when the script exits 0 and kept, with its path printed, when it fails.
# BEANIEKIT_KEEP_WORKSPACE=1 keeps it on success too (for screenshots and .xcresult evidence).
# Only a real (not linked) folder named /private/tmp/beaniekit-* is ever removed.
beaniekit_run_work=""
beaniekit_cleanup() {
    local status=$?
    local work="$beaniekit_run_work"
    if [[ -n "$work" && -d "$work" && ! -L "$work" && "$work" == /private/tmp/beaniekit-* && "$work" != */../* ]]; then
        if [[ "$status" -eq 0 && "${BEANIEKIT_KEEP_WORKSPACE:-0}" == 1 ]]; then
            printf 'Kept the test workspace (BEANIEKIT_KEEP_WORKSPACE=1): %s\n' "$work" >&2
        elif [[ "$status" -eq 0 ]]; then
            rm -rf -- "$work"
            printf 'Removed the passing run'"'"'s workspace %s (BEANIEKIT_KEEP_WORKSPACE=1 keeps it)\n' "$work" >&2
        else
            printf 'Kept the test workspace for debugging: %s (exit %s)\n' "$work" "$status" >&2
        fi
    fi
    return "$status"
}
