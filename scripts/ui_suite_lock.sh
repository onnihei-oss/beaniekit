#!/usr/bin/env bash
# Sourced by every scripts/test-*-ui.sh right after cleanup_on_pass.sh: one BeanieKit UI suite at a time on this Mac
# (build plan rule 13; the tests own the keyboard and mouse), across all checkouts and worktrees. A second caller waits
# for the lock (up to 90 minutes) instead of failing. The EXIT trap releases the lock, then runs beaniekit_cleanup.
beaniekit_ui_lock=/private/tmp/beaniekit-ui-suite.lock
beaniekit_ui_locked=0
beaniekit_ui_exit() {
    local status=$?
    if [[ "$beaniekit_ui_locked" == 1 ]]; then rmdir "$beaniekit_ui_lock" 2>/dev/null || true; fi
    (exit "$status"); beaniekit_cleanup
}
beaniekit_ui_waited=0
until mkdir "$beaniekit_ui_lock" 2>/dev/null; do
    if (( beaniekit_ui_waited >= 5400 )); then echo "Another BeanieKit UI suite held $beaniekit_ui_lock for 90 minutes" >&2; exit 75; fi
    (( beaniekit_ui_waited % 300 == 0 )) && echo "Waiting for another BeanieKit UI suite ($beaniekit_ui_lock)…" >&2
    sleep 20; beaniekit_ui_waited=$(( beaniekit_ui_waited + 20 ))
done
beaniekit_ui_locked=1
trap beaniekit_ui_exit EXIT
